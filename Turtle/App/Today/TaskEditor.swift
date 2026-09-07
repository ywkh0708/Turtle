import SwiftUI
import SwiftData

/// Detail editor for a task — used both for "add with details" and for editing
/// an existing task. Everything except the title is optional (the one-line
/// quick-add still exists for fast capture).
///
/// Layout is header / scrollable fields / pinned footer so the commit button is
/// always visible and clickable.
struct TaskEditor: View {
    @Bindable var task: TaskItem
    let isNew: Bool
    let goals: [Goal]
    var onCommit: () -> Void
    var onCancel: () -> Void

    @FocusState private var titleFocused: Bool
    @Query private var weekNotes: [WeekNote]
    @Query(sort: [SortDescriptor(\ValidationProject.order)]) private var projects: [ValidationProject]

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
    private var northStars: [Goal] { goals.filter { $0.status == .active && $0.horizon == .longTerm } }
    private var weekStart: Date {
        TurtleCalendar.weekInterval().start
    }
    private var weekFocus: String {
        (weekNotes.first { Calendar.current.isDate($0.weekStart, inSameDayAs: weekStart) }?.intention ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var hasContext: Bool { !northStars.isEmpty || !weekFocus.isEmpty }

    private var canCommit: Bool {
        !task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isNew ? "新建任务" : "编辑任务").font(.headline)
                Spacer()
            }
            .padding()

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if hasContext { contextCard }
                    labeled("任务标题") {
                        TextField("例如:写本周周报", text: $task.title)
                            .textFieldStyle(.roundedBorder)
                            .focused($titleFocused)
                    }

                    labeled("交付物 / 完成的标志") {
                        multilineField("做完会产出什么?(可选)", text: $task.deliverable, minHeight: 54)
                    }

                    labeled("时段") {
                        Picker("", selection: slotBinding) {
                            ForEach(TimeSlot.allCases, id: \.self) { slot in
                                Text(slot.label).tag(slot)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    labeled("预计耗时") {
                        if task.hasSubtasks {
                            Text("由 \((task.subtasks ?? []).count) 个子任务汇总:\(minutesLabel(task.effectiveEstimatedMinutes))")
                                .font(.callout).foregroundStyle(.secondary)
                        } else {
                            HStack(spacing: 10) {
                                Picker("", selection: $task.estimatedMinutes) {
                                    ForEach(TaskEditor.minutePresets, id: \.self) { m in
                                        Text(minutesLabel(m)).tag(m)
                                    }
                                }
                                .labelsHidden()
                                .fixedSize()
                                if task.estimatedMinutes > 0 {
                                    Text("≈ \(estimatedPomodoros) 个番茄")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    labeled("归属项目") {
                        Picker("", selection: projectIDBinding) {
                            Text("待归类").tag(UUID?.none)
                            ForEach(selectableProjects) { project in
                                Text(project.title).tag(Optional(project.id))
                            }
                        }
                        .labelsHidden()
                    }

                    if let project = task.project {
                        labeled("归属路径") {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(project.title, systemImage: "flask.fill")
                                if let hypothesis = project.hypothesis {
                                    Label(hypothesis.title, systemImage: "lightbulb")
                                }
                                if let goal = project.hypothesis?.goal {
                                    Label(goal.title, systemImage: "star.fill")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                        }
                    } else {
                        labeled("归属状态") {
                            HStack(spacing: 6) {
                                Image(systemName: "tray")
                                Text("待归类")
                                if let legacyGoal = task.goal {
                                    Text("· 原目标：\(legacyGoal.title)")
                                }
                            }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    labeled("备注") {
                        multilineField("可选", text: $task.note, minHeight: 70)
                    }
                }
                .padding()
            }

            Divider()

            HStack {
                Button("取消", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(isNew ? "添加" : "完成") { onCommit() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canCommit)
            }
            .padding()
        }
        .frame(width: 430, height: 540)
        .onAppear { if isNew { titleFocused = true } }
    }

    /// Just-in-time context shown only while creating/editing a task — the north
    /// star + this week's focus, so a new task is written with them in mind.
    @ViewBuilder private var contextCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let star = northStars.first {
                Label(star.title, systemImage: "star.fill")
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            if !weekFocus.isEmpty {
                Label {
                    Text("本周聚焦:\(weekFocus)").lineLimit(3)
                } icon: {
                    Image(systemName: "target")
                }
                .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func labeled(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            content()
        }
    }

    /// A multi-line editor where Return inserts a newline, with a placeholder.
    @ViewBuilder
    private func multilineField(_ placeholder: String, text: Binding<String>, minHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 9)
                    .allowsHitTesting(false)
            }
            TextEditor(text: text)
                .frame(minHeight: minHeight)
                .padding(4)
                .scrollContentBackground(.hidden)
        }
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    static let minutePresets = [0, 15, 30, 45, 60, 90, 120, 180, 240]

    private func minutesLabel(_ m: Int) -> String {
        if m == 0 { return "不预估" }
        if m < 60 { return "\(m) 分钟" }
        let h = Double(m) / 60
        return h == h.rounded() ? "\(Int(h)) 小时" : String(format: "%.1f 小时", h)
    }

    /// Focus length from settings (default 30), used to derive pomodoro count.
    private var focusMinutes: Int {
        let v = UserDefaults.standard.double(forKey: "pomodoro.focusMin")
        return v > 0 ? Int(v) : 30
    }

    private var estimatedPomodoros: Int {
        guard task.estimatedMinutes > 0, focusMinutes > 0 else { return 0 }
        return Int(ceil(Double(task.estimatedMinutes) / Double(focusMinutes)))
    }

    private var slotBinding: Binding<TimeSlot> {
        Binding(get: { task.timeSlot }, set: { task.timeSlot = $0 })
    }

    private var projectIDBinding: Binding<UUID?> {
        Binding(
            get: { task.project?.id },
            set: { newID in
                task.project = selectableProjects.first { $0.id == newID }
                if let project = task.project {
                    task.goal = project.hypothesis?.goal
                } else {
                    task.goal = nil
                }
            }
        )
    }
}
