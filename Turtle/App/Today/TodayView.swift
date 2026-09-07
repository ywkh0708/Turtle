import SwiftUI
import SwiftData

/// The planning board: a focus timer over three buckets — overdue (incomplete
/// from past days), today, and tomorrow (for planning the night before).
/// Tasks within a day are ordered by time slot (morning → afternoon → evening).
struct TodayView: View {
    @Environment(\.modelContext) private var context
    @Environment(FloatingTimerController.self) private var floating
    @Query(sort: [SortDescriptor(\TaskItem.order)]) private var allTasks: [TaskItem]
    @Query(sort: [SortDescriptor(\Goal.order)]) private var goals: [Goal]
    @State private var showTomorrow = false
    @State private var showDone = false
    @State private var showParked = false
    @State private var editing: TaskItem?
    @State private var editingIsNew = false
    @State private var draggingID: UUID?

    private var today: Date { Calendar.current.startOfDay(for: .now) }
    private var tomorrow: Date { Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today }

    private func day(of task: TaskItem) -> Date {
        Calendar.current.startOfDay(for: task.plannedDate ?? task.createdAt)
    }

    private func bySlotThenOrder(_ a: TaskItem, _ b: TaskItem) -> Bool {
        a.timeSlot.sortOrder != b.timeSlot.sortOrder
            ? a.timeSlot.sortOrder < b.timeSlot.sortOrder
            : a.order < b.order
    }

    /// Unfinished work from previous days — carried over to continue, not "late".
    private var carriedOver: [TaskItem] {
        allTasks.filter { $0.parent == nil && !$0.isDone && !$0.isAbandoned && !$0.isParked && day(of: $0) < today }
    }
    private var todayTasks: [TaskItem] {
        allTasks
            .filter { $0.parent == nil && !$0.isAbandoned && !$0.isParked && Calendar.current.isDate(day(of: $0), inSameDayAs: today) }
            .sorted(by: bySlotThenOrder)
    }
    private var tomorrowTasks: [TaskItem] {
        allTasks
            .filter { $0.parent == nil && !$0.isAbandoned && !$0.isParked && Calendar.current.isDate(day(of: $0), inSameDayAs: tomorrow) }
            .sorted(by: bySlotThenOrder)
    }
    /// Explicitly set-aside tasks (any day), oldest-parked first (so stale ones surface).
    private var parkedTasks: [TaskItem] {
        allTasks
            .filter { $0.parent == nil && $0.isParked && !$0.isDone && !$0.isAbandoned }
            .sorted { ($0.parkedAt ?? .distantPast) < ($1.parkedAt ?? .distantPast) }
    }
    private var parkedStaleness: String? {
        guard let oldest = parkedTasks.first?.parkedAt else { return nil }
        let days = Calendar.current.dateComponents([.day], from: oldest, to: .now).day ?? 0
        return days >= 1 ? "最久 \(days) 天" : nil
    }
    private var todayActive: [TaskItem] { todayTasks.filter { !$0.isDone } }
    private var todayDoneTasks: [TaskItem] {
        allTasks
            .filter {
                $0.parent == nil
                    && $0.isDone
                    && !$0.isAbandoned
                    && !$0.isParked
                    && wasCompletedToday($0)
            }
            .sorted { lhs, rhs in
                switch (lhs.completedAt, rhs.completedAt) {
                case let (l?, r?) where l != r:
                    return l > r
                case (.some, nil):
                    return true
                case (nil, .some):
                    return false
                default:
                    return bySlotThenOrder(lhs, rhs)
                }
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            PomodoroCard()
                .padding(.horizontal)
                .padding(.bottom, 10)
            Divider()
            board
        }
        .frame(minWidth: 460, minHeight: 640)
        .task { NotificationManager.shared.requestAuthorization() }
        .sheet(item: $editing) { task in
            TaskEditor(
                task: task,
                isNew: editingIsNew,
                goals: goals,
                onCommit: { commitEdit(task) },
                onCancel: { editing = nil }
            )
        }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 8) {
                Image("TurtleMark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 24)
                    .accessibilityHidden(true)
                Text("归途")
            }
            .font(.title2.bold())
            Spacer()
            Button { floating.toggle() } label: {
                Image(systemName: floating.isShown ? "pip.exit" : "pip.enter")
            }
            .buttonStyle(.plain)
            .foregroundStyle(floating.isShown ? Color.accentColor : .secondary)
            .help("桌面悬浮窗")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var board: some View {
        List {
            if !carriedOver.isEmpty {
                Section {
                    taskRows(carriedOver)
                } header: {
                    Label("继续中 · \(carriedOver.count)", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(Color.accentColor)
                }
            }

            Section {
                taskRows(todayActive)
                AddTaskRow(
                    placeholder: "添加今天的任务…",
                    onAdd: { addTask($0, on: today) },
                    onDetail: { openNewEditor(on: today) }
                )
                if !todayDoneTasks.isEmpty {
                    Button {
                        withAnimation(.snappy) { showDone.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .rotationEffect(.degrees(showDone ? 90 : 0))
                            Text("已完成 · \(todayDoneTasks.count)")
                            Spacer()
                        }
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showDone {
                        taskRows(todayDoneTasks, dimmed: true)
                    }
                }
            } header: {
                dayHeader("今天", today, trailing: todayTasks.isEmpty ? nil : "\(todayDoneTasks.count)/\(todayTasks.count)")
            }

            if !parkedTasks.isEmpty {
                Section {
                    Button {
                        withAnimation(.snappy) { showParked.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .rotationEffect(.degrees(showParked ? 90 : 0))
                            Image(systemName: "pause.circle")
                            Text("搁置中 · \(parkedTasks.count)")
                            if let staleness = parkedStaleness {
                                Text("· \(staleness)").foregroundStyle(.tertiary)
                            }
                            Spacer()
                        }
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showParked {
                        taskRows(parkedTasks, dimmed: true)
                    }
                }
            }

            Section {
                Button {
                    withAnimation(.snappy) { showTomorrow.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .rotationEffect(.degrees(showTomorrow ? 90 : 0))
                        Text("明天")
                        Text(tomorrow.formatted(.dateTime.month().day().weekday()))
                        Spacer()
                        if !tomorrowTasks.isEmpty {
                            Text("\(tomorrowTasks.count)")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showTomorrow {
                    taskRows(tomorrowTasks, dimmed: true)
                    AddTaskRow(
                        placeholder: "规划明天的任务…",
                        onAdd: { addTask($0, on: tomorrow) },
                        onDetail: { openNewEditor(on: tomorrow) }
                    )
                }
            }
        }
        .listStyle(.inset)
    }

    @ViewBuilder private func taskRows(_ tasks: [TaskItem], dimmed: Bool = false) -> some View {
        ForEach(tasks) { task in
            TaskRowView(task: task, dragging: $draggingID, onEdit: { startEdit(task) })
                .opacity(dimmed ? 0.5 : 1)
            ForEach((task.subtasks ?? []).sorted { $0.order < $1.order }) { sub in
                TaskRowView(task: sub, dragging: $draggingID, onEdit: { startEdit(sub) })
                    .padding(.leading, 26)
                    .opacity(dimmed ? 0.5 : 1)
            }
        }
    }

    private func dayHeader(_ title: String, _ date: Date, trailing: String?) -> some View {
        HStack {
            Text(title).fontWeight(.semibold)
            Text(date.formatted(.dateTime.month().day().weekday()))
                .foregroundStyle(.secondary)
            Spacer()
            if let trailing {
                Text(trailing).foregroundStyle(.secondary)
            }
        }
    }

    private func wasCompletedToday(_ task: TaskItem) -> Bool {
        if let completedAt = task.completedAt {
            return Calendar.current.isDate(completedAt, inSameDayAs: today)
        }
        return Calendar.current.isDate(day(of: task), inSameDayAs: today)
    }

    // MARK: Add / edit

    private func dayCount(_ date: Date) -> Int {
        allTasks.filter { $0.parent == nil && Calendar.current.isDate(day(of: $0), inSameDayAs: date) }.count
    }

    private func addTask(_ title: String, on date: Date) {
        let task = TaskItem(title: title, plannedDate: date, order: dayCount(date))
        context.insert(task)
        context.insert(AppEvent(type: .taskCreated, payload: title, taskID: task.id))
    }

    private func openNewEditor(on date: Date) {
        let draft = TaskItem(title: "", plannedDate: date, order: dayCount(date))
        editingIsNew = true
        editing = draft
    }

    private func startEdit(_ task: TaskItem) {
        editingIsNew = false
        editing = task
    }

    private func commitEdit(_ task: TaskItem) {
        if editingIsNew {
            context.insert(task)
            context.insert(AppEvent(type: .taskCreated, payload: task.title, taskID: task.id))
        }
        editing = nil
    }
}

/// A list row with a text field that adds a task on submit, plus a button that
/// opens the detail editor for a richer task.
private struct AddTaskRow: View {
    let placeholder: String
    let onAdd: (String) -> Void
    let onDetail: () -> Void
    @State private var text = ""

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle.fill").foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .onSubmit(submit)
            if hasText {
                Text("回车添加").font(.caption2).foregroundStyle(.tertiary)
            }
            Button(action: onDetail) {
                Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("带详情新建(交付物 / 时段 / 预估)")
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed)
        text = ""
    }
}
