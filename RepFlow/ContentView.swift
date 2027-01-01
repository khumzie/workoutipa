import SwiftUI
import SwiftData

struct ContentView: View {
    @State private var selected = 0
    var body: some View {
        TabView(selection: $selected) {
            TodayView().tabItem { Label("Today", systemImage: "sun.max.fill") }.tag(0)
            ScheduleView().tabItem { Label("Schedule", systemImage: "calendar") }.tag(1)
            ExerciseLibraryView().tabItem { Label("Exercises", systemImage: "dumbbell.fill") }.tag(2)
            HistoryView().tabItem { Label("History", systemImage: "chart.bar.fill") }.tag(3)
            ProgressTrackingView().tabItem { Label("Progress", systemImage: "chart.xyaxis.line") }.tag(4)
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }.tag(5)
        }.tint(.mint)
    }
}

enum RepFlowStyle {
    static let accent = Color(red: 0.35, green: 0.94, blue: 0.72)
    static let panel = Color.white.opacity(0.065)
}

struct PageTitle: View {
    let eyebrow: String
    let title: String
    var body: some View { VStack(alignment: .leading, spacing: 7) { Text(eyebrow.uppercased()).font(.caption.weight(.bold)).tracking(2).foregroundStyle(RepFlowStyle.accent); Text(title).font(.largeTitle.bold()) }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8) }
}

struct ContentCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment: .leading, spacing: 14) { content }.padding(18).frame(maxWidth: .infinity, alignment: .leading).background(RepFlowStyle.panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous)) }
}
