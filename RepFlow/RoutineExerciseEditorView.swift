import SwiftUI
import SwiftData
import PhotosUI
import AVKit
import UniformTypeIdentifiers

struct RoutineExerciseEditorView: View {
    @Environment(\.modelContext) private var context
    @Bindable var item: RoutineExercise
    let onDelete: () -> Void
    @State private var expanded = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var stagedFilename: String?
    @State private var stagedDuration = 0.0
    @State private var showTrimmer = false
    @State private var videoError: String?

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Stepper("Sets · \(item.sets)", value: $item.sets, in: 1...20)
            if item.exercise?.kind == .timed { Stepper("Duration · \(item.duration)s", value: $item.duration, in: 1...3600, step: 5) }
            else { Stepper("Repetitions · \(item.repetitions)", value: $item.repetitions, in: 1...500) }
            Stepper("Rest · \(item.rest)s", value: $item.rest, in: 0...600, step: 5)
            if let exercise = item.exercise {
                if let filename = exercise.videoFilename {
                    Label("Demo video attached · \(VideoStorageManager.formatted(VideoStorageManager.size(of: filename)))", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.mint)
                }
                Menu {
                    Button(exercise.videoFilename == nil ? "Add video from Photos" : "Replace video from Photos", systemImage: "photo") { selectedPhoto = nil; showPhotos = true }
                    Button(exercise.videoFilename == nil ? "Add video from Files" : "Replace video from Files", systemImage: "folder") { showFiles = true }
                } label: {
                    Label(exercise.videoFilename == nil ? "Add demo video" : "Change demo video", systemImage: "video.badge.plus")
                }
                Text("Choose the start and end of the demo loop after selecting a clip.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("Remove from workout", role: .destructive, action: onDelete)
        } label: {
            HStack {
                Image(systemName: item.exercise?.kind == .timed ? "timer" : "repeat").foregroundStyle(.mint)
                VStack(alignment: .leading) {
                    Text(item.exercise?.name ?? "Exercise").font(.headline)
                    Text(item.exercise?.category ?? "Custom").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(item.sets) sets").font(.caption).foregroundStyle(.secondary)
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $selectedPhoto, matching: .videos)
        .onChange(of: selectedPhoto) { _, selection in if let selection { Task { await importPhoto(selection) } } }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: false) { result in importFile(result) }
        .sheet(isPresented: $showTrimmer) {
            if let stagedFilename, stagedDuration > 0.2 {
                VideoTrimSheet(filename: stagedFilename, duration: stagedDuration, onSave: saveTrim, onCancel: discardStagedVideo)
            } else {
                ContentUnavailableView("Video unavailable", systemImage: "video.slash")
            }
        }
        .alert("Video import", isPresented: Binding(get: { videoError != nil }, set: { if !$0 { videoError = nil } })) {
            Button("OK", role: .cancel) { videoError = nil }
        } message: { Text(videoError ?? "") }
    }

    @MainActor private func importPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let picked = try await item.loadTransferable(type: PickedVideo.self) else { return }
            try stage(picked.url)
        } catch { videoError = error.localizedDescription }
    }

    private func importFile(_ result: Result<[URL], Error>) {
        do { guard let url = try result.get().first else { return }; try stage(url) }
        catch { videoError = error.localizedDescription }
    }

    private func stage(_ source: URL) throws {
        let filename = try VideoStorageManager.importVideo(from: source)
        guard let url = VideoStorageManager.url(for: filename) else { throw VideoStorageError.copyFailed }
        let seconds = CMTimeGetSeconds(AVURLAsset(url: url).duration)
        guard seconds.isFinite, seconds > 0.2 else { VideoStorageManager.delete(filename); throw VideoStorageError.trimFailed }
        stagedFilename = filename
        stagedDuration = seconds
        showTrimmer = true
    }

    private func saveTrim(start: Double, end: Double) {
        guard let stagedFilename, let exercise = item.exercise else { return }
        Task { @MainActor in
            do {
                let trimmed = try await VideoStorageManager.trimVideo(filename: stagedFilename, start: start, end: end)
                let previous = exercise.videoFilename
                exercise.videoFilename = trimmed
                try context.save()
                if previous != nil && !((try? context.fetch(FetchDescriptor<Exercise>())) ?? []).contains(where: { $0.id != exercise.id && $0.videoFilename == previous }) {
                    VideoStorageManager.delete(previous)
                }
                VideoStorageManager.delete(stagedFilename)
                self.stagedFilename = nil
                showTrimmer = false
            } catch { videoError = error.localizedDescription }
        }
    }

    private func discardStagedVideo() {
        if let stagedFilename { VideoStorageManager.delete(stagedFilename) }
        stagedFilename = nil
        showTrimmer = false
    }
}

private struct VideoTrimSheet: View {
    @Environment(\.dismiss) private var dismiss
    let filename: String
    let duration: Double
    let onSave: (Double, Double) -> Void
    let onCancel: () -> Void
    @State private var start = 0.0
    @State private var end: Double
    @State private var saving = false

    init(filename: String, duration: Double, onSave: @escaping (Double, Double) -> Void, onCancel: @escaping () -> Void) {
        self.filename = filename
        self.duration = duration
        self.onSave = onSave
        self.onCancel = onCancel
        _end = State(initialValue: duration)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Preview") {
                    if let url = VideoStorageManager.url(for: filename) {
                        VideoPlayer(player: AVPlayer(url: url)).frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    Text("The selected segment will be saved as the exercise’s muted looping demo.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Loop segment") {
                    VStack(alignment: .leading) {
                        LabeledContent("Start", value: timeLabel(start))
                        Slider(value: $start, in: 0...max(0.1, end - 0.1))
                            .onChange(of: start) { _, value in if value >= end - 0.1 { end = min(duration, value + 0.1) } }
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("End", value: timeLabel(end))
                        Slider(value: $end, in: min(duration, start + 0.1)...duration)
                            .onChange(of: end) { _, value in if value <= start + 0.1 { start = max(0, value - 0.1) } }
                    }
                    LabeledContent("Loop length", value: timeLabel(end - start))
                }
                Section {
                    Button { saving = true; onSave(start, end) } label: {
                        HStack { Spacer(); if saving { ProgressView().tint(.black) }; Text("Save demo loop").fontWeight(.semibold); Spacer() }
                    }.disabled(saving || end - start < 0.1).buttonStyle(.borderedProminent).tint(.mint).foregroundStyle(.black)
                }
            }
            .navigationTitle("Trim demo video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { onCancel(); dismiss() } } }
        }
    }

    private func timeLabel(_ value: Double) -> String {
        let seconds = max(0, Int(value.rounded()))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
