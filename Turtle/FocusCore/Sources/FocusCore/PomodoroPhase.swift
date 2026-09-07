import Foundation

/// One stage of the Pomodoro cycle.
public enum PomodoroPhase: String, Sendable, Codable, CaseIterable {
    case focus
    case shortBreak
    case longBreak

    /// `true` for either break phase.
    public var isBreak: Bool { self != .focus }
}
