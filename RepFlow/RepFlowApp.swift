import SwiftUI
import SwiftData

@main
struct RepFlowApp: App {
    var body: some Scene {
        WindowGroup { ContentView().preferredColorScheme(.dark) }
            .modelContainer(for: [Routine.self, Exercise.self, RoutineExercise.self, WorkoutSession.self, ProgressProfile.self, DailyProgressEntry.self])
    }
}
