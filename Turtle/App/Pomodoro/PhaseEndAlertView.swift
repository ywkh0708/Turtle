import SwiftUI

/// Content of the centered, always-on-top desktop alert shown when a focus
/// countdown ends. Overtime keeps ticking until the user chooses.
struct PhaseEndAlertView: View {
    @Environment(TimerController.self) private var timer

    var body: some View {
        VStack(spacing: 14) {
            Text("🍅 专注时间到")
                .font(.title2.bold())

            Text(timer.currentTask?.title ?? "本次专注")
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text("已多专注 +\(timeString(timer.overtime)) · 仍在计时")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            HStack(spacing: 12) {
                Button { timer.takeBreak() } label: {
                    Label("休息", systemImage: "cup.and.saucer.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.green).controlSize(.large)

                Button { timer.keepFocusing() } label: {
                    Label("继续专注", systemImage: "bolt.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered).controlSize(.large)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.12)))
    }

    private func timeString(_ t: TimeInterval) -> String {
        let total = Int(t.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
