import XCTest
import SwiftData
@testable import Turtle

@MainActor
final class OperatingLoopModelTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(
            for: Goal.self, Hypothesis.self, ValidationProject.self, ProjectUpdate.self,
            TaskItem.self, FocusSession.self, DailyReview.self, AppEvent.self, WeekNote.self,
            configurations: configuration
        )
    }

    func testOperatingLoopRelationshipsRoundTrip() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let goal = Goal(title: "三个月月均经营净利润达到 20 万")
        let hypothesis = Hypothesis(
            title: "如果做成都前置预订，就能增加正利润订单",
            bottleneck: "高峰期有效供给不足",
            goal: goal
        )
        let project = ValidationProject(
            title: "成都前置预订实验 v1",
            question: "能否把库存不确定需求转化为可履约订单？",
            hypothesis: hypothesis
        )
        let task = TaskItem(title: "确认 5 家商家档期", plannedDate: .now)
        task.project = project
        task.goal = goal
        let update = ProjectUpdate(
            observation: "12 个有效需求，7 个可承接",
            conclusion: "承接环节是当前瓶颈",
            nextMove: "补充 3 家热门车型商家",
            project: project
        )

        context.insert(goal)
        context.insert(hypothesis)
        context.insert(project)
        context.insert(task)
        context.insert(update)
        try context.save()

        let savedTask = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertEqual(savedTask.project?.title, project.title)
        XCTAssertEqual(savedTask.project?.hypothesis?.goal?.id, goal.id)
        XCTAssertEqual(savedTask.goal?.id, goal.id)
        XCTAssertEqual(project.updates?.first?.nextMove, update.nextMove)
    }

    func testLegacyGoalOnlyTaskRemainsValid() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let goal = Goal(title: "长期目标")
        let legacyTask = TaskItem(title: "旧任务")
        legacyTask.goal = goal
        context.insert(goal)
        context.insert(legacyTask)
        try context.save()

        let savedTask = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertEqual(savedTask.goal?.id, goal.id)
        XCTAssertNil(savedTask.project)
    }

    func testDeletingProjectKeepsTaskAndRemovesFeedback() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let goal = Goal(title: "长期目标")
        let hypothesis = Hypothesis(title: "关键假设", bottleneck: "瓶颈", goal: goal)
        let project = ValidationProject(title: "验证项目", question: "问题", hypothesis: hypothesis)
        let task = TaskItem(title: "今日行动")
        task.project = project
        task.goal = goal
        let update = ProjectUpdate(observation: "事实", project: project)
        context.insert(goal)
        context.insert(hypothesis)
        context.insert(project)
        context.insert(task)
        context.insert(update)
        try context.save()

        project.detachTasksForDeletion()
        context.delete(project)
        try context.save()

        let savedTask = try XCTUnwrap(context.fetch(FetchDescriptor<TaskItem>()).first)
        XCTAssertNil(savedTask.project)
        XCTAssertNil(savedTask.goal)
        XCTAssertTrue(try context.fetch(FetchDescriptor<ProjectUpdate>()).isEmpty)
    }

    func testUnassignedTaskPayloadExplicitlyClearsBothLinks() throws {
        let task = TaskItem(title: "待归类任务")

        let data = try JSONEncoder().encode(TaskPayload(task))
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )

        XCTAssertTrue(object.keys.contains("project_id"))
        XCTAssertTrue(object["project_id"] is NSNull)
        XCTAssertTrue(object.keys.contains("goal_id"))
        XCTAssertTrue(object["goal_id"] is NSNull)
    }
}
