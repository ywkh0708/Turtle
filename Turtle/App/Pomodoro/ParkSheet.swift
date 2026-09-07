import SwiftUI

/// Captures a "resume note" (续点) when explicitly setting the current task aside
/// for a higher-priority one. The note is optional — interruptions are urgent.
struct ParkSheet: View {
    let taskTitle: String
    var onPark: (String) -> Void
    var onCancel: () -> Void

    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("先搁置一下 · 记个续点").font(.headline)
            Text(taskTitle).font(.title3.bold()).lineLimit(2)
            Text("下次从哪接着做?(可跳过)").font(.caption).foregroundStyle(.secondary)

            TextEditor(text: $note)
                .font(.body)
                .frame(minHeight: 80)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            HStack {
                Button("取消", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("搁置") { onPark(note) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
    }
}
