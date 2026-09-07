import SwiftUI

/// What shows in the system menu bar: the turtle when idle, otherwise a live
/// countdown prefixed with the phase emoji.
struct MenuBarLabel: View {
    @Environment(TimerController.self) private var timer

    var body: some View {
        if timer.isIdle {
            Image("TurtleMenuBar")
                .renderingMode(.template)
                .accessibilityLabel("Turtle")
        } else {
            Text("\(timer.phase == .focus ? "🍅" : "☕️") \(timeString(timer.remaining))")
        }
    }

    private func timeString(_ t: TimeInterval) -> String {
        let total = Int(t.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
