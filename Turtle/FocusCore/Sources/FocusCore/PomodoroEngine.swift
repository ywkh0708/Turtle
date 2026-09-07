import Foundation

/// Pure, deterministic Pomodoro state machine.
///
/// The engine owns no clock: every method that depends on the current time
/// takes `now` as a parameter, which keeps it trivially testable and lets the
/// UI layer decide how to source time (a `Timer`, a `TimelineView`, etc.).
public struct PomodoroEngine: Sendable, Equatable {
    public private(set) var settings: PomodoroSettings
    public private(set) var phase: PomodoroPhase
    public private(set) var runState: TimerRunState
    /// Completed focus sessions since the last long break — drives long-break cadence.
    public private(set) var focusInCycle: Int
    /// Completed focus sessions over the engine's lifetime (e.g. one day).
    public private(set) var completedFocusSessions: Int
    /// Task the current session is attributed to, if any.
    public var taskID: UUID?

    public init(
        settings: PomodoroSettings = .init(),
        phase: PomodoroPhase = .focus,
        taskID: UUID? = nil
    ) {
        self.settings = settings
        self.phase = phase
        self.runState = .idle
        self.focusInCycle = 0
        self.completedFocusSessions = 0
        self.taskID = taskID
    }

    // MARK: Derived

    /// Full duration of the current phase, in seconds.
    public var currentDuration: TimeInterval { settings.duration(for: phase) }

    public var isRunning: Bool {
        if case .running = runState { return true }
        return false
    }

    /// Absolute end date while running, else `nil`.
    public var endsAt: Date? {
        if case .running(let endsAt) = runState { return endsAt }
        return nil
    }

    /// Seconds left in the current phase at `now` (never negative).
    public func remaining(at now: Date) -> TimeInterval {
        switch runState {
        case .idle:
            return currentDuration
        case .running(let endsAt):
            return max(0, endsAt.timeIntervalSince(now))
        case .paused(let remaining):
            return max(0, remaining)
        }
    }

    /// `true` once a running phase has reached its end date.
    public func isElapsed(at now: Date) -> Bool {
        if case .running(let endsAt) = runState {
            return now >= endsAt
        }
        return false
    }

    /// Phase that `advance` would move to if the current phase completed now.
    public func nextPhase() -> PomodoroPhase {
        switch phase {
        case .focus:
            return (focusInCycle + 1) >= settings.longBreakInterval ? .longBreak : .shortBreak
        case .shortBreak, .longBreak:
            return .focus
        }
    }

    // MARK: Controls

    public mutating func start(taskID: UUID? = nil, at now: Date) {
        if let taskID { self.taskID = taskID }
        runState = .running(endsAt: now.addingTimeInterval(currentDuration))
    }

    public mutating func pause(at now: Date) {
        guard case .running(let endsAt) = runState else { return }
        runState = .paused(remaining: max(0, endsAt.timeIntervalSince(now)))
    }

    public mutating func resume(at now: Date) {
        guard case .paused(let remaining) = runState else { return }
        runState = .running(endsAt: now.addingTimeInterval(remaining))
    }

    /// Reset the current phase back to idle at its full duration.
    public mutating func reset() {
        runState = .idle
    }

    /// Replace the configuration. A running timer keeps its current end date;
    /// idle/paused durations reflect the new settings on the next phase.
    public mutating func updateSettings(_ newSettings: PomodoroSettings) {
        settings = newSettings
    }

    /// Move to the next phase. Call when the timer elapses (`countsAsCompleted: true`)
    /// or when the user skips ahead (`countsAsCompleted: false`).
    public mutating func advance(at now: Date, countsAsCompleted: Bool) {
        switch phase {
        case .focus:
            if countsAsCompleted {
                focusInCycle += 1
                completedFocusSessions += 1
            }
            if focusInCycle >= settings.longBreakInterval {
                phase = .longBreak
                focusInCycle = 0
            } else {
                phase = .shortBreak
            }
        case .shortBreak, .longBreak:
            phase = .focus
        }

        let autoStart = phase.isBreak ? settings.autoStartBreaks : settings.autoStartFocus
        runState = autoStart ? .running(endsAt: now.addingTimeInterval(currentDuration)) : .idle
    }
}
