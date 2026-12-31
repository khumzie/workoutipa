import SwiftUI
import SwiftData
import AVKit

struct WorkoutPlayerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var routine: Routine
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
    @AppStorage("repflow.autoStartTimers") private var autoStartTimers = false
    @AppStorage("repflow.autoAdvanceTimer") private var autoAdvanceTimer = true
    private var items: [RoutineExercise] { routine.items.sorted(by: { $0.order < $1.order }) }
    private var item: RoutineExercise? { items.indices.contains(exerciseIndex) ? items[exerciseIndex] : nil }
    private var exercise: Exercise? { item?.exercise }
    private var isTimed: Bool { exercise?.kind == .timed }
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
            .onChange(of: exerciseIndex) { _, _ in loadCurrent() }
            .onDisappear { video.pause() }
    }
    @ViewBuilder private func player(_ item: RoutineExercise, _ exercise: Exercise) -> some View {
        ZStack(alignment: .bottom) {
            if let player = video.player { VideoPlayer(player: player).ignoresSafeArea().disabled(true).overlay(Color.black.opacity(0.15)) }
            else { LinearGradient(colors: [Color(red: 0.12, green: 0.19, blue: 0.18), .black], startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea(); Image(systemName: "figure.strengthtraining.traditional").font(.system(size: 120, weight: .ultraLight)).foregroundStyle(.white.opacity(0.2)).frame(maxHeight: .infinity) }
            LinearGradient(colors: [.clear, .black.opacity(0.55), .black], startPoint: .center, endPoint: .bottom).ignoresSafeArea()
            VStack(spacing: 18) {
                HStack { Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }; Spacer(); Text("\(exerciseIndex + 1) / \(items.count)").font(.subheadline.bold()); Spacer(); Button { if video.player?.timeControlStatus == .playing { video.pause() } else { video.play() } } label: { Image(systemName: video.player?.timeControlStatus == .playing ? "pause.fill" : "play.fill").frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) } }
                Spacer(minLength: 100)
                if mode == .rest { restPanel } else {
                    VStack(spacing: 8) {
                        Text(exercise.name.uppercased()).font(.title.bold()).multilineTextAlignment(.center)
                        Text("SET \(setIndex) OF \(item.sets)").font(.caption.weight(.heavy)).tracking(2).foregroundStyle(RepFlowStyle.accent)
                        Text(isTimed ? timeString(Int(remaining.rounded(.up))) : "\(item.repetitions) REPS").font(.system(size: 51, weight: .bold, design: .rounded)).monospacedDigit()
                        if isTimed { timerControls }
                    }.padding(.horizontal, 14)
                }
                Spacer(minLength: 8)
                if let next = nextDescription { HStack(spacing: 7) { Image(systemName: "arrow.right"); Text("NEXT: \(next)").lineLimit(1) }.font(.caption.bold()).foregroundStyle(.white.opacity(0.72)) }
                HStack(spacing: 12) {
                    Button { goPrevious() } label: { Image(systemName: "backward.end.fill").frame(width: 54, height: 60) }.buttonStyle(.bordered).tint(.white.opacity(0.6))
                    Button { mode == .rest ? endRest() : completeSet() } label: { Text(mode == .rest ? "SKIP REST" : "COMPLETE SET").font(.headline.bold()).tracking(0.6).frame(maxWidth: .infinity).frame(height: 60) }.buttonStyle(.borderedProminent).tint(RepFlowStyle.accent).foregroundStyle(.black)
                    Button { skipExercise() } label: { Image(systemName: "forward.end.fill").frame(width: 54, height: 60) }.buttonStyle(.bordered).tint(.white.opacity(0.6))
                }
            }.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 25)
        }
    }
    private var timerControls: some View {
        HStack(spacing: 25) {
            Button { remainingAtPause = TimeInterval(item?.duration ?? 0); timerStarted = nil } label: { Image(systemName: "arrow.counterclockwise") }
            Button { if timerStarted == nil { startTimer() } else { remainingAtPause = remaining; timerStarted = nil } } label: { Label(timerStarted == nil ? "Start timer" : "Pause", systemImage: timerStarted == nil ? "play.fill" : "pause.fill").font(.headline) }
        }.buttonStyle(.bordered).tint(.white)
    }
    private var restPanel: some View {
        VStack(spacing: 12) { Text("REST").font(.caption.weight(.heavy)).tracking(3).foregroundStyle(RepFlowStyle.accent); Text(timeString(Int(remaining.rounded(.up)))).font(.system(size: 58, weight: .bold, design: .rounded)).monospacedDigit(); if let next = nextDescription { Text("UP NEXT · \(next)").font(.caption.bold()).foregroundStyle(.secondary) }; HStack { Button("− 15s") { remainingAtPause = max(0, remaining + 15) }; Button("+ 15s") { remainingAtPause = remaining + 15 } }.buttonStyle(.bordered).tint(.white); Button(timerStarted == nil ? "Resume rest" : "Pause rest") { if timerStarted == nil { startTimer() } else { remainingAtPause = remaining; timerStarted = nil } }.buttonStyle(.borderedProminent).tint(RepFlowStyle.accent).foregroundStyle(.black) }.padding(20).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }
    private var completionView: some View {
        VStack(spacing: 18) { Spacer(); Image(systemName: "checkmark.circle.fill").font(.system(size: 78)).foregroundStyle(RepFlowStyle.accent); Text("Workout complete").font(.largeTitle.bold()); Text(routine.name).font(.title3).foregroundStyle(.secondary); ContentCard { metric("Sets completed", "\(completedSets)"); metric("Exercises", "\(completedExercises)"); metric("Repetitions", "\(repetitions)"); metric("Duration", timeString(Int(Date.now.timeIntervalSince(startedAt)))) }; Spacer(); Button("Done") { dismiss() }.font(.headline).frame(maxWidth: .infinity).padding().background(RepFlowStyle.accent, in: RoundedRectangle(cornerRadius: 16)).foregroundStyle(.black) }.padding(24).task { saveSession() }
    }
    private func metric(_ name: String, _ value: String) -> some View { HStack { Text(name).foregroundStyle(.secondary); Spacer(); Text(value).bold() } }
    private var nextDescription: String? { if let item, setIndex < item.sets { return "\(exercise?.name ?? "Exercise") · Set \(setIndex + 1)" }; let next = exerciseIndex + 1; return items.indices.contains(next) ? "\(items[next].exercise?.name ?? "Exercise") · Set 1" : nil }
    private func startTimer() { timerStarted = .now }
    private func completeSet() {
        guard let item else { return }; completedSets += 1; repetitions += isTimed ? 0 : item.repetitions
        if setIndex < item.sets { setIndex += 1; if item.rest > 0 { mode = .rest; remainingAtPause = TimeInterval(item.rest); timerStarted = .now } else { mode = .exercise; remainingAtPause = TimeInterval(item.duration); timerStarted = nil; if autoStartTimers && isTimed { startTimer() } } }
        else { completedExercises += 1; if exerciseIndex + 1 < items.count { exerciseIndex += 1; setIndex = 1 } else { finished = true } }
    }
    private func endRest() { mode = .exercise; timerStarted = nil; remainingAtPause = TimeInterval(item?.duration ?? 0); if autoStartTimers && isTimed { startTimer() } }
    private func loadCurrent() { mode = .exercise; timerStarted = nil; remainingAtPause = TimeInterval(item?.duration ?? 0); video.load(exercise?.videoFilename); if autoStartTimers && isTimed { startTimer() } }
    private func skipExercise() { skipped += 1; if exerciseIndex + 1 < items.count { exerciseIndex += 1; setIndex = 1 } else { finished = true } }
    private func goPrevious() { if setIndex > 1 { setIndex -= 1; loadCurrent() } else if exerciseIndex > 0 { exerciseIndex -= 1; setIndex = items[exerciseIndex].sets; loadCurrent() } }
    private func saveSession() { guard !saved else { return }; saved = true; context.insert(WorkoutSession(routineName: routine.name, startedAt: startedAt, endedAt: .now, completedSets: completedSets, completedExercises: completedExercises, skippedExercises: skipped, repetitions: repetitions)); try? context.save() }
    @State private var saved = false
    private func timeString(_ seconds: Int) -> String { String(format: "%02d:%02d", max(0, seconds) / 60, max(0, seconds) % 60) }
}
