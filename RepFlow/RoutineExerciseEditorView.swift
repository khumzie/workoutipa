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

struct VideoTrimSheet: View {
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
