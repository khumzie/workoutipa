import SwiftUI

struct RoutineExerciseEditorView: View {
    @Bindable var item: RoutineExercise
    let onDelete: () -> Void
    @State private var expanded = false
    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Stepper("Sets · \(item.sets)", value: $item.sets, in: 1...20)
            if item.exercise?.kind == .timed { Stepper("Duration · \(item.duration)s", value: $item.duration, in: 1...3600, step: 5) }
            else { Stepper("Repetitions · \(item.repetitions)", value: $item.repetitions, in: 1...500) }
            Stepper("Rest · \(item.rest)s", value: $item.rest, in: 0...600, step: 5)
            Button("Remove from workout", role: .destructive, action: onDelete)
        } label: {
            HStack { Image(systemName: item.exercise?.kind == .timed ? "timer" : "repeat").foregroundStyle(.mint); VStack(alignment: .leading) { Text(item.exercise?.name ?? "Exercise").font(.headline); Text(item.exercise?.category ?? "Custom").font(.caption).foregroundStyle(.secondary) }; Spacer(); Text("\(item.sets) sets").font(.caption).foregroundStyle(.secondary) }
        }
    }
}
