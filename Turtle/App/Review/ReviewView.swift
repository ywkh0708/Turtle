import SwiftUI
import SwiftData
import Charts

/// Unified review surface — reflect on a time window at **day or week** scope.
/// Same skeleton, different window (a zoom level, not a separate feature).
struct ReviewView: View {
    enum Scope: Hashable { case day, week }

    @Environment(\.modelContext) private var context
    @Query private var allTasks: [TaskItem]
    @Query private var allSessions: [FocusSession]
    @Query(sort: [SortDescriptor(\Goal.order)]) private var goals: [Goal]
    @Query private var dailyReviews: [DailyReview]
    @Query private var weekNotes: [WeekNote]

    @State private var scope: Scope = .day
    @State private var reflection = ""
    @State private var intention = ""
    @State private var dayReviewRef: DailyReview?
    @State private var weekNoteRef: WeekNote?

    // MARK: Window

    private var calendar: Calendar { TurtleCalendar.current }
    private var today: Date { calendar.startOfDay(for: .now) }
    private var weekStart: Date { TurtleCalendar.weekInterval().start }
    private var weekEnd: Date { TurtleCalendar.weekInterval().end }
    private var windowEnd: Date {
        scope == .day ? (calendar.date(byAdding: .day, value: 1, to: today) ?? today) : weekEnd
    }
    private var windowStart: Date { scope == .day ? today : weekStart }
    private func inWindow(_ date: Date) -> Bool { date >= windowStart && date < windowEnd }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Picker("", selection: $scope) {
                    Text("日").tag(Scope.day)
                    Text("周").tag(Scope.week)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                header
                statsRow
                goalSection
                if scope == .day {
                    perTaskSection
                    calibrationSection
                    energySection
                } else {
                    dailyDistributionSection
                    intentionSection
                }
                reflectionSection
            }
            .padding()
        }
        .onAppear(perform: loadTexts)
        .onChange(of: scope) { loadTexts() }
        .onChange(of: reflection) { saveReflection() }
        .onChange(of: intention) { saveIntention() }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 8) {
            if scope == .day {
                Image("TurtleMark")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 27, height: 20)
                    .accessibilityHidden(true)
                Text("今日复盘").font(.title3.bold())
            } else {
                Text("🗓 本周复盘").font(.title3.bold())
            }
            Spacer()
            Text(dateRange).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
            if scope == .day {
                StatCard(title: "完成率", value: "\(Int(completionRate * 100))%",
                         caption: "\(dayDoneCount)/\(dayTopTasks.count)", color: .accentColor)
            } else {
                StatCard(title: "完成任务", value: "\(doneInWindow)", caption: "本周", color: .accentColor)
            }
            StatCard(title: "专注时长", value: durationString(totalFocus),
                     caption: scope == .day ? "今日累计" : "本周累计", color: .orange)
            StatCard(title: "番茄数", value: "\(pomodoroCount)", caption: "完成的专注", color: .green)
        }
    }

    private var alignedFocus: TimeInterval {
        windowSessions.filter { $0.task?.goal != nil }.reduce(0) { $0 + $1.actualDuration }
    }

    @ViewBuilder private var goalSection: some View {
        // Only show when focus was actually attributed to a goal — otherwise it's
        // structural noise (always ~0% for a single north star with no task linking).
        if alignedFocus > 0 {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(scope == .day ? "目标对齐" : "目标投入(本周)").font(.headline)
                    Spacer()
                    if totalFocus > 0 {
                        Text("\(Int(alignedRatio * 100))% 投入长期目标")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(goalRows) { row in
                    HStack(spacing: 8) {
                        if scope == .week, let goal = row.goal {
                            Button { togglePin(goal) } label: {
                                Image(systemName: isPinned(goal) ? "star.fill" : "star")
                                    .foregroundStyle(isPinned(goal) ? .yellow : .secondary)
                            }
                            .buttonStyle(.plain)
                            .help("设为本周聚焦")
                        }
                        Circle().fill(row.color).frame(width: 8, height: 8)
                        Text(row.name).lineLimit(1)
                        Spacer()
                        Text(durationString(row.seconds)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.callout)
                }
            }
        }
    }

    @ViewBuilder private var perTaskSection: some View {
        if !perTask.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("各任务耗时").font(.headline)
                ForEach(perTask, id: \.task.id) { row in
                    HStack {
                        Image(systemName: row.task.isDone ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(row.task.isDone ? Color.accentColor : .secondary)
                        Text(row.task.title).lineLimit(1)
                        Spacer()
                        Text(durationString(row.seconds)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    .font(.callout)
                }
            }
        }
    }

    @ViewBuilder private var calibrationSection: some View {
        if !calibrationRows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("预估校准").font(.headline)
                    Spacer()
                    Text("计划 \(durationString(Double(plannedTotal) * 60)) · 实际 \(durationString(Double(actualTotal) * 60))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(calibrationRows, id: \.task.id) { row in
                    HStack {
                        Image(systemName: row.task.isDone ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(row.task.isDone ? Color.accentColor : .secondary)
                        Text(row.task.title).lineLimit(1)
                        Spacer()
                        Text("\(durationString(Double(row.actual) * 60)) / \(durationString(Double(row.estimate) * 60))")
                            .monospacedDigit()
                            .foregroundStyle(calibrationColor(actual: row.actual, estimate: row.estimate))
                    }
                    .font(.callout)
                }
            }
        }
    }

    private var energySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("今日精力").font(.headline)
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { i in
                    Button { setEnergy(i) } label: {
                        Image(systemName: i <= (dayReview?.energy ?? 0) ? "circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(i <= (dayReview?.energy ?? 0) ? Color.orange : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var dailyDistributionSection: some View {
        let data = dailyFocus
        if data.contains(where: { $0.minutes > 0 }) {
            VStack(alignment: .leading, spacing: 8) {
                Text("每日专注分布").font(.headline)
                Chart(data) { day in
                    BarMark(x: .value("日", day.label), y: .value("分钟", day.minutes))
                        .foregroundStyle(day.isToday ? Color.accentColor : Color.orange.opacity(0.85))
                        .cornerRadius(4)
                        .annotation(position: .top) {
                            if day.minutes > 0 {
                                Text(shortTime(day.minutes)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                }
                .chartYAxis(.hidden)
                .frame(height: 130)
            }
        }
    }

    private var intentionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("本周聚焦 / 承诺").font(.headline)
            TextEditor(text: $intention)
                .frame(minHeight: 70)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var reflectionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(scope == .day ? "当日反思" : "周反思").font(.headline)
            TextEditor(text: $reflection)
                .frame(minHeight: 100)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var dateRange: String {
        if scope == .day { return today.formatted(.dateTime.month().day().weekday()) }
        let last = calendar.date(byAdding: .day, value: -1, to: weekEnd) ?? weekEnd
        return "\(weekStart.formatted(.dateTime.month().day())) – \(last.formatted(.dateTime.month().day()))"
    }

    // MARK: Derived stats

    private var activeGoals: [Goal] { goals.filter { $0.status == .active } }

    private var windowSessions: [FocusSession] {
        allSessions.filter { $0.kind == .focus && $0.isValidForStatistics && inWindow($0.startedAt) }
    }
    private var totalFocus: TimeInterval { windowSessions.reduce(0) { $0 + $1.actualDuration } }
    private var pomodoroCount: Int { windowSessions.filter(\.wasCompleted).count }

    private var dayTopTasks: [TaskItem] {
        allTasks.filter {
            $0.parent == nil && !$0.isAbandoned
                && calendar.isDate($0.plannedDate ?? $0.createdAt, inSameDayAs: today)
        }
    }
    private var dayDoneCount: Int { dayTopTasks.filter(\.isDone).count }
    private var completionRate: Double {
        dayTopTasks.isEmpty ? 0 : Double(dayDoneCount) / Double(dayTopTasks.count)
    }
    private var doneInWindow: Int {
        allTasks.filter { $0.isDone && ($0.completedAt.map(inWindow) ?? false) }.count
    }

    private func goalFocus(_ goal: Goal) -> TimeInterval {
        windowSessions.filter { $0.task?.goal?.id == goal.id }.reduce(0) { $0 + $1.actualDuration }
    }
    private var alignedRatio: Double {
        guard totalFocus > 0 else { return 0 }
        let aligned = windowSessions.filter { $0.task?.goal != nil }.reduce(0) { $0 + $1.actualDuration }
        return aligned / totalFocus
    }

    private var goalRows: [GoalRowVM] {
        var rows: [GoalRowVM]
        if scope == .week {
            rows = activeGoals.map {
                GoalRowVM(id: $0.id.uuidString, goal: $0, name: $0.title,
                          color: GoalPalette.color($0.colorTag), seconds: goalFocus($0))
            }
            .sorted { (isPinned($0.goal) ? 1 : 0, $0.seconds) > (isPinned($1.goal) ? 1 : 0, $1.seconds) }
        } else {
            rows = activeGoals.compactMap { g -> GoalRowVM? in
                let s = goalFocus(g)
                guard s > 0 else { return nil }
                return GoalRowVM(id: g.id.uuidString, goal: g, name: g.title,
                                 color: GoalPalette.color(g.colorTag), seconds: s)
            }
            .sorted { $0.seconds > $1.seconds }
        }
        let unassigned = windowSessions.filter { $0.task?.goal == nil }.reduce(0) { $0 + $1.actualDuration }
        if unassigned > 0 {
            rows.append(GoalRowVM(id: "unassigned", goal: nil, name: "未归属", color: .secondary, seconds: unassigned))
        }
        return rows
    }

    private var perTask: [(task: TaskItem, seconds: TimeInterval)] {
        Dictionary(grouping: windowSessions.filter { $0.task != nil }) { $0.task! }
            .map { (task: $0.key, seconds: $0.value.reduce(0) { $0 + $1.actualDuration }) }
            .sorted { $0.seconds > $1.seconds }
    }

    /// Focus minutes per day across the current week (for the week distribution chart).
    private var dailyFocus: [DayFocus] {
        let cal = calendar
        let symbols = ["日", "一", "二", "三", "四", "五", "六"]
        return (0..<7).map { offset in
            let dayStart = cal.date(byAdding: .day, value: offset, to: weekStart) ?? weekStart
            let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
            let secs = allSessions
                .filter { $0.kind == .focus && $0.isValidForStatistics && $0.startedAt >= dayStart && $0.startedAt < dayEnd }
                .reduce(0) { $0 + $1.actualDuration }
            let weekday = cal.component(.weekday, from: dayStart)
            return DayFocus(id: offset, label: symbols[weekday - 1], minutes: Int(secs) / 60,
                            isToday: cal.isDateInToday(dayStart))
        }
    }

    private func shortTime(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h\(m)m"
    }

    private var calibrationRows: [(task: TaskItem, estimate: Int, actual: Int)] {
        dayTopTasks
            .filter { $0.effectiveEstimatedMinutes > 0 }
            .map { (task: $0, estimate: $0.effectiveEstimatedMinutes, actual: $0.effectiveFocusedMinutes) }
    }
    private var plannedTotal: Int { calibrationRows.reduce(0) { $0 + $1.estimate } }
    private var actualTotal: Int { calibrationRows.reduce(0) { $0 + $1.actual } }
    private func calibrationColor(actual: Int, estimate: Int) -> Color {
        if actual >= estimate { return .green }
        if actual == 0 { return .secondary }
        return .orange
    }

    // MARK: Records / persistence

    private var dayReview: DailyReview? {
        dayReviewRef ?? dailyReviews.first { calendar.isDate($0.date, inSameDayAs: today) }
    }
    private var weekNote: WeekNote? {
        weekNoteRef ?? weekNotes.first { calendar.isDate($0.weekStart, inSameDayAs: weekStart) }
    }

    @discardableResult private func ensureDayReview() -> DailyReview {
        if let r = dayReview { dayReviewRef = r; return r }
        let r = DailyReview(date: today)
        context.insert(r)
        dayReviewRef = r
        return r
    }
    @discardableResult private func ensureWeekNote() -> WeekNote {
        if let n = weekNote { weekNoteRef = n; return n }
        let n = WeekNote(weekStart: weekStart)
        context.insert(n)
        weekNoteRef = n
        return n
    }

    private func loadTexts() {
        reflection = (scope == .day ? dayReview?.reflection : weekNote?.reflection) ?? ""
        intention = weekNote?.intention ?? ""
    }
    private func saveReflection() {
        if scope == .day {
            if dayReview == nil && reflection.isEmpty { return }
            ensureDayReview().reflection = reflection
        } else {
            if weekNote == nil && reflection.isEmpty { return }
            ensureWeekNote().reflection = reflection
        }
    }
    private func saveIntention() {
        if weekNote == nil && intention.isEmpty { return }
        ensureWeekNote().intention = intention
    }
    private func setEnergy(_ value: Int) { ensureDayReview().energy = value }

    private func isPinned(_ goal: Goal?) -> Bool {
        guard let goal else { return false }
        return (weekNote?.focusGoalIDs ?? []).contains(goal.id)
    }
    private func togglePin(_ goal: Goal) {
        let n = ensureWeekNote()
        if n.focusGoalIDs.contains(goal.id) {
            n.focusGoalIDs.removeAll { $0 == goal.id }
        } else {
            n.focusGoalIDs.append(goal.id)
        }
    }

    private func durationString(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m) 分钟"
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    let caption: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.bold().monospacedDigit()).foregroundStyle(color)
            Text(caption).font(.caption2).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct DayFocus: Identifiable {
    let id: Int
    let label: String
    let minutes: Int
    let isToday: Bool
}

private struct GoalRowVM: Identifiable {
    let id: String
    let goal: Goal?
    let name: String
    let color: Color
    let seconds: TimeInterval
}
