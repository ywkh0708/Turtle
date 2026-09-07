import SwiftUI
import SwiftData

@main
struct TurtleApp: App {
    let container: ModelContainer
    @State private var timer: TimerController
    @State private var floating: FloatingTimerController
    @State private var cloud = CloudSyncStore()

    init() {
        let container: ModelContainer
        do {
            container = try ModelContainer(
                for: Goal.self, Hypothesis.self, ValidationProject.self, ProjectUpdate.self,
                TaskItem.self, FocusSession.self, DailyReview.self, AppEvent.self, WeekNote.self
            )
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }
        self.container = container

        let timerController = TimerController(context: container.mainContext)
        _timer = State(initialValue: timerController)
        _floating = State(initialValue: FloatingTimerController(timer: timerController))
    }

    var body: some Scene {
        Window("归途 · Turtle", id: "main") {
            RootView()
                .environment(timer)
                .environment(floating)
                .environment(cloud)
        }
        .modelContainer(container)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            if cloud.isLoggedIn {
                MenuBarContent()
                    .environment(timer)
                    .environment(floating)
            } else {
                Text("请先在 Turtle 主窗口登录")
                    .padding()
            }
        } label: {
            MenuBarLabel()
                .environment(timer)
        }
        .menuBarExtraStyle(.window)
    }
}
