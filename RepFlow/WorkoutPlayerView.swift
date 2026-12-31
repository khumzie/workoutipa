import SwiftUI
import SwiftData
import AVKit

struct WorkoutPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var routine: Routine
    var onDone: () -> Void = {}
    @StateObject private var video = LoopingVideoPlayer()
    @State private var exerciseIndex = 0
    @State private var setIndex = 1
    @State private var mode: Mode = .exercise
    @State private var startedAt = Date()
    @State private var timerStarted: Date?
    @State private var remainingAtPause: TimeInterval = 0
    @State private var now = Date()
    @State private var completedSets = 0
    @State private var completedExercises = 0
    @State private var repetitions = 0
    @State private var skipped = 0
    @State private var finished = false
    @AppStorage("repflow.autoStartTimers") private var autoStartTimers = true
    @AppStorage("repflow.autoAdvanceTimer") private var autoAdvanceTimer = true
    private var items: [RoutineExercise] { routine.items.sorted(by: { $0.order < $1.order }) }
    private var item: RoutineExercise? { items.indices.contains(exerciseIndex) ? items[exerciseIndex] : nil }
    private var exercise: Exercise? { item?.exercise }
    private var isTimed: Bool { exercise?.kind == .timed }
    private var totalRounds: Int { items.map(\.sets).max() ?? 1 }
    private var remaining: TimeInterval { timerStarted.map { max(0, remainingAtPause - now.timeIntervalSince($0)) } ?? remainingAtPause }
    private enum Mode { case exercise, rest }
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if finished { completionView }
            else if let item, let exercise { player(item, exercise) }
            else { ContentUnavailableView("Workout is empty", systemImage: "dumbbell", description: Text("Add exercises before starting.")) }
        }.statusBarHidden().task { if remainingAtPause == 0 { remainingAtPause = TimeInterval(item?.duration ?? 0) }; video.load(exercise?.videoFilename); if autoStartTimers && isTimed { startTimer() } }
            .task { while !Task.isCancelled { try? await Task.sleep(for: .seconds(0.25)); now = .now; if mode == .exercise && isTimed && timerStarted != nil && remaining <= 0 { timerStarted = nil; if autoAdvanceTimer { completeSet() } }; if mode == .rest && timerStarted != nil && remaining <= 0 { endRest() } } }
            .onChange(of: finished) { _, isFinished in if isFinished { saveSession() } }
            .onDisappear { video.pause() }
    }
    @ViewBuilder private func player(_ item: RoutineExercise, _ exercise: Exercise) -> some View {
        GeometryReader { geometry in
            VStack(spacing: 14) {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).background(.white.opacity(0.1), in: Circle()) }
                    Spacer(); Text("\(exerciseIndex + 1) / \(items.count)").font(.subheadline.bold()); Spacer()
                    Button { if video.player?.timeControlStatus == .playing { video.pause() } else { video.play() } } label: { Image(systemName: video.player?.timeControlStatus == .playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44).background(.white.opacity(0.1), in: Circle()) }
                }
                VStack(spacing: 7) {
                    Text(exercise.name.uppercased()).font(.title2.bold()).multilineTextAlignment(.center)
                    Text("ROUND \(setIndex) OF \(totalRounds)  ·  \(isTimed ? "TIMED" : "\(item.repetitions) REPS")").font(.caption.weight(.heavy)).tracking(1.5).foregroundStyle(RepFlowStyle.accent)
                    if isTimed && mode == .exercise {
                        Text(timeString(Int(remaining.rounded(.up)))).font(.system(size: 42, weight: .bold, design: .rounded)).monospacedDigit()
                        timerControls
                    }
                }.frame(maxWidth: .infinity).padding(.vertical, 12).padding(.horizontal, 14).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
                Group {
                    if let player = video.player { VideoPlayer(player: player).disabled(true) }
                    else { ZStack { RoundedRectangle(cornerRadius: 18).fill(Color(red: 0.12, green: 0.19, blue: 0.18)); Image(systemName: "figure.strengthtraining.traditional").font(.system(size: 70, weight: .ultraLight)).foregroundStyle(.white.opacity(0.25)) } }
                }.frame(height: max(180, (geometry.size.height - (mode == .rest ? 400 : 200)) * 0.8)).clipShape(RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.12), lineWidth: 1))
                if mode == .rest { restPanel }
                else if let next = upNextDescription { Label("NEXT: \(next)", systemImage: "arrow.right").font(.caption.bold()).foregroundStyle(.white.opacity(0.72)).lineLimit(1) }
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    Button { goPrevious() } label: { Image(systemName: "backward.end.fill").frame(width: 54, height: 58) }.buttonStyle(.bordered).tint(.white.opacity(0.6))
                    Button { mode == .rest ? endRest() : completeSet() } label: { Text(mode == .rest ? "SKIP REST" : "COMPLETE SET").font(.headline.bold()).tracking(0.6).frame(maxWidth: .infinity).frame(height: 58) }.buttonStyle(.borderedProminent).tint(RepFlowStyle.accent).foregroundStyle(.black)
                    Button { skipExercise() } label: { Image(systemName: "forward.end.fill").frame(width: 54, height: 58) }.buttonStyle(.bordered).tint(.white.opacity(0.6))
                }
            }.padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 18)
        }
    }
    private var timerControls: some View {
        HStack(spacing: 25) {
            Button { remainingAtPause = TimeInterval(item?.duration ?? 0); timerStarted = nil } label: { Image(systemName: "arrow.counterclockwise") }
            Button { if timerStarted == nil { startTimer() } else { remainingAtPause = remaining; timerStarted = nil } } label: { Label(timerStarted == nil ? "Start timer" : "Pause", systemImage: timerStarted == nil ? "play.fill" : "pause.fill").font(.headline) }
        }.buttonStyle(.bordered).tint(.white)
    }
    private var restPanel: some View {
        VStack(spacing: 12) { Text("REST").font(.caption.weight(.heavy)).tracking(3).foregroundStyle(RepFlowStyle.accent); Text(timeString(Int(remaining.rounded(.up)))).font(.system(size: 58, weight: .bold, design: .rounded)).monospacedDigit(); if let next = upNextDescription { Text("UP NEXT · \(next)").font(.caption.bold()).foregroundStyle(.secondary) }; HStack { Button("− 15s") { remainingAtPause = max(0, remaining + 15) }; Button("+ 15s") { remainingAtPause = remaining + 15 } }.buttonStyle(.bordered).tint(.white); Button(timerStarted == nil ? "Resume rest" : "Pause rest") { if timerStarted == nil { startTimer() } else { remainingAtPause = remaining; timerStarted = nil } }.buttonStyle(.borderedProminent).tint(RepFlowStyle.accent).foregroundStyle(.black) }.padding(14).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }
    private var completionView: some View {
        VStack(spacing: 18) { Spacer(); Image(systemName: "checkmark.circle.fill").font(.system(size: 78)).foregroundStyle(RepFlowStyle.accent); Text("Workout complete").font(.largeTitle.bold()); Text(routine.name).font(.title3).foregroundStyle(.secondary); ContentCard { metric("Sets completed", "\(completedSets)"); metric("Exercises", "\(completedExercises)"); metric("Repetitions", "\(repetitions)"); metric("Duration", timeString(Int(Date.now.timeIntervalSince(startedAt)))) }; Spacer(); Button { onDone(); dismiss() } label: { Text("Done").font(.headline).frame(maxWidth: .infinity).padding().background(RepFlowStyle.accent, in: RoundedRectangle(cornerRadius: 16)).foregroundStyle(.black).contentShape(RoundedRectangle(cornerRadius: 16)) }.buttonStyle(.plain).accessibilityLabel("Done") }.padding(24)
    }
    private func metric(_ name: String, _ value: String) -> some View { HStack { Text(name).foregroundStyle(.secondary); Spacer(); Text(value).bold() } }
    private func startTimer() { timerStarted = .now }
    private var upNextDescription: String? { guard let next = nextPosition(after: exerciseIndex, round: setIndex) else { return nil }; return "\(items[next.exercise].exercise?.name ?? "Exercise") · Round \(next.round)" }
    private func completeSet() {
        guard let item else { return }; completedSets += 1; repetitions += isTimed ? 0 : item.repetitions
        if setIndex == item.sets { completedExercises += 1 }
        guard let next = nextPosition(after: exerciseIndex, round: setIndex) else { finished = true; timerStarted = nil; return }
        if item.rest > 0 { mode = .rest; remainingAtPause = TimeInterval(item.rest); timerStarted = .now; pendingPosition = next }
        else { move(to: next) }
    }
    @State private var pendingPosition: Position?
    private struct Position { var exercise: Int; var round: Int }
    private func nextPosition(after index: Int, round: Int) -> Position? {
        if index + 1 < items.count, let next = items.indices.dropFirst(index + 1).first(where: { items[$0].sets >= round }) { return Position(exercise: next, round: round) }
        let nextRound = round + 1
        if nextRound <= totalRounds, let first = items.indices.first(where: { items[$0].sets >= nextRound }) { return Position(exercise: first, round: nextRound) }
        return nil
    }
    private func move(to position: Position) {
        let exerciseChanged = exerciseIndex != position.exercise
        exerciseIndex = position.exercise; setIndex = position.round; mode = .exercise; timerStarted = nil
        remainingAtPause = TimeInterval(items[position.exercise].duration)
        if exerciseChanged { video.load(items[position.exercise].exercise?.videoFilename) }
        if autoStartTimers && items[position.exercise].exercise?.kind == .timed { startTimer() }
    }
    private func endRest() { guard let pending = pendingPosition else { return }; pendingPosition = nil; move(to: pending) }
    private func skipExercise() { skipped += 1; if let next = nextPosition(after: exerciseIndex, round: setIndex) { pendingPosition = nil; move(to: next) } else { finished = true; timerStarted = nil } }
    private func goPrevious() { if setIndex > 1 { move(to: Position(exercise: exerciseIndex, round: setIndex - 1)) } else if exerciseIndex > 0 { let previous = items[exerciseIndex - 1]; move(to: Position(exercise: exerciseIndex - 1, round: min(setIndex, previous.sets))) } }
    private func saveSession() { guard !saved else { return }; saved = true; context.insert(WorkoutSession(routineName: routine.name, startedAt: startedAt, endedAt: .now, completedSets: completedSets, completedExercises: completedExercises, skippedExercises: skipped, repetitions: repetitions)); try? context.save() }
    @State private var saved = false
    private func timeString(_ seconds: Int) -> String { String(format: "%02d:%02d", max(0, seconds) / 60, max(0, seconds) % 60) }
}
