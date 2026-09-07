import SwiftUI
import FocusCore

/// Popover for adjusting Pomodoro durations and auto-start behaviour. Changes
/// persist immediately and apply on the next phase.
struct PomodoroSettingsView: View {
    @Environment(TimerController.self) private var timer

    @State private var focusMin: Double = 30
    @State private var shortMin: Double = 10
    @State private var longMin: Double = 20
    @State private var longEvery: Int = 4
    @State private var autoBreaks = true
    @State private var autoFocus = false

    var body: some View {
        Form {
            Stepper("专注 \(Int(focusMin)) 分钟", value: $focusMin, in: 1...90, step: 1)
            Stepper("短休息 \(Int(shortMin)) 分钟", value: $shortMin, in: 1...30, step: 1)
            Stepper("长休息 \(Int(longMin)) 分钟", value: $longMin, in: 5...45, step: 5)
            Stepper("每 \(longEvery) 个番茄长休息", value: $longEvery, in: 2...8)
            Divider()
            Toggle("自动开始休息", isOn: $autoBreaks)
            Toggle("自动开始下一个专注", isOn: $autoFocus)
        }
        .padding()
        .frame(width: 260)
        .onAppear(perform: load)
        .onChange(of: focusMin) { save() }
        .onChange(of: shortMin) { save() }
        .onChange(of: longMin) { save() }
        .onChange(of: longEvery) { save() }
        .onChange(of: autoBreaks) { save() }
        .onChange(of: autoFocus) { save() }
    }

    private func load() {
        let s = timer.settings
        focusMin = s.focusDuration / 60
        shortMin = s.shortBreakDuration / 60
        longMin = s.longBreakDuration / 60
        longEvery = s.longBreakInterval
        autoBreaks = s.autoStartBreaks
        autoFocus = s.autoStartFocus
    }

    private func save() {
        timer.saveSettings(PomodoroSettings(
            focusDuration: focusMin * 60,
            shortBreakDuration: shortMin * 60,
            longBreakDuration: longMin * 60,
            longBreakInterval: longEvery,
            autoStartBreaks: autoBreaks,
            autoStartFocus: autoFocus
        ))
    }
}
