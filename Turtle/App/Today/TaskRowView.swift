import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// A single task (or subtask) row: time-slot + title (tap to edit), an optional
/// deliverable subtitle, a cross-day progress bar (focused vs estimate), a goal
/// project chip, ▶️ focus, an overdue "→今天" shortcut, inline subtasks, plus
/// edit / reschedule / link-project / abandon / delete.
struct TaskRowView: View {
    @Environment(\.modelContext) private var context
    @Environment(TimerController.self) private var timer
    @Environment(CloudSyncStore.self) private var cloud
    @Bindable var task: TaskItem
    @Query(sort: [SortDescriptor(\ValidationProject.order)]) private var projects: [ValidationProject]
    /// Shared across sibling rows so a drop target knows which subtask is in flight.
    @Binding var dragging: UUID?
    var onEdit: () -> Void = {}
    @State private var addingSub = false
    @State private var subTitle = ""

    private var isSubtask: Bool { task.parent != nil }
    private var isCurrentFocus: Bool { timer.currentTask?.id == task.id && !timer.isIdle }
    private var activeProjects: [ValidationProject] {
        projects.filter {
            ($0.status == .preparing || $0.status == .running)
                && $0.hypothesis?.goal?.status == .active
        }
    }
    private var selectableProjects: [ValidationProject] {
        guard let current = task.project, !activeProjects.contains(where: { $0.id == current.id }) else {
            return activeProjects
        }
        return [current] + activeProjects
    }

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today }
    private var isOverdue: Bool {
        guard !isSubtask, !task.isDone else { return false }
        return Calendar.current.startOfDay(for: task.plannedDate ?? task.createdAt) < today
    }
    private var progressFraction: Double {
        let est = task.effectiveEstimatedMinutes
        guard est > 0 else { return 0 }
        return min(1, Double(task.effectiveFocusedMinutes) / Double(est))
    }

    @ViewBuilder var body: some View {
        if isSubtask {
            rowContent
                .opacity(dragging == task.id ? 0.35 : 1)
                .onDrag {
                    dragging = task.id
                    return NSItemProvider(object: task.id.uuidString as NSString)
                } preview: {
                    Text(task.title)
                        .font(.callout)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                }
                .onDrop(
                    of: [.text],
                    delegate: SubtaskDropDelegate(
                        target: task,
                        dragging: $dragging,
                        orderedSiblings: { siblings }
                    )
                )
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Button(action: toggle) {
                    Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(task.isDone ? Color.accentColor : Color.secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        if !task.timeSlot.emoji.isEmpty {
                            Text(task.timeSlot.emoji).font(.caption)
                        }
                        Text(task.title)
                            .strikethrough(task.isDone)
                            .foregroundStyle(task.isDone ? .secondary : .primary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { onEdit() }

                    if !task.deliverable.isEmpty {
                        Label(task.deliverable, systemImage: "flag.checkered")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if task.effectiveEstimatedMinutes > 0 {
                        HStack(spacing: 6) {
                            ProgressView(value: progressFraction)
                                .frame(maxWidth: 130)
                                .tint(task.effectiveFocusedMinutes >= task.effectiveEstimatedMinutes ? .green : .accentColor)
                            Text("\(shortTime(task.effectiveFocusedMinutes))/\(shortTime(task.effectiveEstimatedMinutes))")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    if task.isParked {
                        HStack(spacing: 4) {
                            Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                            if !task.resumeNote.isEmpty {
                                Text(task.resumeNote).lineLimit(1)
                            }
                            if let parked = parkedDurationText {
                                Text(parked).foregroundStyle(.tertiary)
                            }
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                if !isSubtask, let project = task.project {
                    HStack(spacing: 3) {
                        Image(systemName: "flask.fill")
                        Text(project.title).lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                } else if !isSubtask {
                    HStack(spacing: 3) {
                        Image(systemName: "tray")
                        Text("待归类")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.quaternary.opacity(0.5), in: Capsule())
                }

                if !task.isDone && !isCurrentFocus && task.focusedSeconds > 0 {
                    Text("进行中")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.orange.opacity(0.14), in: Capsule())
                }

                if isOverdue {
                    Button { reschedule(to: today) } label: {
                        Text("→今天").font(.caption2.weight(.medium))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Color.accentColor)
                    .help("移到今天")
                }

                if !task.isDone && !task.hasSubtasks {
                    Button { timer.requestStart(task: task) } label: {
                        Image(systemName: isCurrentFocus ? "timer" : "play.circle")
                            .foregroundStyle(isCurrentFocus ? Color.accentColor : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help("开始专注")
                }

                if !isSubtask {
                    Button { addingSub.toggle() } label: {
                        Image(systemName: "plus").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("添加子任务")
                }
            }

            if addingSub {
                HStack {
                    TextField("子任务…", text: $subTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addSubtask)
                    Button("添加", action: addSubtask)
                        .disabled(subTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button { onEdit() } label: { Label("编辑详情…", systemImage: "square.and.pencil") }
            if isSubtask, siblings.count > 1 {
                Divider()
                Button { moveSubtask(by: -1) } label: { Label("上移", systemImage: "arrow.up") }
                    .disabled(siblingIndex == 0)
                Button { moveSubtask(by: 1) } label: { Label("下移", systemImage: "arrow.down") }
                    .disabled(siblingIndex == siblings.count - 1)
            }
            if !isSubtask {
                Divider()
                if !selectableProjects.isEmpty {
                    Menu {
                        ForEach(selectableProjects) { project in
                            Button { linkProject(project) } label: {
                                if task.project?.id == project.id {
                                    Label(project.title, systemImage: "checkmark")
                                } else {
                                    Text(project.title)
                                }
                            }
                        }
                        if task.project != nil {
                            Divider()
                            Button("移到待归类") { clearProject() }
                        }
                    } label: { Label("归属项目", systemImage: "flask") }
                }
                Button { reschedule(to: today) } label: { Label("移到今天", systemImage: "calendar") }
                Button { reschedule(to: tomorrow) } label: { Label("移到明天", systemImage: "calendar.badge.plus") }
                if !task.isDone {
                    if task.isParked {
                        Button { unpark(toToday: true) } label: { Label("放回今天", systemImage: "arrow.uturn.up") }
                    } else {
                        Button { parkTask() } label: { Label("搁置(移到缓存)", systemImage: "tray.and.arrow.down") }
                    }
                }
            }
            Divider()
            if !task.isDone {
                Button { abandon() } label: { Label("放弃(留痕)", systemImage: "xmark.circle") }
            }
            Button(role: .destructive, action: delete) { Label("删除", systemImage: "trash") }
        }
        .swipeActions(edge: .leading) {
            if !task.isDone {
                Button { abandon() } label: { Label("放弃", systemImage: "xmark.circle") }
                    .tint(.gray)
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive, action: delete) { Label("删除", systemImage: "trash") }
        }
    }

    private var parkedDurationText: String? {
        guard let parkedAt = task.parkedAt else { return nil }
        let mins = Int(Date().timeIntervalSince(parkedAt) / 60)
        if mins < 60 { return "已搁置 \(mins)m" }
        let hours = mins / 60
        return hours < 24 ? "已搁置 \(hours)h" : "已搁置 \(hours / 24)天"
    }

    private func shortTime(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h\(m)m"
    }

    private func toggle() {
        task.isDone.toggle()
        task.completedAt = task.isDone ? .now : nil
        context.insert(AppEvent(type: task.isDone ? .taskCompleted : .taskReopened, taskID: task.id))
    }

    private func reschedule(to day: Date) {
        task.plannedDate = day
        context.insert(AppEvent(type: .taskRescheduled, taskID: task.id))
    }

    /// This subtask's siblings, ordered as shown, and this task's index within them.
    private var siblings: [TaskItem] {
        (task.parent?.subtasks ?? []).sorted { $0.order < $1.order }
    }
    private var siblingIndex: Int {
        siblings.firstIndex { $0.id == task.id } ?? 0
    }

    /// Move this subtask up (delta -1) or down (delta +1) among its siblings,
    /// rewriting every sibling's `order` so the new order persists.
    private func moveSubtask(by delta: Int) {
        var subs = siblings
        let idx = siblingIndex
        let target = idx + delta
        guard target >= 0, target < subs.count else { return }
        subs.swapAt(idx, target)
        persistOrder(subs)
    }

    private func persistOrder(_ subs: [TaskItem]) {
        for (i, sub) in subs.enumerated() where sub.order != i {
            sub.order = i
        }
    }

    /// Park from the list (no focus needed) — the common "half-done yesterday,
    /// not doing it today" case. If it's the current focus, stop it too.
    private func parkTask() {
        if timer.currentTask?.id == task.id {
            timer.park(resumeNote: task.resumeNote)
        } else {
            task.isParked = true
            task.parkedAt = .now
            context.insert(AppEvent(type: .taskParked, taskID: task.id))
        }
    }

    private func unpark(toToday: Bool) {
        task.isParked = false
        task.parkedAt = nil
        if toToday { task.plannedDate = today }
        context.insert(AppEvent(type: .taskResumed, taskID: task.id))
    }

    private func linkProject(_ project: ValidationProject) {
        task.project = project
        task.goal = project.hypothesis?.goal
        context.insert(
            AppEvent(
                type: .goalLinked,
                payload: project.title,
                taskID: task.id,
                goalID: task.goal?.id
            )
        )
    }

    private func clearProject() {
        task.project = nil
        task.goal = nil
    }

    private func abandon() {
        timer.taskWillBeDeleted(task)
        task.isAbandoned = true
        task.abandonedAt = .now
        context.insert(AppEvent(type: .taskAbandoned, payload: task.title, taskID: task.id))
    }

    private func delete() {
        timer.taskWillBeDeleted(task)
        cloud.deleteTask(task, context: context)
    }

    private func addSubtask() {
        let title = subTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let sub = TaskItem(
            title: title,
            plannedDate: task.plannedDate,
            parent: task,
            order: (task.subtasks ?? []).count
        )
        sub.project = task.project
        sub.goal = task.goal
        context.insert(sub)
        context.insert(AppEvent(type: .taskCreated, payload: title, taskID: sub.id))
        subTitle = ""
        addingSub = false
    }
}

/// Live subtask reordering: as the dragged sibling hovers over a row, we rewrite
/// `order` right away so the list visibly shuffles and the drop position is
/// always shown. Scoped to one parent's subtasks (drops from elsewhere no-op).
private struct SubtaskDropDelegate: DropDelegate {
    let target: TaskItem
    @Binding var dragging: UUID?
    let orderedSiblings: () -> [TaskItem]

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target.id else { return }
        var subs = orderedSiblings()
        guard let from = subs.firstIndex(where: { $0.id == dragging }),
              let to = subs.firstIndex(where: { $0.id == target.id }),
              from != to else { return }
        withAnimation(.snappy) {
            let moved = subs.remove(at: from)
            subs.insert(moved, at: to)
            for (i, sub) in subs.enumerated() where sub.order != i {
                sub.order = i
            }
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
