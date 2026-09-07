import Foundation
import SwiftData

/// Append-only activity log. Never hard-deleted — this is the signal the future
/// agent mines to learn priorities, patterns, and hidden value.
@Model
final class AppEvent {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var typeRaw: String = AppEventType.other.rawValue
    /// Freeform context (e.g. a title or small JSON blob).
    var payload: String = ""
    var taskID: UUID?
    var goalID: UUID?

    var type: AppEventType {
        get { AppEventType(rawValue: typeRaw) ?? .other }
        set { typeRaw = newValue.rawValue }
    }

    init(type: AppEventType, payload: String = "", taskID: UUID? = nil, goalID: UUID? = nil) {
        self.id = UUID()
        self.timestamp = Date()
        self.typeRaw = type.rawValue
        self.payload = payload
        self.taskID = taskID
        self.goalID = goalID
    }
}

enum AppEventType: String, Codable, CaseIterable {
    case taskCreated, taskCompleted, taskReopened, taskRescheduled, taskAbandoned, taskParked, taskResumed, priorityChanged, goalLinked
    case sessionStarted, sessionCompleted, sessionAborted
    case other
}
