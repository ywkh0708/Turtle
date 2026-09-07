import SwiftUI
import AppKit

/// The dropdown shown when clicking the menu bar item: a compact timer plus
/// quick actions.
struct MenuBarContent: View {
    @Environment(TimerController.self) private var timer
    @Environment(FloatingTimerController.self) private var floating
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(phaseColor).frame(width: 7, height: 7)
                Text(phaseLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(phaseColor)
                Spacer()
                if timer.completedFocusToday > 0 {
                    Text("今日 \(timer.completedFocusToday) 🍅")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(timeString(timer.remaining))
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .monospacedDigit()

            HStack(spacing: 18) {
                Button {
                    if timer.isIdle { timer.start(task: timer.currentTask) } else { timer.toggle() }
                } label: {
                    Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                }
                Button(action: timer.skip) {
                    Image(systemName: "forward.end.fill")
                }
                .disabled(timer.isIdle)
                Button(action: timer.reset) {
                    Image(systemName: "arrow.counterclockwise")
                }
                .disabled(timer.isIdle)
            }
            .buttonStyle(.plain)
            .font(.title3)
            .foregroundStyle(.secondary)

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Button {
                    floating.toggle()
                } label: {
                    Label(floating.isShown ? "隐藏桌面悬浮窗" : "显示桌面悬浮窗", systemImage: "pip")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                } label: {
                    Label("打开主窗口", systemImage: "macwindow")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Button {
                    NSApp.terminate(nil)
                } label: {
                    Label("退出 Turtle", systemImage: "power")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
        }
        .padding()
        .frame(width: 230)
    }

    private var phaseLabel: String {
        switch timer.phase {
        case .focus: return "专注"
        case .shortBreak: return "短休息"
        case .longBreak: return "长休息"
        }
    }

    private var phaseColor: Color {
        timer.phase == .focus ? .accentColor : .green
    }

    private func timeString(_ t: TimeInterval) -> String {
        let total = Int(t.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
