import SwiftUI
import SwiftData
import PhotosUI
import Vision
import UniformTypeIdentifiers
import UIKit

private enum ImportedExerciseMatcher {
    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }

    static func find(_ name: String, in library: [Exercise]) -> Exercise? {
        let target = key(name)
        guard !target.isEmpty else { return nil }
        return library.first { key($0.name) == target }
    }
}

struct RoutineImportView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \Exercise.name) private var library: [Exercise]
    let defaultWeekday: Int
    @State private var text = ""
    @State private var parsed: [ParsedRoutine] = []
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var error: String?
    @State private var showingPreview = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Paste a routine") { TextEditor(text: $text).frame(minHeight: 180); Button("Preview routine") { preview() }.buttonStyle(.borderedProminent).tint(.mint).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
                Section("Import another way") {
                    Button { showFileImporter = true } label: { Label("Choose text file", systemImage: "doc.text") }
                    PhotosPicker(selection: $selectedPhoto, matching: .images) { Label("Scan a screenshot with on-device OCR", systemImage: "viewfinder") }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
                Section { Text("Text parsing and screenshot recognition happen on this iPhone. Review every result before saving.").font(.footnote).foregroundStyle(.secondary) }
            }.navigationTitle("Import Routine").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.plainText, .text]) { result in
                    do { text = try String(contentsOf: result.get(), encoding: .utf8); preview() } catch { self.error = error.localizedDescription }
                }
                .onChange(of: selectedPhoto) { _, item in if let item { Task { await recognize(item) } } }
                .sheet(isPresented: $showingPreview) { ImportPreviewView(routines: $parsed, library: library, save: save) }
        }
    }
    private func preview() { parsed = RoutineParser.parse(text, defaultWeekday: defaultWeekday); if parsed.isEmpty { error = "No exercises were recognised. Try lines like ‘Chest Press 3x12’ or ‘Plank 3x45 seconds’." } else { error = nil; showingPreview = true } }
    @MainActor private func recognize(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data)?.cgImage else { error = "Could not load that screenshot."; return }
            let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate; request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: image).perform([request])
            text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            preview()
        } catch { self.error = error.localizedDescription }
    }
    private func save(_ routines: [ParsedRoutine]) {
        var exercisesByName: [String: Exercise] = [:]
        for exercise in library {
            let key = ImportedExerciseMatcher.key(exercise.name)
            if !key.isEmpty && exercisesByName[key] == nil { exercisesByName[key] = exercise }
        }
        for parsedRoutine in routines {
            let routine = Routine(name: parsedRoutine.name, weekday: parsedRoutine.weekday == 0 ? defaultWeekday : parsedRoutine.weekday)
            context.insert(routine)
            for (index, item) in parsedRoutine.exercises.enumerated() {
                let key = ImportedExerciseMatcher.key(item.name)
                let exercise: Exercise
                if let existing = exercisesByName[key] {
                    exercise = existing
                } else {
                    exercise = Exercise(name: ExerciseNameMatcher.cleaned(item.name), kind: item.kind, repetitions: item.repetitions, duration: item.duration)
                    context.insert(exercise)
                    exercisesByName[key] = exercise
                }
                let link = RoutineExercise(exercise: exercise, order: index, sets: item.sets, repetitions: item.repetitions, duration: item.duration)
                link.routine = routine; routine.items.append(link); context.insert(link)
            }
        }
        try? context.save(); showingPreview = false; dismiss()
    }
}

private struct ImportPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var routines: [ParsedRoutine]
    let library: [Exercise]
    let save: ([ParsedRoutine]) -> Void
    var body: some View {
        NavigationStack {
            List {
                Section("Exercise mapping") {
                    Text("Review the names below, then tap Save. RepFlow will link matching exercises from your library and create a library exercise for each new name.")
                        .font(.footnote).foregroundStyle(.secondary)
                    LabeledContent("Library matches", value: "\(matchedExerciseCount)")
                    LabeledContent("New exercises to create", value: "\(newExerciseCount)")
                }
                ForEach($routines) { $routine in
                    Section { TextField("Workout name", text: $routine.name); Picker("Day", selection: $routine.weekday) { ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) } }
                        ForEach($routine.exercises) { $exercise in
                            let matchedExercise = ImportedExerciseMatcher.find(exercise.name, in: library) != nil
                            VStack(alignment: .leading, spacing: 8) {
                                TextField("Exercise", text: $exercise.name)
                                Label(matchedExercise ? "Matched to exercise library" : "New exercise — created on Save", systemImage: matchedExercise ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.caption).foregroundStyle(matchedExercise ? Color.mint : Color.secondary)
                                Picker("Type", selection: $exercise.kind) { ForEach(ExerciseKind.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                                Stepper("Sets · \(exercise.sets)", value: $exercise.sets, in: 1...20)
                                if exercise.kind == .timed { Stepper("Duration · \(exercise.duration)s", value: $exercise.duration, in: 1...3600, step: 5) }
                                else { Stepper("Reps · \(exercise.repetitions)", value: $exercise.repetitions, in: 1...500) }
                            }.padding(.vertical, 5)
                        }.onDelete { routine.exercises.remove(atOffsets: $0) }.onMove { routine.exercises.move(fromOffsets: $0, toOffset: $1) }
                    }
                }
            }.navigationTitle("Review Import").toolbar { ToolbarItem(placement: .cancellationAction) { Button("Back") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { save(routines) } }; ToolbarItem(placement: .topBarLeading) { EditButton() } }
        }
    }
    private var matchedExerciseCount: Int {
        Set(routines.flatMap(\.exercises).map { ImportedExerciseMatcher.key($0.name) }.filter { key in
            !key.isEmpty && library.contains { ImportedExerciseMatcher.key($0.name) == key }
        }).count
    }
    private var newExerciseCount: Int {
        Set(routines.flatMap(\.exercises).map { ImportedExerciseMatcher.key($0.name) }.filter { key in
            !key.isEmpty && !library.contains { ImportedExerciseMatcher.key($0.name) == key }
        }).count
    }
}
