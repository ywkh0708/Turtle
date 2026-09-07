import SwiftUI

/// Top-level switcher: today's board, the (day/week) review, and goals.
/// The focus surface is the always-on-top floating window (auto-shown on start),
/// not a main-window mode.
struct RootView: View {
    enum Tab: Hashable { case today, review, goals }
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TimerController.self) private var timer
    @Environment(FloatingTimerController.self) private var floating
    @Environment(CloudSyncStore.self) private var cloud
    @State private var tab: Tab = .today
    @State private var showCloud = false

    var body: some View {
        Group {
            if cloud.isLoggedIn {
                authenticatedContent
            } else {
                loggedOutContent
            }
        }
        .frame(minWidth: 460, minHeight: 660)
        .toolbar {
            if cloud.isLoggedIn {
                Button {
                    Task { await cloud.refreshFromServer(context: context, force: true) }
                } label: {
                    Label {
                        switch cloud.refreshFeedback {
                        case .succeeded:
                            Text("已同步")
                        case .failed:
                            Text("同步失败")
                        case .idle, .refreshing:
                            Text("立即同步")
                        }
                    } icon: {
                        switch cloud.refreshFeedback {
                        case .succeeded:
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        case .failed:
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                        case .idle, .refreshing:
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .symbolEffect(
                                    .rotate,
                                    options: .repeating,
                                    isActive: cloud.refreshFeedback == .refreshing
                                )
                        }
                    }
                }
                .help("立即从云端同步最新数据")
            }
            Button { showCloud = true } label: {
                Label(cloud.isLoggedIn ? "账号" : "登录", systemImage: "person.circle")
            }
        }
        .sheet(isPresented: $showCloud) { CloudSyncView(store: cloud) }
        .task {
            cloud.startAutomaticSync(context: context)
            await cloud.restoreSession()
            await cloud.bootstrapSync(context: context)
        }
        .onChange(of: tab) {
            Task { await cloud.refreshFromServer(context: context) }
        }
        .onChange(of: scenePhase) {
            guard scenePhase == .active else { return }
            Task { await cloud.refreshFromServer(context: context) }
        }
        // Starting a focus session pops the always-on-top focus window.
        .onChange(of: timer.focusStartToken) {
            if timer.phase == .focus { floating.show() }
        }
        .sheet(item: Binding(get: { timer.pendingStart },
                             set: { if $0 == nil { timer.cancelPendingStart() } })) { task in
            StartClarifySheet(
                task: task,
                onStart: { timer.confirmPendingStart() },
                onCancel: { timer.cancelPendingStart() }
            )
        }
    }

    private var authenticatedContent: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                Text("今日").tag(Tab.today)
                Text("复盘").tag(Tab.review)
                Text("目标").tag(Tab.goals)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal)
            .padding(.top, 10)

            switch tab {
            case .today: TodayView()
            case .review: ReviewView()
            case .goals: GoalsView()
            }
        }
    }

    private var loggedOutContent: some View {
        VStack(spacing: 18) {
            Spacer()
            Image("TurtleMark")
                .resizable()
                .scaledToFit()
                .frame(width: 96, height: 64)
                .accessibilityLabel("Turtle")
            Text("登录后继续使用 Turtle")
                .font(.title2.bold())
            Text("你的任务、目标和专注记录会在登录后显示。\n本机已有数据不会被删除。")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("登录或创建账号") {
                showCloud = true
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
