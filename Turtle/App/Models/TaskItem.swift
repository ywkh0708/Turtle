import Foundation
import SwiftData

/// A to-do. Supports one level of subtasks, belongs to an optional validation
/// project, and accumulates `FocusSession`s.
@Model
final class TaskItem {
    var id: UUID = UUID()
    var title: String = ""
    var note: String = ""
    var isDone: Bool = false
    var completedAt: Date?
    /// Soft-dropped: kept for signal, hidden from the active buckets.
    var isAbandoned: Bool = false
    var abandonedAt: Date?
    /// Set aside for a higher priority — a "cache" that's still waiting. Kept
    /// visible but low-priority; not abandoned, not overdue-guilt.
    var isParked: Bool = false
    var parkedAt: Date?
    /// Breakpoint — where to resume from when picking this back up.
    var resumeNote: String = ""
    /// The day this task is planned for (start of day). Optional = unscheduled / backlog.
    var plannedDate: Date?
    var order: Int = 0
    var priorityRaw: Int = TaskPriority.normal.rawValue
    var estimatedPomodoros: Int = 0
    /// User-facing effort estimate in minutes (pomodoro count is derived from it).
    var estimatedMinutes: Int = 0
    /// Definition of done — the concrete output that marks this task complete.
    var deliverable: String = ""
    var timeSlotRaw: String = TimeSlot.anytime.rawValue
    var createdAt: Date = Date()

    // One level of subtasks.
    var parent: TaskItem?
    @Relationship(deleteRule: .cascade, inverse: \TaskItem.parent)
    var subtasks: [TaskItem]? = []

    // Derived compatibility cache: project → hypothesis → goal. This remains
    // persisted for old clients and existing review aggregation, but is never
    // selected independently in the task UI.
    var goal: Goal?

    // Authoritative business parent. Nil means the task is waiting to be sorted.
    var project: ValidationProject?

    // Nullify (not cascade): deleting a task keeps its focus history for the
    // future agent — the sessions just lose their task link.
    @Relationship(deleteRule: .nullify, inverse: \FocusSession.task)
    var sessions: [FocusSession]? = []

    var priority: TaskPriority {
        get { TaskPriority(rawValue: priorityRaw) ?? .normal }
        set { priorityRaw = newValue.rawValue }
    }

    var timeSlot: TimeSlot {
        get { TimeSlot(rawValue: timeSlotRaw) ?? .anytime }
        set { timeSlotRaw = newValue.rawValue }
    }

    /// Total focused seconds attributed to this task (completed focus sessions only).
    var focusedSeconds: TimeInterval {
        (sessions ?? [])
            .filter { $0.kind == .focus && $0.isValidForStatistics }
            .reduce(0) { $0 + $1.actualDuration }
    }

    /// Completed focus pomodoros attributed to this task.
    var completedPomodoros: Int {
        (sessions ?? []).filter { $0.kind == .focus && $0.wasCompleted && $0.isValidForStatistics }.count
    }

    var hasSubtasks: Bool { !(subtasks ?? []).isEmpty }

    /// Estimate rolled up from subtasks when it has any, else its own (leaf).
    var effectiveEstimatedMinutes: Int {
        let subs = subtasks ?? []
        return subs.isEmpty ? estimatedMinutes : subs.reduce(0) { $0 + $1.effectiveEstimatedMinutes }
    }

    /// Actual focused minutes rolled up: own sessions + subtasks'.
    var effectiveFocusedMinutes: Int {
        Int(focusedSeconds / 60) + (subtasks ?? []).reduce(0) { $0 + $1.effectiveFocusedMinutes }
    }

    /// Actual focused minutes on this task — the "actual" for estimate calibration.
    var focusedMinutes: Int { Int(focusedSeconds / 60) }

    init(title: String = "", plannedDate: Date? = nil, parent: TaskItem? = nil, order: Int = 0) {
        self.id = UUID()
        self.title = title
        self.plannedDate = plannedDate
        self.parent = parent
        self.order = order
        self.createdAt = Date()
    }
}

enum TaskPriority: Int, Codable, CaseIterable {
    case low = 0
    case normal = 1
    case high = 2

    var label: String {
        switch self {
        case .low: return "低"
        case .normal: return "中"
        case .high: return "高"
        }
    }
}

/// Coarse-grained time-of-day slot for planning the shape of a day.
enum TimeSlot: String, Codable, CaseIterable {
    case anytime, morning, afternoon, evening

    var label: String {
        switch self {
        case .anytime: return "不限"
        case .morning: return "上午"
        case .afternoon: return "下午"
        case .evening: return "晚上"
        }
    }

    var emoji: String {
        switch self {
        case .anytime: return ""
        case .morning: return "🌅"
        case .afternoon: return "☀️"
        case .evening: return "🌙"
        }
    }

    var sortOrder: Int {
        switch self {
        case .morning: return 0
        case .afternoon: return 1
        case .evening: return 2
        case .anytime: return 3
        }
    }
}
