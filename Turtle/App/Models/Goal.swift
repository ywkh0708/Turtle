import Foundation
import SwiftData

/// A long-term objective. Tasks ladder up to a goal so the (future) agent can
/// reason about whether daily effort is aligned with what matters.
@Model
final class Goal {
    var id: UUID = UUID()
    var title: String = ""
    var detail: String = ""
    var createdAt: Date = Date()
    var targetDate: Date?
    var statusRaw: String = GoalStatus.active.rawValue
    var colorTag: String = "turtle"
    var horizonRaw: String = GoalHorizon.longTerm.rawValue
    var order: Int = 0

    @Relationship(deleteRule: .nullify, inverse: \TaskItem.goal)
    var tasks: [TaskItem]? = []

    @Relationship(deleteRule: .cascade, inverse: \Hypothesis.goal)
    var hypotheses: [Hypothesis]? = []

    var status: GoalStatus {
        get { GoalStatus(rawValue: statusRaw) ?? .active }
        set { statusRaw = newValue.rawValue }
    }

    var horizon: GoalHorizon {
        get { GoalHorizon(rawValue: horizonRaw) ?? .longTerm }
        set { horizonRaw = newValue.rawValue }
    }

    init(title: String = "", detail: String = "", targetDate: Date? = nil, order: Int = 0) {
        self.id = UUID()
        self.title = title
        self.detail = detail
        self.createdAt = Date()
        self.targetDate = targetDate
        self.order = order
    }
}

enum GoalStatus: String, Codable, CaseIterable {
    case active, archived, done
}

/// Rough time horizon of a goal — an attribute (zoom level), not a separate tier.
enum GoalHorizon: String, Codable, CaseIterable {
    case longTerm, quarter, month

    var label: String {
        switch self {
        case .longTerm: return "长期"
        case .quarter: return "本季"
        case .month: return "本月"
        }
    }
}
