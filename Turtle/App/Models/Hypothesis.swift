import Foundation
import SwiftData

/// A falsifiable business belief that explains why a goal is worth pursuing
/// through a particular line of work.
@Model
final class Hypothesis {
    var id: UUID = UUID()
    var title: String = ""
    /// The current constraint or business problem that makes this belief a priority.
    var bottleneck: String = ""
    /// Evidence or reasoning for testing this belief now.
    var rationale: String = ""
    /// The observable threshold that would support or weaken the belief.
    var successCriteria: String = ""
    var statusRaw: String = HypothesisStatus.pending.rawValue
    var isCurrentFocus: Bool = false
    var order: Int = 0
    var createdAt: Date = Date()

    var goal: Goal?

    @Relationship(deleteRule: .cascade, inverse: \ValidationProject.hypothesis)
    var projects: [ValidationProject]? = []

    var status: HypothesisStatus {
        get { HypothesisStatus(rawValue: statusRaw) ?? .pending }
        set { statusRaw = newValue.rawValue }
    }

    init(
        title: String = "",
        bottleneck: String = "",
        rationale: String = "",
        successCriteria: String = "",
        goal: Goal? = nil,
        order: Int = 0
    ) {
        self.id = UUID()
        self.title = title
        self.bottleneck = bottleneck
        self.rationale = rationale
        self.successCriteria = successCriteria
        self.goal = goal
        self.order = order
        self.createdAt = Date()
    }
}

enum HypothesisStatus: String, Codable, CaseIterable {
    case pending
    case testing
    case supported
    case partiallySupported
    case insufficientEvidence
    case rejected

    var label: String {
        switch self {
        case .pending: return "待验证"
        case .testing: return "验证中"
        case .supported: return "成立"
        case .partiallySupported: return "部分成立"
        case .insufficientEvidence: return "证据不足"
        case .rejected: return "不成立"
        }
    }

    var symbol: String {
        switch self {
        case .pending: return "circle.dashed"
        case .testing: return "waveform.path.ecg"
        case .supported: return "checkmark.seal.fill"
        case .partiallySupported: return "circle.lefthalf.filled"
        case .insufficientEvidence: return "questionmark.circle"
        case .rejected: return "xmark.seal"
        }
    }
}
