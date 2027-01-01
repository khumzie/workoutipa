import SwiftUI
import SwiftData
import PhotosUI
import AVKit
import UniformTypeIdentifiers

struct ExerciseLibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @State private var query = ""
    @State private var selectedExercise: Exercise?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var importingFiles = false
    @State private var showingPhotosPicker = false
    @State private var editingExercise: Exercise?
    @State private var alert: String?
    @State private var showCreate = false
    @State private var videoToRemove: Exercise?
    @State private var previewExercise: Exercise?
    @State private var showTutorial = false
    @State private var pendingVideoTrim: PendingVideoTrim?
    private var filtered: [Exercise] { exercises.filter { ExerciseNameMatcher.matches(query, name: $0.name, category: $0.category) } }
    var body: some View {
        NavigationStack {
            List {
                if exercises.isEmpty { VStack(spacing: 12) { ContentUnavailableView("Your library starts here", systemImage: "dumbbell", description: Text("Add an exercise, then reuse it across any workout.")); Button { showTutorial = true } label: { Label("How to add an exercise", systemImage: "questionmark.circle") }.buttonStyle(.bordered) }.frame(maxWidth: .infinity).listRowBackground(Color.clear) }
                ForEach(filtered) { exercise in
                    HStack(spacing: 12) {
                        Image(systemName: exercise.kind == .timed ? "timer" : "repeat").font(.headline).foregroundStyle(.mint).frame(width: 38, height: 38).background(.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 3) { Text(exercise.name).font(.headline); Text("\(exercise.category) · \(exercise.kind == .timed ? "\(exercise.defaultDuration)s" : "\(exercise.defaultRepetitions) reps")\(exercise.videoFilename.map { " · \(VideoStorageManager.formatted(VideoStorageManager.size(of: $0))) video" } ?? "")").font(.caption).foregroundStyle(.secondary) }
                        Spacer(); if exercise.videoFilename != nil { Button { previewExercise = exercise } label: { Image(systemName: "play.circle.fill").font(.title3).foregroundStyle(.mint) }.buttonStyle(.plain) }
                        Menu { Button("Attach video from Photos", systemImage: "photo") { selectedExercise = exercise; photoItems = []; showingPhotosPicker = true }; Button("Attach video from Files", systemImage: "folder") { selectedExercise = exercise; importingFiles = true }; if exercise.videoFilename != nil { Button("Remove associated video", systemImage: "trash", role: .destructive) { videoToRemove = exercise } }; Button("Edit exercise", systemImage: "pencil") { editingExercise = exercise }; Button("Delete exercise", systemImage: "trash", role: .destructive) { context.delete(exercise) } } label: { Image(systemName: "ellipsis.circle").font(.title3).foregroundStyle(.secondary) }
                    }.padding(.vertical, 4)
                }
                Section("Video storage") { HStack { Label("Stored on this device", systemImage: "internaldrive"); Spacer(); Text(VideoStorageManager.formatted(VideoStorageManager.totalSize())).foregroundStyle(.secondary) }; Text("After saving an exercise, use its … menu to attach a demonstration from Photos or Files.").font(.footnote).foregroundStyle(.secondary) }
            }.navigationTitle("Exercises").searchable(text: $query, prompt: "Find an exercise").onAppear(perform: normalizeAndMergeExercises).toolbar { ToolbarItem(placement: .topBarLeading) { Button { showTutorial = true } label: { Image(systemName: "questionmark.circle").foregroundStyle(.mint) }.accessibilityLabel("How to add an exercise") }; ToolbarItem(placement: .topBarTrailing) { Button { showCreate = true } label: { Image(systemName: "plus.circle.fill").foregroundStyle(.mint) }.accessibilityLabel("Add exercise") } }
                .photosPicker(isPresented: $showingPhotosPicker, selection: $photoItems, maxSelectionCount: 1, matching: .videos)
                .onChange(of: photoItems) { _, items in if !items.isEmpty { Task { await importPhotos(items) } } }
                .fileImporter(isPresented: $importingFiles, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: false) { result in importFiles(result) }
                .sheet(isPresented: $showCreate) { ExerciseFormView { context.insert($0) } }
                .sheet(isPresented: $showTutorial) { AddExerciseTutorialView { showTutorial = false; showCreate = true } }
                .sheet(item: $editingExercise) { exercise in ExerciseFormView(exercise: exercise, onSave: { _ in }) }
                .sheet(item: $previewExercise) { exercise in if let url = VideoStorageManager.url(for: exercise.videoFilename) { VideoPreviewView(url: url, title: exercise.name) } else { ContentUnavailableView("Video unavailable", systemImage: "video.slash") } }
                .sheet(item: $pendingVideoTrim) { request in
                    VideoTrimSheet(filename: request.filename, duration: request.duration,
                        onSave: { start, end in saveLibraryVideoTrim(filename: request.filename, start: start, end: end) },
                        onCancel: { discardLibraryStagedVideo(filename: request.filename) })
                }
                .confirmationDialog("Remove this imported video?", isPresented: Binding(get: { videoToRemove != nil }, set: { if !$0 { videoToRemove = nil } }), titleVisibility: .visible) { Button("Remove video", role: .destructive) { removeVideo() }; Button("Cancel", role: .cancel) { videoToRemove = nil } } message: { Text("This deletes RepFlow's stored copy. It does not affect the original in Photos or Files.") }
                .alert("Video import", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) { Button("OK", role: .cancel) { alert = nil } } message: { Text(alert ?? "") }
        }
    }
    @MainActor private func importPhotos(_ items: [PhotosPickerItem]) async {
        guard let item = items.first else { return }
        do { if let picked = try await item.loadTransferable(type: PickedVideo.self) { try await stageLibraryVideo(picked.url) } }
        catch { alert = error.localizedDescription }
    }
    private func importFiles(_ result: Result<[URL], Error>) {
        Task { @MainActor in
            do { let urls = try result.get(); guard let url = urls.first else { return }; try await stageLibraryVideo(url) }
            catch { alert = error.localizedDescription }
        }
    }
    private func removeVideo() {
        guard let exercise = videoToRemove else { return }; let filename = exercise.videoFilename
        exercise.videoFilename = nil
        if !exercises.contains(where: { $0.id != exercise.id && $0.videoFilename == filename }) { VideoStorageManager.delete(filename) }
        try? context.save(); videoToRemove = nil
    }

    @MainActor private func stageLibraryVideo(_ source: URL) async throws {
        let filename = try VideoStorageManager.importVideo(from: source)
        guard let url = VideoStorageManager.url(for: filename) else { throw VideoStorageError.copyFailed }
        do {
            let duration = try await VideoStorageManager.duration(of: url)
            pendingVideoTrim = PendingVideoTrim(filename: filename, duration: duration)
        } catch { VideoStorageManager.delete(filename); throw error }
    }

    private func saveLibraryVideoTrim(filename: String, start: Double, end: Double) {
        guard let exercise = selectedExercise else { return }
        Task { @MainActor in
            do {
                let trimmed = try await VideoStorageManager.trimVideo(filename: filename, start: start, end: end)
                let previous = exercise.videoFilename
                exercise.videoFilename = trimmed
                try context.save()
                if previous != nil && !exercises.contains(where: { $0.id != exercise.id && $0.videoFilename == previous }) { VideoStorageManager.delete(previous) }
                VideoStorageManager.delete(filename)
                pendingVideoTrim = nil; selectedExercise = nil
            } catch { alert = error.localizedDescription }
        }
    }

    private func discardLibraryStagedVideo(filename: String) {
        VideoStorageManager.delete(filename)
        pendingVideoTrim = nil; selectedExercise = nil
    }

    private func normalizeAndMergeExercises() {
        var canonicalByKey: [String: Exercise] = [:]
        for exercise in exercises {
            let cleaned = ExerciseNameMatcher.cleaned(exercise.name)
            if cleaned != exercise.name { exercise.name = cleaned }
            let key = ExerciseNameMatcher.key(cleaned)
            guard !key.isEmpty else { continue }
            guard let canonical = canonicalByKey[key] else { canonicalByKey[key] = exercise; continue }
            if canonical.videoFilename == nil { canonical.videoFilename = exercise.videoFilename }
            for use in Array(exercise.routineUses) { use.exercise = canonical }
            context.delete(exercise)
        }
        try? context.save()
    }
}

private struct VideoPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let title: String
    var body: some View { NavigationStack { VideoPlayer(player: AVPlayer(url: url)).navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } } }
}

private struct AddExerciseTutorialView: View {
    @Environment(\.dismiss) private var dismiss
    let onAddExercise: () -> Void

    private let steps: [(String, String, String)] = [
        ("1", "Start with +", "Open Exercises and tap the + button. You can also add an exercise while editing a workout routine."),
        ("2", "Describe the exercise", "Give it a name and category, choose repetitions or timed, then set the default reps or duration and rest. Equipment and notes are optional."),
        ("3", "Add a demo video (optional)", "While creating the exercise, choose a clip directly from Photos—even if it isn’t in Files—or choose one from Files. RepFlow keeps its own copy."),
        ("4", "Use it in a workout", "Add the saved exercise to a routine. Its defaults are filled in for you and can be adjusted for that routine.")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Build your exercise library once, then reuse exercises in any routine.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(steps.indices, id: \.self) { index in
                        let (number, title, detail) = steps[index]
                        HStack(alignment: .top, spacing: 14) {
                            Text(number).font(.headline).foregroundStyle(.mint)
                                .frame(width: 34, height: 34)
                                .background(.mint.opacity(0.12), in: Circle())
                            VStack(alignment: .leading, spacing: 5) {
                                Text(title).font(.headline)
                                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: onAddExercise)
                    } label: {
                        Label("Add an exercise", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                    }.buttonStyle(.borderedProminent).tint(.mint)
                }.padding()
            }
            .navigationTitle("Adding an exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct ExerciseFormView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var exercise: Exercise
    let onSave: (Exercise) -> Void
    @State private var name: String
    @State private var category: String
    @State private var kind: ExerciseKind
    @State private var reps: Int
    @State private var duration: Int
    @State private var rest: Int
    @State private var equipment: String
    @State private var description: String
    @State private var videoFilename: String?
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showingPhotosPicker = false
    @State private var importingFiles = false
    @State private var videoError: String?
    @State private var pendingVideoTrim: PendingVideoTrim?
    init(exercise: Exercise? = nil, onSave: @escaping (Exercise) -> Void) {
        let value = exercise ?? Exercise(name: "", category: "Custom")
        _exercise = Bindable(wrappedValue: value); self.onSave = onSave
        _name = State(initialValue: exercise?.name ?? ""); _category = State(initialValue: exercise?.category ?? "Custom"); _kind = State(initialValue: exercise?.kind ?? .repetitions)
        _reps = State(initialValue: exercise?.defaultRepetitions ?? 10); _duration = State(initialValue: exercise?.defaultDuration ?? 45); _rest = State(initialValue: exercise?.defaultRest ?? 60)
        _equipment = State(initialValue: exercise?.equipment ?? ""); _description = State(initialValue: exercise?.descriptionText ?? "")
        _videoFilename = State(initialValue: exercise?.videoFilename)
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("Exercise") {
                    TextField("Name", text: $name)
                    TextField("Category", text: $category)
                    Picker("Type", selection: $kind) { ForEach(ExerciseKind.allCases) { Text($0.rawValue).tag($0) } }
                    if kind == .timed { Stepper("Duration · \(duration)s", value: $duration, in: 1...3600, step: 5) }
                    else { Stepper("Default reps · \(reps)", value: $reps, in: 1...500) }
                    Stepper("Default rest · \(rest)s", value: $rest, in: 0...600, step: 5)
                    TextField("Equipment (optional)", text: $equipment)
                    TextField("Notes (optional)", text: $description, axis: .vertical)
                }
                Section("Demonstration video (optional)") {
                    if let videoFilename { Label("Video attached · \(VideoStorageManager.formatted(VideoStorageManager.size(of: videoFilename)))", systemImage: "checkmark.circle.fill").foregroundStyle(.mint) }
                    Button { photoItems = []; showingPhotosPicker = true } label: { Label("Choose from Photos", systemImage: "photo") }
                    Button { importingFiles = true } label: { Label("Choose from Files", systemImage: "folder") }
                    if videoFilename != nil { Button("Remove video", systemImage: "trash", role: .destructive) { videoFilename = nil } }
                    Text("Choose a video directly from Photos or Files. RepFlow keeps a copy for playback.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(name.isEmpty ? "New Exercise" : name)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        exercise.name = ExerciseNameMatcher.cleaned(name); exercise.category = category; exercise.kind = kind
                        exercise.defaultRepetitions = reps; exercise.defaultDuration = duration; exercise.defaultRest = rest
                        exercise.equipment = equipment; exercise.descriptionText = description; exercise.videoFilename = videoFilename
                        onSave(exercise); dismiss()
                    }.disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .photosPicker(isPresented: $showingPhotosPicker, selection: $photoItems, maxSelectionCount: 1, matching: .videos)
            .onChange(of: photoItems) { _, items in if !items.isEmpty { Task { await importPhotos(items) } } }
            .fileImporter(isPresented: $importingFiles, allowedContentTypes: [.movie, .mpeg4Movie, .quickTimeMovie], allowsMultipleSelection: false) { result in importFiles(result) }
            .sheet(item: $pendingVideoTrim) { request in
                VideoTrimSheet(filename: request.filename, duration: request.duration,
                    onSave: { start, end in saveVideoTrim(filename: request.filename, start: start, end: end) },
                    onCancel: { discardStagedVideo(filename: request.filename) })
            }
            .alert("Video import", isPresented: Binding(get: { videoError != nil }, set: { if !$0 { videoError = nil } })) { Button("OK", role: .cancel) { videoError = nil } } message: { Text(videoError ?? "") }
        }
    }
    @MainActor private func importPhotos(_ items: [PhotosPickerItem]) async {
        guard let item = items.first else { return }
        do { if let picked = try await item.loadTransferable(type: PickedVideo.self) { try await stageVideo(from: picked.url) } }
        catch { videoError = error.localizedDescription }
    }
    private func importFiles(_ result: Result<[URL], Error>) {
        Task { @MainActor in
            do { guard let url = try result.get().first else { return }; try await stageVideo(from: url) }
            catch { videoError = error.localizedDescription }
        }
    }

    @MainActor private func stageVideo(from source: URL) async throws {
        let filename = try VideoStorageManager.importVideo(from: source)
        guard let url = VideoStorageManager.url(for: filename) else { throw VideoStorageError.copyFailed }
        do {
            let seconds = try await VideoStorageManager.duration(of: url)
            pendingVideoTrim = PendingVideoTrim(filename: filename, duration: seconds)
        } catch { VideoStorageManager.delete(filename); throw error }
    }

    private func saveVideoTrim(filename: String, start: Double, end: Double) {
        Task { @MainActor in
            do {
                let trimmed = try await VideoStorageManager.trimVideo(filename: filename, start: start, end: end)
                videoFilename = trimmed
                VideoStorageManager.delete(filename)
                pendingVideoTrim = nil
            } catch { videoError = error.localizedDescription }
        }
    }

    private func discardStagedVideo(filename: String) {
        VideoStorageManager.delete(filename)
        pendingVideoTrim = nil
    }
}

struct HistoryView: View {
    @Query(sort: \WorkoutSession.endedAt, order: .reverse) private var sessions: [WorkoutSession]
    private var weekCount: Int { sessions.filter { Calendar.current.isDate($0.endedAt, equalTo: .now, toGranularity: .weekOfYear) }.count }
    var body: some View { NavigationStack { List {
        Section { HStack { stat("This week", "\(weekCount)", "figure.run"); Spacer(); stat("All time", "\(sessions.count)", "checkmark.circle") } }
        if sessions.isEmpty { ContentUnavailableView("Your progress lives here", systemImage: "chart.bar", description: Text("Completed sessions will appear here.")) }
        ForEach(sessions) { session in VStack(alignment: .leading, spacing: 7) { HStack { Text(session.routineName).font(.headline); Spacer(); Text(session.endedAt.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary) }; Text("\(session.completedSets) sets · \(session.completedExercises) exercises · \(session.repetitions) reps").font(.subheadline).foregroundStyle(.secondary); Text("\(Int(session.endedAt.timeIntervalSince(session.startedAt) / 60)) min").font(.caption).foregroundStyle(.mint) }.padding(.vertical, 4) }
    }.navigationTitle("History") } }
    private func stat(_ title: String, _ value: String, _ icon: String) -> some View { VStack(alignment: .leading, spacing: 5) { Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary); Text(value).font(.title.bold()) } }
}

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @AppStorage("repflow.autoStartTimers") private var autoStartTimers = true
    @AppStorage("repflow.autoAdvanceTimer") private var autoAdvanceTimer = true
    @AppStorage("repflow.defaultRest") private var defaultRest = 60.0
    @Query private var routines: [Routine]
    @Query private var exercises: [Exercise]
    @Query private var sessions: [WorkoutSession]
    @Query private var progressProfiles: [ProgressProfile]
    @Query private var progressEntries: [DailyProgressEntry]
    @State private var exportURL: URL?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var message: String?
    var body: some View { NavigationStack { Form {
        Section("Workout") { Toggle("Auto-start exercise timers", isOn: $autoStartTimers); Toggle("Auto-complete when timer ends", isOn: $autoAdvanceTimer); Stepper("Default rest · \(Int(defaultRest))s", value: $defaultRest, in: 0...300, step: 15) }
        Section("Local video storage") { LabeledContent("Imported videos", value: VideoStorageManager.formatted(VideoStorageManager.totalSize())); Text("Videos are copied to RepFlow’s Application Support folder and playback never depends on the original Photos item.").font(.footnote).foregroundStyle(.secondary) }
        Section("Backup") { Button { makeBackup() } label: { Label("Export full backup", systemImage: "square.and.arrow.up") }; Button { showImporter = true } label: { Label("Restore from backup", systemImage: "square.and.arrow.down") }; Text("A backup includes routines, exercises, sessions, daily weight and progress photos, settings, and imported videos. Large media libraries create large JSON files.").font(.footnote).foregroundStyle(.secondary) }
        Section("About") { LabeledContent("RepFlow", value: "Offline workout companion"); LabeledContent("Data", value: "Stored on this device") }
    }.navigationTitle("Settings").fileExporter(isPresented: $showExporter, document: exportURL.map { JSONExportDocument(url: $0) }, contentType: .json, defaultFilename: "RepFlow-Backup") { result in if case .failure(let error) = result { message = error.localizedDescription } }.fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in restore(result) }.alert("Backup", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK") { message = nil } } message: { Text(message ?? "") } } }
    private func makeBackup() {
        do {
            let videos = try VideoStorageManager.backupFiles().map { BackupVideo(filename: $0.0, contents: $0.1) }
            let progressPhotos = try ProgressPhotoStorage.backupFiles().map { BackupProgressPhoto(filename: $0.0, contents: $0.1) }
            let data = try JSONEncoder().encode(BackupEnvelope(routines: routines.map(BackupRoutine.init), exercises: exercises.map(BackupExercise.init), sessions: sessions.map(BackupSession.init), videos: videos, autoStartTimers: autoStartTimers, autoAdvanceTimer: autoAdvanceTimer, defaultRest: defaultRest, progressProfiles: progressProfiles.map(BackupProgressProfile.init), progressEntries: progressEntries.map(BackupDailyProgress.init), progressPhotos: progressPhotos))
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("RepFlow-Backup.json"); try data.write(to: url); exportURL = url; showExporter = true
        } catch { message = error.localizedDescription }
    }
    private func restore(_ result: Result<URL, Error>) {
        do {
            let url = try result.get(); let scoped = url.startAccessingSecurityScopedResource(); defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let backup = try JSONDecoder().decode(BackupEnvelope.self, from: Data(contentsOf: url))
            for video in backup.videos { try VideoStorageManager.importBackupFile(filename: video.filename, data: video.contents) }
            for photo in backup.progressPhotos ?? [] { try ProgressPhotoStorage.importBackupFile(filename: photo.filename, data: photo.contents) }
            var exerciseByID: [UUID: Exercise] = [:]
            for value in backup.exercises { let exercise = Exercise(name: value.name, category: value.category, kind: ExerciseKind(rawValue: value.kind) ?? .repetitions, repetitions: value.repetitions, duration: value.duration, rest: value.rest, equipment: value.equipment, description: value.description, videoFilename: value.videoFilename); exercise.id = value.id; context.insert(exercise); exerciseByID[value.id] = exercise }
            for value in backup.routines { let routine = Routine(name: value.name, weekday: value.weekday, isRestDay: value.isRestDay); routine.id = value.id; context.insert(routine); for entry in value.items { guard let exercise = exerciseByID[entry.exerciseID] else { continue }; let item = RoutineExercise(exercise: exercise, order: entry.order, sets: entry.sets, repetitions: entry.repetitions, duration: entry.duration, rest: entry.rest); item.id = entry.id; item.routine = routine; routine.items.append(item); context.insert(item) } }
            for value in backup.sessions { context.insert(WorkoutSession(routineName: value.name, startedAt: value.startedAt, endedAt: value.endedAt, completedSets: value.completedSets, completedExercises: value.completedExercises, skippedExercises: value.skipped, repetitions: value.repetitions)) }
            for value in backup.progressProfiles ?? [] {
                let profile = ProgressProfile(heightCm: value.heightCm, targetWeightKg: value.targetWeightKg, sex: ProgressSex(rawValue: value.sex) ?? .woman)
                profile.id = value.id; context.insert(profile)
            }
            for value in backup.progressEntries ?? [] {
                let entry = DailyProgressEntry(day: value.day, weightKg: value.weightKg)
                entry.id = value.id; entry.bodyPhotoFilename = value.bodyPhotoFilename; entry.facePhotoFilename = value.facePhotoFilename
                entry.armsPhotoFilename = value.armsPhotoFilename; entry.legsPhotoFilename = value.legsPhotoFilename
                context.insert(entry)
            }
            autoStartTimers = backup.autoStartTimers; autoAdvanceTimer = backup.autoAdvanceTimer; defaultRest = backup.defaultRest; try context.save(); message = "Backup restored. Existing records were kept; restore adds a second copy of each record."
        } catch { message = "Could not restore backup: \(error.localizedDescription)" }
    }
}

private struct JSONExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let url: URL
    init(url: URL) { self.url = url }
    init(configuration: ReadConfiguration) throws { let url = FileManager.default.temporaryDirectory.appendingPathComponent("RepFlow-Backup.json"); try configuration.file.regularFileContents?.write(to: url); self.url = url }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: try Data(contentsOf: url)) }
}

private struct BackupEnvelope: Codable { var routines: [BackupRoutine]; var exercises: [BackupExercise]; var sessions: [BackupSession]; var videos: [BackupVideo]; var autoStartTimers: Bool; var autoAdvanceTimer: Bool; var defaultRest: Double; var progressProfiles: [BackupProgressProfile]? = nil; var progressEntries: [BackupDailyProgress]? = nil; var progressPhotos: [BackupProgressPhoto]? = nil }
private struct BackupVideo: Codable { var filename: String; var contents: Data }
private struct BackupProgressPhoto: Codable { var filename: String; var contents: Data }
private struct BackupProgressProfile: Codable { var id: UUID; var heightCm: Double; var targetWeightKg: Double; var sex: String; init(_ profile: ProgressProfile) { id = profile.id; heightCm = profile.heightCm; targetWeightKg = profile.targetWeightKg; sex = profile.sexRaw } }
private struct BackupDailyProgress: Codable { var id: UUID; var day: Date; var weightKg: Double?; var bodyPhotoFilename: String?; var facePhotoFilename: String?; var armsPhotoFilename: String?; var legsPhotoFilename: String?; init(_ entry: DailyProgressEntry) { id = entry.id; day = entry.day; weightKg = entry.weightKg; bodyPhotoFilename = entry.bodyPhotoFilename; facePhotoFilename = entry.facePhotoFilename; armsPhotoFilename = entry.armsPhotoFilename; legsPhotoFilename = entry.legsPhotoFilename } }
private struct BackupExercise: Codable { var id: UUID; var name: String; var category: String; var kind: String; var repetitions: Int; var duration: Int; var rest: Int; var equipment: String; var description: String; var videoFilename: String?; init(_ e: Exercise) { id=e.id; name=e.name; category=e.category; kind=e.kindRaw; repetitions=e.defaultRepetitions; duration=e.defaultDuration; rest=e.defaultRest; equipment=e.equipment; description=e.descriptionText; videoFilename=e.videoFilename } }
private struct BackupRoutine: Codable { var id: UUID; var name: String; var weekday: Int; var isRestDay: Bool; var items: [BackupItem]; init(_ r: Routine) { id=r.id; name=r.name; weekday=r.weekday; isRestDay=r.isRestDay; items=r.items.sorted(by: {$0.order < $1.order}).map(BackupItem.init) } }
private struct BackupItem: Codable { var id: UUID; var exerciseID: UUID; var order: Int; var sets: Int; var repetitions: Int; var duration: Int; var rest: Int; init(_ i: RoutineExercise) { id=i.id; exerciseID=i.exercise?.id ?? UUID(); order=i.order; sets=i.sets; repetitions=i.repetitions; duration=i.duration; rest=i.rest } }
private struct BackupSession: Codable { var name: String; var startedAt: Date; var endedAt: Date; var completedSets: Int; var completedExercises: Int; var skipped: Int; var repetitions: Int; init(_ s: WorkoutSession) { name=s.routineName; startedAt=s.startedAt; endedAt=s.endedAt; completedSets=s.completedSets; completedExercises=s.completedExercises; skipped=s.skippedExercises; repetitions=s.repetitions } }
