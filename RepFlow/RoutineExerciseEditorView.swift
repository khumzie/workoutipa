import SwiftUI
import SwiftData
import AVKit

struct RoutineExerciseEditorView: View {
    @Bindable var item: RoutineExercise
    let onDelete: () -> Void
    let onChoosePhotos: (Exercise) -> Void
    let onChooseFiles: (Exercise) -> Void
    @State private var expanded = false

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
                Button { onChoosePhotos(exercise) } label: {
                    Label(exercise.videoFilename == nil ? "Add demo video from Photos" : "Replace demo video from Photos", systemImage: "photo")
                }.buttonStyle(.borderless)
                Button { onChooseFiles(exercise) } label: {
                    Label(exercise.videoFilename == nil ? "Add demo video from Files" : "Replace demo video from Files", systemImage: "folder")
                }.buttonStyle(.borderless)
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
    }
}

struct PendingVideoTrim: Identifiable {
    let id = UUID()
    let filename: String
    let duration: Double
}

struct VideoTrimSheet: View {
    @Environment(\.dismiss) private var dismiss
    let filename: String
    let duration: Double
    let onSave: (Double, Double) -> Void
    let onCancel: () -> Void
    @State private var start = 0.0
    @State private var end: Double
    @State private var saving = false
    @StateObject private var preview = TrimPreviewController()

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
                        ZStack {
                            VideoPlayer(player: preview.player).disabled(true)
                            Button { preview.togglePlayback() } label: {
                                Image(systemName: preview.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.title2.bold()).foregroundStyle(.white)
                                    .frame(width: 58, height: 58).background(.black.opacity(0.55), in: Circle())
                            }.buttonStyle(.plain).accessibilityLabel(preview.isPlaying ? "Pause preview" : "Play trimmed preview")
                        }.frame(height: 220).clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    HStack {
                        Button { preview.togglePlayback() } label: { Label(preview.isPlaying ? "Pause" : "Preview loop", systemImage: preview.isPlaying ? "pause.fill" : "play.fill") }
                            .buttonStyle(.borderless)
                        Spacer()
                        Text("\(timeLabel(preview.currentTime - start)) / \(timeLabel(end - start))").monospacedDigit().font(.caption)
                    }
                    Slider(value: Binding(get: { preview.currentTime }, set: { preview.seek(to: $0) }), in: start...max(start + 0.01, end))
                        .tint(.mint)
                    Text("This playhead seeks within the selected loop. Playback repeats between Start and End.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Loop segment") {
                    VStack(alignment: .leading) {
                        LabeledContent("Start", value: timeLabel(start))
                        Slider(value: $start, in: 0...max(0.1, end - 0.1))
                            .tint(.mint)
                            .onChange(of: start) { _, value in
                                if value >= end - 0.1 { end = min(duration, value + 0.1) }
                                preview.setRange(start: value, end: end, repositionToStart: true)
                            }
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("End", value: timeLabel(end))
                        Slider(value: $end, in: min(duration, start + 0.1)...duration)
                            .tint(.mint)
                            .onChange(of: end) { _, value in
                                if value <= start + 0.1 { start = max(0, value - 0.1) }
                                preview.setRange(start: start, end: value)
                            }
                    }
                    LabeledContent("Loop length", value: timeLabel(end - start))
                    Text("Start and End use the source video’s timeline above; changes update the preview immediately.")
                        .font(.footnote).foregroundStyle(.secondary)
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
            .onAppear {
                if let url = VideoStorageManager.url(for: filename) { preview.load(url: url, start: start, end: end) }
            }
            .onDisappear { preview.stop() }
        }
    }

    private func timeLabel(_ value: Double) -> String {
        let seconds = max(0, Int(value.rounded()))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

@MainActor
private final class TrimPreviewController: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var currentTime = 0.0
    @Published private(set) var isPlaying = false
    private var start = 0.0
    private var end = 0.0
    private var observer: Any?
    private var loopSeekInProgress = false

    func load(url: URL, start: Double, end: Double) {
        stop()
        self.start = start
        self.end = end
        let player = AVPlayer(url: url)
        player.isMuted = true
        self.player = player
        seek(to: start)
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.08, preferredTimescale: 600), queue: .main) { [weak self] time in
            let seconds = CMTimeGetSeconds(time)
            guard seconds.isFinite else { return }
            Task { @MainActor [weak self] in self?.updateTime(seconds) }
        }
    }

    func setRange(start: Double, end: Double, repositionToStart: Bool = false) {
        self.start = start
        self.end = end
        if repositionToStart || currentTime < start || currentTime > end { seek(to: start) }
    }

    func seek(to value: Double) {
        let target = min(end, max(start, value))
        currentTime = target
        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func togglePlayback() {
        guard let player else { return }
        if isPlaying { isPlaying = false; player.pause(); return }
        if currentTime >= end - 0.04 {
            seek(to: start)
        }
        isPlaying = true
        player.play()
    }

    func stop() {
        if let observer, let player { player.removeTimeObserver(observer) }
        observer = nil
        player?.pause()
        player = nil
        isPlaying = false
        currentTime = start
        loopSeekInProgress = false
    }

    private func updateTime(_ value: Double) {
        guard !loopSeekInProgress else { return }
        if value >= end {
            currentTime = end
            guard isPlaying, let player else { return }
            loopSeekInProgress = true
            player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.currentTime = self.start
                    self.loopSeekInProgress = false
                    if self.isPlaying { self.player?.play() }
                }
            }
        } else {
            currentTime = max(start, value)
        }
    }
}
