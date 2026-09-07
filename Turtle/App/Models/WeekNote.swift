import Foundation
import SwiftData

/// One week's bridge between long-term goals and daily execution: a focus
/// intention, a reflection, and which goals are pinned as this week's focus.
/// Weekly metrics are derived live from sessions/tasks, not stored here.
@Model
final class WeekNote {
    var id: UUID = UUID()
    /// Start of the week this note covers.
    var weekStart: Date = Date()
    var intention: String = ""
    var reflection: String = ""
    /// Goals pinned as this week's focus.
    var focusGoalIDs: [UUID] = []
    var createdAt: Date = Date()

    init(weekStart: Date) {
        self.id = UUID()
        self.weekStart = weekStart
        self.createdAt = Date()
    }
}
