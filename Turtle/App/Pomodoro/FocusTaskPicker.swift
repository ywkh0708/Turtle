import SwiftUI
import SwiftData

/// Shown when you hit play with no task chosen — pick today's task to focus on
/// (or fall back to an unbound free-focus session).
struct FocusTaskPicker: View {
    @Environment(TimerController.self) private var timer
    @Query(sort: [SortDescriptor(\TaskItem.order)]) private var allTasks: [TaskItem]
    var onPick: () -> Void

    private var today: Date { Calendar.current.startOfDay(for: .now) }

    /// Everything you could focus on right now: carried-over + today's unfinished.
    private var tasks: [TaskItem] {
        allTasks
            .filter { t in
                !t.hasSubtasks && !t.isDone && !t.isAbandoned && !t.isParked
                    && Calendar.current.startOfDay(for: t.plannedDate ?? t.createdAt) <= today
            }
            .sorted { a, b in
                let da = Calendar.current.startOfDay(for: a.plannedDate ?? a.createdAt)
                let db = Calendar.current.startOfDay(for: b.plannedDate ?? b.createdAt)
                return da != db ? da < db : a.order < b.order
            }
    }

    private func isCarriedOver(_ task: TaskItem) -> Bool {
        Calendar.current.startOfDay(for: task.plannedDate ?? task.createdAt) < today
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("选择要专注的任务")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

            if tasks.isEmpty {
                Text("还没有可专注的任务(今天 / 继续中都为空)。去「今日」加一个吧")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(12)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(tasks) { task in
                            Button {
                                timer.requestStart(task: task)
                                onPick()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "target").foregroundStyle(.secondary)
                                    if let parent = task.parent {
                                        Text("\(parent.title) ›")
                                            .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                    }
                                    Text(task.title).lineLimit(1)
                                    if isCarriedOver(task) {
                                        Text("继续").font(.caption2).foregroundStyle(.orange)
                                    }
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                                .padding(.vertical, 6)
                                .padding(.horizontal, 10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .frame(height: min(CGFloat(tasks.count) * 34 + 6, 220))

                Divider().padding(.vertical, 2)

                Button {
                    timer.start(task: nil)
                    onPick()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "timer")
                        Text("不绑定任务,直接专注")
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .padding(.vertical, 7)
                    .padding(.horizontal, 12)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .frame(width: 264)
        .padding(.bottom, 6)
    }
}
