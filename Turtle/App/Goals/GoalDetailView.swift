import SwiftUI
import SwiftData

/// The decision cockpit for a goal:
/// goal → hypothesis → validation project → feedback.
/// Daily execution lives in Today and connects back through project ownership.
struct GoalDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(CloudSyncStore.self) private var cloud
    @Bindable var goal: Goal
    @State private var showNewHypothesis = false
    @State private var hypothesisForEdit: Hypothesis?
    @State private var projectParent: Hypothesis?
    @State private var projectForEdit: ValidationProject?
    @State private var projectForDelete: ValidationProject?
    @State private var projectForUpdate: ValidationProject?

    private var hypotheses: [Hypothesis] {
        (goal.hypotheses ?? []).sorted {
            if $0.isCurrentFocus != $1.isCurrentFocus { return $0.isCurrentFocus }
            return $0.order < $1.order
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                goalCard
                hypothesisSection
            }
            .padding()
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .navigationTitle("目标驾驶舱")
        .toolbar {
            Button {
                showNewHypothesis = true
            } label: {
                Label("关键假设", systemImage: "plus")
            }
        }
        .sheet(isPresented: $showNewHypothesis) {
            HypothesisEditor(goal: goal)
        }
        .sheet(item: $hypothesisForEdit) { hypothesis in
            HypothesisEditor(goal: goal, hypothesis: hypothesis)
        }
        .sheet(item: $projectParent) { hypothesis in
            ValidationProjectEditor(hypothesis: hypothesis)
        }
        .sheet(item: $projectForEdit) { project in
            if let hypothesis = project.hypothesis {
                ValidationProjectEditor(hypothesis: hypothesis, project: project)
            }
        }
        .sheet(item: $projectForUpdate) { project in
            ProjectUpdateEditor(project: project)
        }
        .alert("删除验证项目？", isPresented: deleteProjectAlertBinding) {
            Button("取消", role: .cancel) {
                projectForDelete = nil
            }
            Button("删除项目", role: .destructive) {
                guard let project = projectForDelete else { return }
                cloud.deleteProject(project, context: context)
                projectForDelete = nil
            }
        } message: {
            if let project = projectForDelete {
                Text(deleteProjectMessage(project))
            }
        }
    }

    private var goalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("长期目标", systemImage: "star.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(GoalPalette.color(goal.colorTag))

            TextField("长期目标", text: $goal.title, axis: .vertical)
                .font(.title2.bold())
                .textFieldStyle(.plain)

            TextField("补充指标、目标值和时间范围…", text: $goal.detail, axis: .vertical)
                .font(.callout)
                .textFieldStyle(.plain)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                Label(goal.horizon.label, systemImage: "calendar")
                if let targetDate = goal.targetDate {
                    Text("目标日期 \(targetDate.formatted(date: .abbreviated, time: .omitted))")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            GoalPalette.color(goal.colorTag).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 14)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(GoalPalette.color(goal.colorTag).opacity(0.22))
        }
    }

    private var hypothesisSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("当前关键假设").font(.headline)
                    Text("为什么现在值得这样做？").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showNewHypothesis = true
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .controlSize(.small)
            }

            if hypotheses.isEmpty {
                ContentUnavailableView {
                    Label("还没有关键假设", systemImage: "lightbulb")
                } description: {
                    Text("先写下当前瓶颈，以及一个允许被现实证伪的判断。")
                } actions: {
                    Button("提出第一个假设") { showNewHypothesis = true }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
            } else {
                ForEach(hypotheses) { hypothesis in
                    HypothesisCard(
                        hypothesis: hypothesis,
                        allHypotheses: hypotheses,
                        onEdit: { hypothesisForEdit = hypothesis },
                        onAddProject: { projectParent = hypothesis },
                        onEditProject: { projectForEdit = $0 },
                        onDeleteProject: { projectForDelete = $0 },
                        onRecordUpdate: { projectForUpdate = $0 }
                    )
                }
            }
        }
    }

    private var deleteProjectAlertBinding: Binding<Bool> {
        Binding(
            get: { projectForDelete != nil },
            set: { if !$0 { projectForDelete = nil } }
        )
    }

    private func deleteProjectMessage(_ project: ValidationProject) -> String {
        let taskCount = (project.tasks ?? []).count
        let updateCount = (project.updates ?? []).count
        return "“\(project.title)”及其 \(updateCount) 条项目反馈将被删除；\(taskCount) 个关联任务会保留并移到“待归类”。此操作会同步到云端。"
    }
}

private struct HypothesisCard: View {
    @Bindable var hypothesis: Hypothesis
    let allHypotheses: [Hypothesis]
    let onEdit: () -> Void
    let onAddProject: () -> Void
    let onEditProject: (ValidationProject) -> Void
    let onDeleteProject: (ValidationProject) -> Void
    let onRecordUpdate: (ValidationProject) -> Void

    private var projects: [ValidationProject] {
        (hypothesis.projects ?? []).sorted { $0.order < $1.order }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if hypothesis.isCurrentFocus {
                            Label("当前聚焦", systemImage: "pin.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tint)
                        }
                        statusMenu
                    }
                    Text(hypothesis.title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Menu {
                    Button(action: onEdit) {
                        Label("编辑假设…", systemImage: "square.and.pencil")
                    }
                    Divider()
                    Button {
                        for item in allHypotheses {
                            item.isCurrentFocus = item.id == hypothesis.id
                        }
                    } label: {
                        Label("设为当前聚焦", systemImage: "pin")
                    }
                    Menu("更新判断") {
                        ForEach(HypothesisStatus.allCases, id: \.self) { status in
                            Button {
                                hypothesis.status = status
                            } label: {
                                if hypothesis.status == status {
                                    Label(status.label, systemImage: "checkmark")
                                } else {
                                    Text(status.label)
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            if !hypothesis.bottleneck.isEmpty {
                detailRow("当前瓶颈", hypothesis.bottleneck, icon: "exclamationmark.triangle")
            }
            if !hypothesis.rationale.isEmpty {
                detailRow("选择依据", hypothesis.rationale, icon: "doc.text.magnifyingglass")
            }
            if !hypothesis.successCriteria.isEmpty {
                detailRow("判断标准", hypothesis.successCriteria, icon: "checkmark.seal")
            }

            Divider()

            HStack {
                Text("验证项目").font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    onAddProject()
                } label: {
                    Label("开始验证", systemImage: "plus")
                }
                .controlSize(.small)
            }

            if projects.isEmpty {
                Text("还没有项目。创建一个有明确问题和决策日期的最小验证。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(projects) { project in
                    ValidationProjectCard(
                        project: project,
                        onEdit: { onEditProject(project) },
                        onDelete: { onDeleteProject(project) },
                        onRecordUpdate: { onRecordUpdate(project) }
                    )
                }
            }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .stroke(hypothesis.isCurrentFocus ? Color.accentColor.opacity(0.45) : Color.secondary.opacity(0.18))
        }
    }

    private var statusMenu: some View {
        Menu {
            ForEach(HypothesisStatus.allCases, id: \.self) { status in
                Button {
                    hypothesis.status = status
                } label: {
                    if hypothesis.status == status {
                        Label(status.label, systemImage: "checkmark")
                    } else {
                        Text(status.label)
                    }
                }
            }
        } label: {
            Label(hypothesis.status.label, systemImage: hypothesis.status.symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func detailRow(_ label: String, _ value: String, icon: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .frame(width: 16)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ValidationProjectCard: View {
    @Bindable var project: ValidationProject
    let onEdit: () -> Void
    let onDelete: () -> Void
    let onRecordUpdate: () -> Void
    private var latestUpdate: ProjectUpdate? {
        (project.updates ?? []).max { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.title).font(.subheadline.weight(.semibold))
                    if !project.question.isEmpty {
                        Text(project.question)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                projectStatusMenu
                Menu {
                    Button(action: onEdit) {
                        Label("编辑项目…", systemImage: "square.and.pencil")
                    }
                    Divider()
                    Button(role: .destructive, action: onDelete) {
                        Label("删除项目…", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            HStack(spacing: 10) {
                Label(project.startDate.formatted(date: .numeric, time: .omitted), systemImage: "play")
                if let decisionDate = project.decisionDate {
                    Label("决策 \(decisionDate.formatted(date: .numeric, time: .omitted))", systemImage: "flag")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)

            HStack {
                Text("项目反馈").font(.caption.weight(.semibold))
                Spacer()
                Button("记录反馈", action: onRecordUpdate)
                    .font(.caption)
                    .buttonStyle(.borderless)
            }

            if let latestUpdate {
                VStack(alignment: .leading, spacing: 5) {
                    Text("最新反馈 · \(latestUpdate.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if !latestUpdate.observation.isEmpty {
                        Text("事实：\(latestUpdate.observation)").font(.caption)
                    }
                    if !latestUpdate.conclusion.isEmpty {
                        Text("判断：\(latestUpdate.conclusion)").font(.caption)
                    }
                    if !latestUpdate.nextMove.isEmpty {
                        Text("下一步：\(latestUpdate.nextMove)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.tint)
                    }
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text("还没有反馈。记录事实、判断和下一步，让证据推动项目。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.16), in: RoundedRectangle(cornerRadius: 10))
    }

    private var projectStatusMenu: some View {
        Menu {
            ForEach(ValidationProjectStatus.allCases, id: \.self) { status in
                Button {
                    project.status = status
                } label: {
                    if project.status == status {
                        Label(status.label, systemImage: "checkmark")
                    } else {
                        Text(status.label)
                    }
                }
            }
        } label: {
            Text(project.status.label)
                .font(.caption2)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.quaternary, in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

}

private struct HypothesisEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let goal: Goal
    let hypothesis: Hypothesis?
    @State private var title = ""
    @State private var bottleneck = ""
    @State private var rationale = ""
    @State private var successCriteria = ""

    init(goal: Goal, hypothesis: Hypothesis? = nil) {
        self.goal = goal
        self.hypothesis = hypothesis
        _title = State(initialValue: hypothesis?.title ?? "")
        _bottleneck = State(initialValue: hypothesis?.bottleneck ?? "")
        _rationale = State(initialValue: hypothesis?.rationale ?? "")
        _successCriteria = State(initialValue: hypothesis?.successCriteria ?? "")
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !bottleneck.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        EditorShell(
            title: hypothesis == nil ? "提出关键假设" : "编辑关键假设",
            saveTitle: hypothesis == nil ? "添加" : "保存",
            canSave: canSave,
            onCancel: { dismiss() },
            onSave: save
        ) {
            EditorField("当前瓶颈", hint: "现在阻碍目标的关键问题是什么？", text: $bottleneck)
            EditorField("关键假设", hint: "如果做 X，那么 Y 会改善，因为 Z", text: $title)
            EditorField("选择依据", hint: "为什么现在优先验证它？", text: $rationale)
            EditorField("判断标准", hint: "看到什么结果时，认为它成立或不成立？", text: $successCriteria)
        }
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBottleneck = bottleneck.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRationale = rationale.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSuccessCriteria = successCriteria.trimmingCharacters(in: .whitespacesAndNewlines)

        if let hypothesis {
            hypothesis.title = cleanTitle
            hypothesis.bottleneck = cleanBottleneck
            hypothesis.rationale = cleanRationale
            hypothesis.successCriteria = cleanSuccessCriteria
        } else {
            let hypothesis = Hypothesis(
                title: cleanTitle,
                bottleneck: cleanBottleneck,
                rationale: cleanRationale,
                successCriteria: cleanSuccessCriteria,
                goal: goal,
                order: (goal.hypotheses ?? []).count
            )
            if (goal.hypotheses ?? []).isEmpty { hypothesis.isCurrentFocus = true }
            context.insert(hypothesis)
        }
        dismiss()
    }
}

private struct ValidationProjectEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let hypothesis: Hypothesis
    let project: ValidationProject?
    @State private var title = ""
    @State private var question = ""
    @State private var successCriteria = ""
    @State private var startDate = Date()
    @State private var decisionDate = Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now
    @State private var hasDecisionDate = true

    init(hypothesis: Hypothesis, project: ValidationProject? = nil) {
        self.hypothesis = hypothesis
        self.project = project
        _title = State(initialValue: project?.title ?? "")
        _question = State(initialValue: project?.question ?? "")
        _successCriteria = State(initialValue: project?.successCriteria ?? "")
        _startDate = State(initialValue: project?.startDate ?? .now)
        _decisionDate = State(
            initialValue: project?.decisionDate
                ?? Calendar.current.date(byAdding: .day, value: 7, to: project?.startDate ?? .now)
                ?? .now
        )
        _hasDecisionDate = State(initialValue: project == nil || project?.decisionDate != nil)
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        EditorShell(
            title: project == nil ? "创建验证项目" : "编辑验证项目",
            saveTitle: project == nil ? "开始验证" : "保存",
            canSave: canSave,
            onCancel: { dismiss() },
            onSave: save
        ) {
            EditorField("项目名称", hint: "例如：成都前置预订实验 v1", text: $title)
            EditorField("唯一问题", hint: "这个项目结束时必须回答什么？", text: $question)
            EditorField("验证标准", hint: "哪些指标和阈值决定继续、调整或停止？", text: $successCriteria)
            DatePicker("开始日期", selection: $startDate, displayedComponents: .date)
            Toggle("设置决策日期", isOn: $hasDecisionDate)
            if hasDecisionDate {
                DatePicker("决策日期", selection: $decisionDate, in: startDate..., displayedComponents: .date)
            }
        }
    }

    private func save() {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanQuestion = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSuccessCriteria = successCriteria.trimmingCharacters(in: .whitespacesAndNewlines)

        if let project {
            project.title = cleanTitle
            project.question = cleanQuestion
            project.successCriteria = cleanSuccessCriteria
            project.startDate = startDate
            project.decisionDate = hasDecisionDate ? decisionDate : nil
        } else {
            let project = ValidationProject(
                title: cleanTitle,
                question: cleanQuestion,
                successCriteria: cleanSuccessCriteria,
                startDate: startDate,
                decisionDate: hasDecisionDate ? decisionDate : nil,
                hypothesis: hypothesis,
                order: (hypothesis.projects ?? []).count
            )
            project.status = .running
            hypothesis.status = .testing
            context.insert(project)
        }
        dismiss()
    }
}

private struct ProjectUpdateEditor: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let project: ValidationProject
    @State private var observation = ""
    @State private var conclusion = ""
    @State private var nextMove = ""

    private var canSave: Bool {
        !observation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        EditorShell(
            title: "记录项目反馈",
            saveTitle: "记录并更新下一步",
            canSave: canSave,
            onCancel: { dismiss() },
            onSave: save
        ) {
            Text("先记录事实，再写解释，最后决定下一步。")
                .font(.caption)
                .foregroundStyle(.secondary)
            EditorField("发生了什么", hint: "只写数据和客观事实", text: $observation)
            EditorField("这意味着什么", hint: "它支持还是削弱了当前假设？", text: $conclusion)
            EditorField("下一步改变", hint: "明天继续、调整还是停止什么？", text: $nextMove)
        }
    }

    private func save() {
        let update = ProjectUpdate(
            observation: observation.trimmingCharacters(in: .whitespacesAndNewlines),
            conclusion: conclusion.trimmingCharacters(in: .whitespacesAndNewlines),
            nextMove: nextMove.trimmingCharacters(in: .whitespacesAndNewlines),
            project: project
        )
        context.insert(update)
        dismiss()
    }
}

private struct EditorShell<Content: View>: View {
    let title: String
    let saveTitle: String
    let canSave: Bool
    let onCancel: () -> Void
    let onSave: () -> Void
    let content: Content

    init(
        title: String,
        saveTitle: String,
        canSave: Bool,
        onCancel: @escaping () -> Void,
        onSave: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.saveTitle = saveTitle
        self.canSave = canSave
        self.onCancel = onCancel
        self.onSave = onSave
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Spacer()
            }
            .padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    content
                }
                .padding()
            }
            Divider()
            HStack {
                Button("取消", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(saveTitle, action: onSave)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding()
        }
        .frame(width: 460, height: 520)
    }
}

private struct EditorField: View {
    let label: String
    let hint: String
    @Binding var text: String

    init(_ label: String, hint: String, text: Binding<String>) {
        self.label = label
        self.hint = hint
        _text = text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(hint, text: $text, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
        }
    }
}
