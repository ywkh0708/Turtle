import SwiftUI
import FocusCore

/// The focus timer at the top of the window: phase, big countdown, current task,
/// transport controls, and a settings popover.
struct PomodoroCard: View {
    @Environment(TimerController.self) private var timer
    @State private var showSettings = false
    @State private var showTaskPicker = false
    @State private var showParkSheet = false

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Circle().fill(phaseColor).frame(width: 7, height: 7)
                Text(phaseLabel)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(phaseColor)
                if timer.completedFocusToday > 0 {
                    Text("· 今日 \(timer.completedFocusToday) 🍅")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if timer.awaitingDecision {
                decisionView
            } else {
                Text(timeString(timer.remaining))
                    .font(.system(size: 54, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())

                subtitle

                controls
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(alignment: .topTrailing) {
            Button { showSettings.toggle() } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(12)
            .popover(isPresented: $showSettings, arrowEdge: .top) {
                PomodoroSettingsView()
            }
        }
        .overlay(alignment: .bottom) {
            ProgressView(value: timer.progress)
                .tint(phaseColor)
                .padding(.horizontal, 18)
                .padding(.bottom, 7)
                .opacity(timer.isIdle ? 0 : 1)
        }
    }

    @ViewBuilder private var subtitle: some View {
        if timer.phase == .focus, let task = timer.currentTask {
            Button { showTaskPicker = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "target")
                    Text(task.title).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("点击更换专注任务")
        } else if timer.phase != .focus {
            Text("休息一下 ☕️")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            Button { showTaskPicker = true } label: {
                Label("点这里选一个任务开始", systemImage: "hand.point.up.left")
                    .font(.callout)
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
        }
    }

    private var controls: some View {
        HStack(spacing: 18) {
            Button(action: timer.reset) {
                Image(systemName: "arrow.counterclockwise")
            }
            .disabled(timer.isIdle)

            Button {
                if !timer.isIdle {
                    timer.toggle()
                } else if timer.currentTask != nil {
                    timer.requestStart(task: timer.currentTask)
                } else {
                    showTaskPicker = true
                }
            } label: {
                Image(systemName: timer.isRunning ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 54, height: 54)
                    .background(phaseColor.opacity(0.16), in: Circle())
                    .foregroundStyle(phaseColor)
            }
            .popover(isPresented: $showTaskPicker, arrowEdge: .bottom) {
                FocusTaskPicker(onPick: { showTaskPicker = false })
            }

            Button(action: timer.skip) {
                Image(systemName: "forward.end.fill")
            }
            .disabled(timer.isIdle)

            Button { showParkSheet = true } label: {
                Image(systemName: "tray.and.arrow.down")
            }
            .disabled(timer.currentTask == nil || timer.phase != .focus)
            .help("搁置(记续点)")
            .sheet(isPresented: $showParkSheet) {
                ParkSheet(
                    taskTitle: timer.currentTask?.title ?? "",
                    onPark: { note in timer.park(resumeNote: note); showParkSheet = false },
                    onCancel: { showParkSheet = false }
                )
            }
        }
        .buttonStyle(.plain)
        .font(.title3)
        .foregroundStyle(.secondary)
    }

    private var decisionView: some View {
        VStack(spacing: 12) {
            Text("专注时间到")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
            Text("已多专注 +\(timeString(timer.overtime)) · 仍在计时")
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            HStack(spacing: 14) {
                Button { timer.takeBreak() } label: {
                    Label("休息", systemImage: "cup.and.saucer.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.green)
                Button { timer.keepFocusing() } label: {
                    Label("继续专注", systemImage: "bolt.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 2)
        }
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
