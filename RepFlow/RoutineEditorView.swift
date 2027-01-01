import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers
import AVFoundation

struct RoutineEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Exercise.name) private var library: [Exercise]
    @State private var name: String
    @State private var weekday: Int
    @State private var isRestDay: Bool
    @State private var items: [RoutineExercise]
    @State private var showingAdd = false
    @State private var selectedVideoExercise: Exercise?
    @State private var photoVideo: PhotosPickerItem?
    @State private var showingVideoPhotos = false
    @State private var showingVideoFiles = false
    @State private var stagedVideoFilename: String?
    @State private var stagedVideoDuration = 0.0
    @State private var showingVideoTrim = false
    @State private var videoError: String?
    private let existing: Routine?
    init(routine: Routine? = nil, weekday: Int = Calendar.current.component(.weekday, from: .now)) {
        existing = routine; _name = State(initialValue: routine?.name ?? "New Workout"); _weekday = State(initialValue: routine?.weekday ?? weekday)
        _isRestDay = State(initialValue: routine?.isRestDay ?? false); _items = State(initialValue: routine?.items.sorted(by: { $0.order < $1.order }) ?? [])
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Workout") { TextField("Workout name", text: $name); Picker("Day", selection: $weekday) { ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) } }; Toggle("Rest day", isOn: $isRestDay) }
                if !isRestDay {
                    Section("Exercises") {
                        ForEach(items) { item in
                            RoutineExerciseEditorView(item: item, onDelete: { items.removeAll { $0.id == item.id } },
                                onChoosePhotos: requestVideoFromPhotos, onChooseFiles: requestVideoFromFiles)
                        }
                            .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                        Button { showingAdd = true } label: { Label("Add exercise", systemImage: "plus.circle.fill") }
                    }
                    Section { Text("Each workout keeps its own sets, target and rest settings. Exercises and their video remain reusable.").font(.footnote).foregroundStyle(.secondary) }
                }
            }.navigationTitle(existing == nil ? "New Workout" : "Edit Workout").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) }; ToolbarItem(placement: .topBarLeading) { if !isRestDay && !items.isEmpty { EditButton() } } }
                .sheet(isPresented: $showingAdd) { AddExerciseSheet(library: library, onSelect: add, onCreate: create) }
                .photosPicker(isPresented: $showingVideoPhotos, selection: $photoVideo, matching: .videos)
                .onChange(of: photoVideo) { _, selection in if let selection { Task { await importRoutinePhoto(selection) } } }
                .fileImporter(isPresented: $showingVideoFiles, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: false) { result in importRoutineFile(result) }
                .sheet(isPresented: $showingVideoTrim) {
                    if let stagedVideoFilename, stagedVideoDuration > 0.2 {
                        VideoTrimSheet(filename: stagedVideoFilename, duration: stagedVideoDuration, onSave: saveRoutineVideoTrim, onCancel: discardRoutineVideo)
                    } else { ContentUnavailableView("Video unavailable", systemImage: "video.slash") }
                }
                .alert("Video import", isPresented: Binding(get: { videoError != nil }, set: { if !$0 { videoError = nil } })) {
                    Button("OK", role: .cancel) { videoError = nil }
                } message: { Text(videoError ?? "") }
        }
    }
    private func add(_ exercise: Exercise) { items.append(RoutineExercise(exercise: exercise, order: items.count)) }
    private func requestVideoFromPhotos(_ exercise: Exercise) { selectedVideoExercise = exercise; photoVideo = nil; showingVideoPhotos = true }
    private func requestVideoFromFiles(_ exercise: Exercise) { selectedVideoExercise = exercise; showingVideoFiles = true }

    @MainActor private func importRoutinePhoto(_ item: PhotosPickerItem) async {
        do { guard let picked = try await item.loadTransferable(type: PickedVideo.self) else { return }; try await stageRoutineVideo(picked.url) }
        catch { videoError = error.localizedDescription }
    }

    private func importRoutineFile(_ result: Result<[URL], Error>) {
        Task { @MainActor in
            do { guard let url = try result.get().first else { return }; try await stageRoutineVideo(url) }
            catch { videoError = error.localizedDescription }
        }
    }

    @MainActor private func stageRoutineVideo(_ source: URL) async throws {
        let filename = try VideoStorageManager.importVideo(from: source)
        guard let url = VideoStorageManager.url(for: filename) else { throw VideoStorageError.copyFailed }
        do {
            let duration = try await VideoStorageManager.duration(of: url)
            stagedVideoFilename = filename; stagedVideoDuration = duration; showingVideoTrim = true
        } catch { VideoStorageManager.delete(filename); throw error }
    }

    private func saveRoutineVideoTrim(start: Double, end: Double) {
        guard let stagedVideoFilename, let exercise = selectedVideoExercise else { return }
        Task { @MainActor in
            do {
                let trimmed = try await VideoStorageManager.trimVideo(filename: stagedVideoFilename, start: start, end: end)
                exercise.videoFilename = trimmed
                try context.save()
                VideoStorageManager.delete(stagedVideoFilename)
                self.stagedVideoFilename = nil; selectedVideoExercise = nil; showingVideoTrim = false
            } catch { videoError = error.localizedDescription }
        }
    }

    private func discardRoutineVideo() {
        if let stagedVideoFilename { VideoStorageManager.delete(stagedVideoFilename) }
        stagedVideoFilename = nil; selectedVideoExercise = nil; showingVideoTrim = false
    }
    private func create(_ name: String, _ kind: ExerciseKind) {
        let cleaned = ExerciseNameMatcher.cleaned(name)
        if let match = library.first(where: { ExerciseNameMatcher.key($0.name) == ExerciseNameMatcher.key(cleaned) }) { add(match); return }
        let exercise = Exercise(name: cleaned, kind: kind); context.insert(exercise); add(exercise)
    }
    private func save() {
        let target = existing ?? Routine(name: name, weekday: weekday, isRestDay: isRestDay)
        if existing == nil { context.insert(target) }
        target.name = name.trimmingCharacters(in: .whitespaces); target.weekday = weekday; target.isRestDay = isRestDay
        if let previous = existing { for old in previous.items { if !items.contains(where: { $0.id == old.id }) { context.delete(old) } } }
        target.items = items.enumerated().map { index, item in item.order = index; item.routine = target; if item.modelContext == nil { context.insert(item) }; return item }
        try? context.save(); dismiss()
    }
}

private struct AddExerciseSheet: View {
    @Environment(\.dismiss) private var dismiss
    let library: [Exercise]
    let onSelect: (Exercise) -> Void
    let onCreate: (String, ExerciseKind) -> Void
    @State private var createMode = false
    @State private var name = ""
    @State private var kind: ExerciseKind = .repetitions
    @State private var query = ""
    private var filteredLibrary: [Exercise] {
        var seen = Set<String>()
        return library.filter { exercise in
            ExerciseNameMatcher.matches(query, name: exercise.name, category: exercise.category) &&
            seen.insert(ExerciseNameMatcher.key(exercise.name)).inserted
        }
    }
    var body: some View {
        NavigationStack {
            List {
                if createMode { Section("New exercise") { TextField("Exercise name", text: $name); Picker("Type", selection: $kind) { ForEach(ExerciseKind.allCases) { Text($0.rawValue).tag($0) } }; Button("Create and add") { onCreate(name, kind); dismiss() }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty) } }
                Section("Exercise library") { ForEach(filteredLibrary) { exercise in Button { onSelect(exercise); dismiss() } label: { Label(exercise.name, systemImage: exercise.kind == .timed ? "timer" : "repeat").foregroundStyle(.primary) } } }
                Button { createMode.toggle() } label: { Label(createMode ? "Choose from library" : "Create a new exercise", systemImage: "plus") }
            }.navigationTitle("Add Exercise").searchable(text: $query, prompt: "Find an exercise").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
