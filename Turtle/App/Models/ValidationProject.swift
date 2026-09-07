import Foundation
import SwiftData

/// A bounded experiment whose purpose is to produce evidence for a hypothesis,
/// rather than merely to ship a feature.
@Model
final class ValidationProject {
    var id: UUID = UUID()
    var title: String = ""
    /// The single question this project must answer.
    var question: String = ""
    var successCriteria: String = ""
    var statusRaw: String = ValidationProjectStatus.preparing.rawValue
    var startDate: Date = Date()
    var decisionDate: Date?
    var order: Int = 0
    var createdAt: Date = Date()

    var hypothesis: Hypothesis?

    @Relationship(deleteRule: .nullify, inverse: \TaskItem.project)
    var tasks: [TaskItem]? = []

    @Relationship(deleteRule: .cascade, inverse: \ProjectUpdate.project)
    var updates: [ProjectUpdate]? = []

    var status: ValidationProjectStatus {
        get { ValidationProjectStatus(rawValue: statusRaw) ?? .preparing }
        set { statusRaw = newValue.rawValue }
    }

    /// Preserve execution records when removing an experiment. Without this,
    /// the compatibility goal cache would leave behind a misleading goal-only
    /// task even though project ownership is authoritative.
    func detachTasksForDeletion() {
        for task in tasks ?? [] {
            task.project = nil
            task.goal = nil
        }
    }

    init(
        title: String = "",
        question: String = "",
        successCriteria: String = "",
        startDate: Date = Date(),
        decisionDate: Date? = nil,
        hypothesis: Hypothesis? = nil,
        order: Int = 0
    ) {
        self.id = UUID()
        self.title = title
        self.question = question
        self.successCriteria = successCriteria
        self.startDate = startDate
        self.decisionDate = decisionDate
        self.hypothesis = hypothesis
        self.order = order
        self.createdAt = Date()
    }
}

enum ValidationProjectStatus: String, Codable, CaseIterable {
    case preparing
    case running
    case paused
    case completed
    case stopped

    var label: String {
        switch self {
        case .preparing: return "准备中"
        case .running: return "运行中"
        case .paused: return "已暂停"
        case .completed: return "已结束"
        case .stopped: return "已中止"
        }
    }
}

/// A timestamped fact → interpretation → next-move record. It closes the
/// feedback loop without becoming another navigation level.
@Model
final class ProjectUpdate {
    var id: UUID = UUID()
    var observation: String = ""
    var conclusion: String = ""
    var nextMove: String = ""
    var createdAt: Date = Date()

    var project: ValidationProject?

    init(
        observation: String = "",
        conclusion: String = "",
        nextMove: String = "",
        project: ValidationProject? = nil,
        createdAt: Date = Date()
    ) {
        self.id = UUID()
        self.observation = observation
        self.conclusion = conclusion
        self.nextMove = nextMove
        self.project = project
        self.createdAt = createdAt
    }
}
