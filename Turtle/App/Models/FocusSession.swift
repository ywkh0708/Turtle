import Foundation
import SwiftData

/// One stretch of focused (or break) time. Free timing and Pomodoro both record
/// here — the raw time signal for daily review and the future agent.
@Model
final class FocusSession {
    var id: UUID = UUID()
    var startedAt: Date = Date()
    var endedAt: Date?
    var plannedEndsAt: Date = Date()
    var kindRaw: String = SessionKind.focus.rawValue
    /// Reached its planned end naturally (vs. aborted early).
    var wasCompleted: Bool = false
    var sourceRaw: String = SessionSource.pomodoro.rawValue

    var task: TaskItem?

    var kind: SessionKind {
        get { SessionKind(rawValue: kindRaw) ?? .focus }
        set { kindRaw = newValue.rawValue }
    }

    var source: SessionSource {
        get { SessionSource(rawValue: sourceRaw) ?? .pomodoro }
        set { sourceRaw = newValue.rawValue }
    }

    /// Elapsed seconds; 0 while still running (endedAt == nil).
    var actualDuration: TimeInterval {
        guard let endedAt else { return 0 }
        return endedAt.timeIntervalSince(startedAt)
    }

    /// Multi-day records are stale timer artifacts (usually a timer left paused
    /// across sleep/relaunch), not credible focused work.
    var isValidForStatistics: Bool {
        guard endedAt != nil else { return false }
        return actualDuration >= 0 && actualDuration <= 12 * 60 * 60
    }

    init(
        task: TaskItem?,
        kind: SessionKind,
        source: SessionSource,
        startedAt: Date,
        plannedEndsAt: Date
    ) {
        self.id = UUID()
        self.task = task
        self.kindRaw = kind.rawValue
        self.sourceRaw = source.rawValue
        self.startedAt = startedAt
        self.plannedEndsAt = plannedEndsAt
    }
}

enum SessionKind: String, Codable, CaseIterable {
    case focus, shortBreak, longBreak
}

enum SessionSource: String, Codable, CaseIterable {
    case pomodoro, freeTimer
}
