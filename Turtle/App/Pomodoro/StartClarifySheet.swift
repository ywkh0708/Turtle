import SwiftUI
import SwiftData

/// Shown when you start focusing a task that has no deliverable yet — a moment
/// to decide what this session should produce before committing deep work.
/// The deliverable is required to start (focus is only for deliverable-bearing
/// work; chores get checked off directly instead).
struct StartClarifySheet: View {
    @Bindable var task: TaskItem
    var onStart: () -> Void
    var onCancel: () -> Void

    @Query private var weekNotes: [WeekNote]
    @State private var deliverable = ""

    private var weekStart: Date {
        TurtleCalendar.weekInterval().start
    }
    private var weekFocus: String {
        (weekNotes.first { Calendar.current.isDate($0.weekStart, inSameDayAs: weekStart) }?.intention ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var canStart: Bool {
        !deliverable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("开始专注前:这次要产出什么?").font(.headline)
            Text(task.title).font(.title3.bold()).lineLimit(2)

            if !weekFocus.isEmpty {
                Label("本周聚焦:\(weekFocus)", systemImage: "target")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }

            TextEditor(text: $deliverable)
                .font(.body)
                .frame(minHeight: 84)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Button("取消", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("开始专注") {
                    task.deliverable = deliverable.trimmingCharacters(in: .whitespacesAndNewlines)
                    onStart()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canStart)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear { deliverable = task.deliverable }
    }
}
