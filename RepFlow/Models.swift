import Foundation
import SwiftData

enum ExerciseKind: String, Codable, CaseIterable, Identifiable {
    case repetitions = "Repetitions"
    case timed = "Timed"
    var id: String { rawValue }
}

enum ExerciseNameMatcher {
    static func cleaned(_ name: String) -> String {
        let pattern = #"^\s*(?:(?:[-*•◦▪‣]+)\s*|\d+\s*[.)]\s*)+"#
        let value = name.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func tokens(_ name: String) -> [String] {
        cleaned(name)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { token in
                switch token {
                case "dumbell", "dumbbells", "dumbells", "db": return "dumbbell"
                default: return String(token)
                }
            }
    }

    static func key(_ name: String) -> String { tokens(name).sorted().joined(separator: " ") }

    static func matches(_ query: String, name: String, category: String) -> Bool {
        let wanted = tokens(query)
        guard !wanted.isEmpty else { return true }
        let available = tokens(name + " " + category)
        return wanted.allSatisfy { word in
            available.contains { candidate in
                candidate == word || (word.count >= 3 && candidate.hasPrefix(word)) || (candidate.count >= 3 && word.hasPrefix(candidate))
            }
        }
    }
}

enum ProgressSex: String, Codable, CaseIterable, Identifiable {
    case man = "Man"
    case woman = "Woman"
    var id: String { rawValue }
}

enum ProgressPhotoKind: String, Codable, CaseIterable, Identifiable {
    case body = "Full body"
    case face = "Face"
    case arms = "Arms"
    case legs = "Legs"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .body: return "figure.stand"; case .face: return "face.smiling"; case .arms: return "figure.arms.open"; case .legs: return "figure.walk" }
    }
}

@Model
final class ProgressProfile {
    var id: UUID
    var heightCm: Double
    var targetWeightKg: Double
    var sexRaw: String
    var createdAt: Date
    var sex: ProgressSex { get { ProgressSex(rawValue: sexRaw) ?? .woman } set { sexRaw = newValue.rawValue } }

    init(heightCm: Double, targetWeightKg: Double, sex: ProgressSex) {
        id = UUID(); self.heightCm = heightCm; self.targetWeightKg = targetWeightKg
        sexRaw = sex.rawValue; createdAt = .now
    }
}

@Model
final class DailyProgressEntry {
    var id: UUID
    var day: Date
    var weightKg: Double?
    var bodyPhotoFilename: String?
    var facePhotoFilename: String?
    var armsPhotoFilename: String?
    var legsPhotoFilename: String?

    init(day: Date, weightKg: Double? = nil) {
        id = UUID(); self.day = Calendar.current.startOfDay(for: day); self.weightKg = weightKg
        bodyPhotoFilename = nil; facePhotoFilename = nil; armsPhotoFilename = nil; legsPhotoFilename = nil
    }

    func photoFilename(for kind: ProgressPhotoKind) -> String? {
        switch kind { case .body: return bodyPhotoFilename; case .face: return facePhotoFilename; case .arms: return armsPhotoFilename; case .legs: return legsPhotoFilename }
    }

    func setPhotoFilename(_ filename: String?, for kind: ProgressPhotoKind) {
        switch kind { case .body: bodyPhotoFilename = filename; case .face: facePhotoFilename = filename; case .arms: armsPhotoFilename = filename; case .legs: legsPhotoFilename = filename }
    }
}

@Model
final class Routine {
    var id: UUID
    var name: String
    var weekday: Int
    var isRestDay: Bool
    var createdAt: Date
    @Relationship(deleteRule: .cascade, inverse: \RoutineExercise.routine) var items: [RoutineExercise]

    init(name: String, weekday: Int = Calendar.current.component(.weekday, from: .now), isRestDay: Bool = false) {
        id = UUID(); self.name = name; self.weekday = weekday; self.isRestDay = isRestDay
        createdAt = .now; items = []
    }
}

@Model
final class Exercise {
    var id: UUID
    var name: String
    var category: String
    var kindRaw: String
    var defaultRepetitions: Int
    var defaultDuration: Int
    var defaultRest: Int
    var equipment: String
    var descriptionText: String
    var videoFilename: String?
    @Relationship(deleteRule: .nullify, inverse: \RoutineExercise.exercise) var routineUses: [RoutineExercise]

    var kind: ExerciseKind { get { ExerciseKind(rawValue: kindRaw) ?? .repetitions } set { kindRaw = newValue.rawValue } }
    init(name: String, category: String = "Custom", kind: ExerciseKind = .repetitions, repetitions: Int = 10, duration: Int = 45, rest: Int = 60, equipment: String = "", description: String = "", videoFilename: String? = nil) {
        id = UUID(); self.name = name; self.category = category; kindRaw = kind.rawValue
        defaultRepetitions = repetitions; defaultDuration = duration; defaultRest = rest
        self.equipment = equipment; descriptionText = description; self.videoFilename = videoFilename; routineUses = []
    }
}

@Model
final class RoutineExercise {
    var id: UUID
    var order: Int
    var sets: Int
    var repetitions: Int
    var duration: Int
    var rest: Int
    var routine: Routine?
    var exercise: Exercise?
    init(exercise: Exercise, order: Int, sets: Int? = nil, repetitions: Int? = nil, duration: Int? = nil, rest: Int? = nil) {
        id = UUID(); self.exercise = exercise; self.order = order
        self.sets = max(1, sets ?? 3); self.repetitions = max(1, repetitions ?? exercise.defaultRepetitions)
        self.duration = max(1, duration ?? exercise.defaultDuration); self.rest = max(0, rest ?? exercise.defaultRest)
    }
}

@Model
final class WorkoutSession {
    var id: UUID
    var routineName: String
    var startedAt: Date
    var endedAt: Date
    var completedSets: Int
    var completedExercises: Int
    var skippedExercises: Int
    var repetitions: Int
    init(routineName: String, startedAt: Date, endedAt: Date, completedSets: Int, completedExercises: Int, skippedExercises: Int, repetitions: Int) {
        id = UUID(); self.routineName = routineName; self.startedAt = startedAt; self.endedAt = endedAt
        self.completedSets = completedSets; self.completedExercises = completedExercises; self.skippedExercises = skippedExercises; self.repetitions = repetitions
    }
}

struct ParsedExercise: Identifiable {
    let id = UUID()
    var name: String
    var kind: ExerciseKind
    var sets: Int
    var repetitions: Int
    var duration: Int
}

struct ParsedRoutine: Identifiable {
    let id = UUID()
    var name: String
    var weekday: Int
    var exercises: [ParsedExercise]
}
