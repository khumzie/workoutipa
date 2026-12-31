import SwiftUI
import SwiftData

struct ScheduleView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Routine.createdAt) private var routines: [Routine]
    @State private var showingNew = false
    @State private var showingImport = false
    @State private var selectedDay = Calendar.current.component(.weekday, from: .now)
    private let days = [(1,"Sun"),(2,"Mon"),(3,"Tue"),(4,"Wed"),(5,"Thu"),(6,"Fri"),(7,"Sat")]
    private var selectedRoutines: [Routine] { routines.filter { $0.weekday == selectedDay } }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    PageTitle(eyebrow: "Your training plan", title: "Schedule")
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 9) { ForEach(0..<days.count, id: \.self) { index in
                        let day = days[index]
                        Button { selectedDay = day.0 } label: { VStack(spacing: 7) { Text(day.1).font(.caption.bold()); Text(Calendar.current.component(.day, from: dayDate(day.0)).description).font(.headline) }.frame(width: 54, height: 72).background(selectedDay == day.0 ? RepFlowStyle.accent : RepFlowStyle.panel, in: RoundedRectangle(cornerRadius: 16)).foregroundStyle(selectedDay == day.0 ? .black : .white) }
                    } } }
                    HStack { Text(days.first(where: { $0.0 == selectedDay })?.1 ?? "Day").font(.title2.bold()); Spacer(); Text("\(selectedRoutines.count) planned").font(.caption).foregroundStyle(.secondary) }
                    if selectedRoutines.isEmpty { ContentCard { Label("Nothing planned", systemImage: "calendar.badge.plus").font(.headline); Text("Add a workout or mark this as a rest day.").foregroundStyle(.secondary) } }
                    ForEach(selectedRoutines) { RoutineCard(routine: $0) }
                    Button { newRestDay() } label: { Label("Add rest day", systemImage: "bed.double") }.buttonStyle(.bordered).tint(.white.opacity(0.7))
                }.padding(20)
            }.background(Color.black).toolbar {
                ToolbarItem(placement: .topBarTrailing) { Menu {
                    Button("Create workout", systemImage: "plus") { showingNew = true }
                    Button("Import routine", systemImage: "square.and.arrow.down") { showingImport = true }
                } label: { Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(RepFlowStyle.accent) } }
            }.sheet(isPresented: $showingNew) { RoutineEditorView(weekday: selectedDay) }
                .sheet(isPresented: $showingImport) { RoutineImportView(defaultWeekday: selectedDay) }
        }
    }
    private func dayDate(_ weekday: Int) -> Date {
        var calendar = Calendar.current; calendar.firstWeekday = 1
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: .now)
        let start = calendar.date(from: components) ?? .now
        return calendar.date(byAdding: .day, value: weekday - 1, to: start) ?? .now
    }
    private func newRestDay() { if !selectedRoutines.contains(where: \.isRestDay) { context.insert(Routine(name: "Rest Day", weekday: selectedDay, isRestDay: true)) } }
}
