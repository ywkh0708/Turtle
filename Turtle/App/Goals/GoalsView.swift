import SwiftUI
import SwiftData

/// Manage long-term goals. Tasks ladder up to these so the review can show how
/// much of the day's focus actually served what matters.
struct GoalsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Goal.order)]) private var goals: [Goal]
    @State private var newTitle = ""
    @State private var newColor = "turtle"

    private var active: [Goal] { goals.filter { $0.status == .active } }
    private var inactive: [Goal] { goals.filter { $0.status != .active } }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text("🎯 长期目标").font(.title2.bold())
                    Spacer()
                }
                .padding()

                List {
                    Section {
                        if active.isEmpty {
                            Text("还没有长期目标。先立一个——之后把关键假设、验证项目和今日行动串起来。")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(active) { GoalRow(goal: $0) }
                        addRow
                    } header: {
                        Text("进行中")
                    }

                    if !inactive.isEmpty {
                        Section {
                            ForEach(inactive) { GoalRow(goal: $0) }
                        } header: {
                            Text("已完成 / 归档")
                        }
                    }
                }
                .listStyle(.inset)
            }
            .navigationTitle("")
        }
        .frame(minWidth: 460, minHeight: 640)
    }

    private var addRow: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(GoalPalette.names, id: \.self) { name in
                    Button { newColor = name } label: {
                        Label(name, systemImage: newColor == name ? "checkmark" : "circle.fill")
                    }
                }
            } label: {
                Circle().fill(GoalPalette.color(newColor)).frame(width: 12, height: 12)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            TextField("新建长期目标…", text: $newTitle)
                .textFieldStyle(.plain)
                .onSubmit(addGoal)
        }
    }

    private func addGoal() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let goal = Goal(title: title, order: goals.count)
        goal.colorTag = newColor
        context.insert(goal)
        newTitle = ""
    }
}

private struct GoalRow: View {
    @Environment(\.modelContext) private var context
    @Environment(CloudSyncStore.self) private var cloud
    @Bindable var goal: Goal

    private var linkedTasks: [TaskItem] { goal.tasks ?? [] }
    private var doneCount: Int { linkedTasks.filter(\.isDone).count }
    private var totalFocus: TimeInterval { linkedTasks.reduce(0) { $0 + $1.focusedSeconds } }

    var body: some View {
        NavigationLink {
            GoalDetailView(goal: goal)
        } label: {
            HStack(spacing: 10) {
                Circle().fill(GoalPalette.color(goal.colorTag)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(goal.title)
                            .strikethrough(goal.status == .done)
                            .foregroundStyle(goal.status == .active ? .primary : .secondary)
                        Text(goal.horizon.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                    let activeHypotheses = (goal.hypotheses ?? []).filter {
                        $0.status == .pending || $0.status == .testing
                    }
                    if !activeHypotheses.isEmpty {
                        Text("\(activeHypotheses.count) 个关键假设 · \((goal.hypotheses ?? []).flatMap { $0.projects ?? [] }.filter { $0.status == .running }.count) 个验证项目")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !linkedTasks.isEmpty {
                        Text("\(doneCount)/\(linkedTasks.count) 任务 · 累计 \(focusString(totalFocus))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("进入目标，提出第一个关键假设")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
        .contextMenu {
            Menu {
                ForEach(GoalHorizon.allCases, id: \.self) { h in
                    Button { goal.horizon = h } label: {
                        if goal.horizon == h { Label(h.label, systemImage: "checkmark") } else { Text(h.label) }
                    }
                }
            } label: { Label("周期", systemImage: "calendar") }
            Divider()
            if goal.status == .active {
                Button { goal.statusRaw = GoalStatus.done.rawValue } label: { Label("标记完成", systemImage: "checkmark.seal") }
                Button { goal.statusRaw = GoalStatus.archived.rawValue } label: { Label("归档", systemImage: "archivebox") }
            } else {
                Button { goal.statusRaw = GoalStatus.active.rawValue } label: { Label("恢复为进行中", systemImage: "arrow.uturn.backward") }
            }
            Divider()
            Button(role: .destructive) { cloud.deleteGoal(goal, context: context) } label: { Label("删除", systemImage: "trash") }
        }
    }

    private func focusString(_ s: TimeInterval) -> String {
        let m = Int(s) / 60
        return m >= 60 ? "\(m / 60)h\(m % 60)m" : "\(m)m"
    }
}
