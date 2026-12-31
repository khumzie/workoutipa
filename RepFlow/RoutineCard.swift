import SwiftUI
import SwiftData

struct RoutineCard: View {
    @Environment(\.modelContext) private var context
    @Bindable var routine: Routine
    @State private var showEditor = false
    @State private var showPlayer = false
    var body: some View {
        ContentCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) { Text(routine.name).font(.title3.bold()); Text(routine.isRestDay ? "Rest day" : "\(routine.items.count) exercises · ~\(estimatedMinutes) min").font(.subheadline).foregroundStyle(.secondary) }
                Spacer(); Menu { Button("Edit workout", systemImage: "pencil") { showEditor = true }; Button("Duplicate", systemImage: "plus.square.on.square") { duplicate() }; Button("Delete", systemImage: "trash", role: .destructive) { context.delete(routine) } } label: { Image(systemName: "ellipsis").font(.title3).foregroundStyle(.secondary).padding(8) }
            }
            if !routine.isRestDay && !routine.items.isEmpty { Button { showPlayer = true } label: { Label("Start workout", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14) }.buttonStyle(.borderedProminent).tint(RepFlowStyle.accent).foregroundStyle(.black) }
            else if routine.isRestDay { Label("Recovery is part of the plan", systemImage: "bed.double.fill").font(.caption).foregroundStyle(.secondary) }
        }.sheet(isPresented: $showEditor) { RoutineEditorView(routine: routine) }.fullScreenCover(isPresented: $showPlayer) { WorkoutPlayerView(routine: routine, onDone: { showPlayer = false }) }
    }
    private var estimatedMinutes: Int { max(1, routine.items.reduce(0) { $0 + ($1.sets * ($1.exercise?.kind == .timed ? $1.duration : 35 + $1.rest)) } / 60) }
    private func duplicate() {
        let copy = Routine(name: "\(routine.name) Copy", weekday: routine.weekday, isRestDay: routine.isRestDay); context.insert(copy)
        for item in routine.items.sorted(by: { $0.order < $1.order }) { if let exercise = item.exercise { let next = RoutineExercise(exercise: exercise, order: item.order, sets: item.sets, repetitions: item.repetitions, duration: item.duration, rest: item.rest); next.routine = copy; copy.items.append(next); context.insert(next) } }
    }
}
