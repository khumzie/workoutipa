import Foundation

enum RoutineParser {
    private static let weekdays: [String: Int] = ["sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7]
    private static let timedWords = ["plank", "wall sit", "dead hang", "hold", "stretch", "hollow body"]
    private static let pattern = #"(?i)(\d+)\s*(?:sets?\s*)?(?:x|×|of)\s*(\d+)\s*(seconds?|secs?|s|minutes?|mins?|min)?\b"#

    static func parse(_ text: String, defaultWeekday: Int? = nil) -> [ParsedRoutine] {
        var groups: [(String, Int, [String])] = []
        var name = "Imported Workout"
        var day = defaultWeekday ?? Calendar.current.component(.weekday, from: .now)
        var lines: [String] = []
        func flush() { if !lines.isEmpty { groups.append((name, day, lines)); lines = [] } }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            if let entry = weekdays.first(where: { line.lowercased().hasPrefix($0.key) }) {
                flush(); day = entry.value
                let cleaned = line.replacingOccurrences(of: #"(?i)^\s*(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\s*[-:]?\s*"#, with: "", options: .regularExpression)
                name = cleaned.isEmpty ? "\(entry.key.capitalized) Workout" : cleaned
            } else if lines.isEmpty && !line.contains(where: \.isNumber) && line.count < 50 { name = line }
            else { lines.append(line) }
        }
        flush()
        return groups.map { ParsedRoutine(name: $0.0, weekday: $0.1, exercises: $0.2.compactMap(parseExercise)) }.filter { !$0.exercises.isEmpty }
    }

    static func parseExercise(_ line: String) -> ParsedExercise? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = line as NSString
        guard let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let values = (1...3).map { index -> String in let range = match.range(at: index); return range.location == NSNotFound ? "" : ns.substring(with: range) }
        let sets = Int(values[0]) ?? 3
        let amount = Int(values[1]) ?? 10
        let unit = values[2]
        let exerciseName = ns.substring(to: match.range.location).trimmingCharacters(in: CharacterSet(charactersIn: " :-\t()[]{}"))
        guard !exerciseName.isEmpty else { return nil }
        let timed = !unit.isEmpty || timedWords.contains(where: { exerciseName.lowercased().contains($0) })
        let duration = unit.lowercased().hasPrefix("m") ? amount * 60 : amount
        return ParsedExercise(name: exerciseName, kind: timed ? .timed : .repetitions, sets: max(1, sets), repetitions: amount, duration: timed ? duration : 45)
    }
}
