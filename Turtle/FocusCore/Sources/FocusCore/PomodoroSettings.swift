import Foundation

/// User-configurable durations and behaviour for the Pomodoro cycle.
///
/// Durations are stored in seconds so they map cleanly onto `Date` math.
public struct PomodoroSettings: Sendable, Equatable, Codable {
    public var focusDuration: TimeInterval
    public var shortBreakDuration: TimeInterval
    public var longBreakDuration: TimeInterval
    /// A long break replaces a short break after every `longBreakInterval` completed focus sessions.
    public var longBreakInterval: Int
    public var autoStartBreaks: Bool
    public var autoStartFocus: Bool

    public init(
        focusDuration: TimeInterval = 30 * 60,
        shortBreakDuration: TimeInterval = 10 * 60,
        longBreakDuration: TimeInterval = 20 * 60,
        longBreakInterval: Int = 4,
        autoStartBreaks: Bool = true,
        autoStartFocus: Bool = false
    ) {
        self.focusDuration = focusDuration
        self.shortBreakDuration = shortBreakDuration
        self.longBreakDuration = longBreakDuration
        self.longBreakInterval = max(1, longBreakInterval)
        self.autoStartBreaks = autoStartBreaks
        self.autoStartFocus = autoStartFocus
    }

    /// Full duration of the given phase, in seconds.
    public func duration(for phase: PomodoroPhase) -> TimeInterval {
        switch phase {
        case .focus: return focusDuration
        case .shortBreak: return shortBreakDuration
        case .longBreak: return longBreakDuration
        }
    }
}
