import SwiftUI

/// Always-on-top desktop timer. Fills its (resizable) panel; the countdown
/// scales with the window size.
struct FloatingTimerView: View {
    @Environment(TimerController.self) private var timer
    var onClose: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Circle().fill(phaseColor).frame(width: 6, height: 6)
                Text(phaseLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.tertiary)
            }

            if timer.phase == .focus, let task = timer.currentTask {
                Text(task.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }

            if timer.awaitingDecision {
                scalingTime("时间到 +\(timeString(timer.overtime))")
                HStack(spacing: 10) {
                    Button("休息") { timer.takeBreak() }
                        .buttonStyle(.borderedProminent).tint(.green)
                    Button("继续") { timer.keepFocusing() }
                        .buttonStyle(.bordered)
                }
            } else {
                scalingTime(timeString(timer.remaining))
                HStack(spacing: 22) {
                    Button {
                        if timer.isIdle { timer.start(task: timer.currentTask) } else { timer.toggle() }
                    } label: {
                        Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                    }
                    Button(action: timer.skip) {
                        Image(systemName: "forward.end.fill")
                    }
                    .disabled(timer.isIdle)
                }
                .buttonStyle(.plain)
                .font(.title2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(.white.opacity(0.10))
        )
    }

    /// Big base size that scales down to fit — so the number fills the window.
    @ViewBuilder private func scalingTime(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 160, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
