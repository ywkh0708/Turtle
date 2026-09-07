import Foundation
import SwiftData

/// A day's reflection. Metrics (time per task, pomodoros, completion rate) are
/// derived live from `FocusSession`s, so only the freeform/qualitative parts and
/// optional self-ratings are stored here.
@Model
final class DailyReview {
    var id: UUID = UUID()
    /// Start of the day this review covers.
    var date: Date = Date()
    var reflection: String = ""
    /// Optional 1...5 self-rating; 0 = unset.
    var energy: Int = 0
    var mood: Int = 0
    var createdAt: Date = Date()

    init(date: Date, reflection: String = "") {
        self.id = UUID()
        self.date = date
        self.reflection = reflection
        self.createdAt = Date()
    }
}
