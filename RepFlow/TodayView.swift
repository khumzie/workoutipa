import SwiftUI
import SwiftData

struct TodayView: View {
    @Query(sort: \Routine.createdAt) private var routines: [Routine]
    private var today: Int { Calendar.current.component(.weekday, from: .now) }
    private var todays: [Routine] { routines.filter { $0.weekday == today } }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    PageTitle(eyebrow: Date.now.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()), title: "Ready when you are.")
                    if todays.isEmpty {
                        ContentCard { Label("A clear day", systemImage: "sparkles").font(.title3.bold()); Text("No workout is scheduled today. Build your week in Schedule.").foregroundStyle(.secondary); NavigationLink("Open schedule", destination: ScheduleView()).buttonStyle(.borderedProminent).tint(RepFlowStyle.accent).foregroundStyle(.black) }
                    } else { ForEach(todays) { RoutineCard(routine: $0) } }
                    ContentCard {
                        HStack { Image(systemName: "bolt.heart.fill").foregroundStyle(RepFlowStyle.accent); Text("Your week, at a glance").font(.headline) }
                        Text("\(routines.filter { !$0.isRestDay }.count) workouts planned · all your data stays on this device").font(.subheadline).foregroundStyle(.secondary)
                    }
                }.padding(20)
            }.background(Color.black).toolbar(.hidden, for: .navigationBar)
        }
    }
}
