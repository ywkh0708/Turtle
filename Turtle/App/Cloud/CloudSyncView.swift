import SwiftUI
import SwiftData
import Observation
import AppKit
import CryptoKit

@MainActor
@Observable
final class CloudSyncStore {
    enum RefreshFeedback: Equatable {
        case idle
        case refreshing
        case succeeded
        case failed
    }

    /// No built-in server: Turtle is self-hosted, so the address is entered at
    /// login and remembered from there.
    private static let defaultServerURL = ""
    private static let pendingChangesKey = "cloud.hasPendingChanges"
    private static let pendingOperatingLoopChangesKey = "cloud.hasPendingOperatingLoopChanges"
    private static let pendingTaskDeletesKey = "cloud.pendingTaskDeletes"
    private static let pendingGoalDeletesKey = "cloud.pendingGoalDeletes"
    private static let pendingProjectDeletesKey = "cloud.pendingProjectDeletes"
    private static let automaticSyncVersion = 5
    /// A push that is identical to the copy the server already accepted is
    /// skipped, so the fingerprint cache is what keeps a routine sync at a
    /// handful of requests instead of one per record.
    private static let fingerprintCacheFileName = "TurtleSyncFingerprints.json"
    /// Rebuild the cache once a day so client and server can never drift
    /// apart indefinitely (e.g. after the server restores from a backup).
    private static let fingerprintCacheLifetime: TimeInterval = 24 * 60 * 60
    private static let minimumRetryDelay: TimeInterval = 3
    private static let maximumRetryDelay: TimeInterval = 300
    var serverURL = UserDefaults.standard.string(forKey: "cloud.serverURL") ?? defaultServerURL
    var email = UserDefaults.standard.string(forKey: "cloud.email") ?? ""
    var password = ""
    var status = "未登录"
    var agentStatus = ""
    var generatedAPIToken = ""
    private var token = UserDefaults.standard.string(forKey: "cloud.token") ?? ""
    private var dataOwnerEmail = UserDefaults.standard.string(forKey: "cloud.dataOwnerEmail") ?? ""
    @ObservationIgnored private var saveObserver: NSObjectProtocol?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var automaticSyncLoop: Task<Void, Never>?
    @ObservationIgnored private var refreshFeedbackResetTask: Task<Void, Never>?
    @ObservationIgnored private var syncContext: ModelContext?
    private(set) var isSynchronizing = false
    private(set) var isRefreshing = false
    private(set) var refreshFeedback: RefreshFeedback = .idle
    @ObservationIgnored private var syncAgain = false
    @ObservationIgnored private var ignoreSaveNotifications = false
    @ObservationIgnored private var lastServerRefresh = Date.distantPast
    @ObservationIgnored private var lastOperatingLoopAttempt = Date.distantPast
    @ObservationIgnored private var syncedFingerprints: [String: String] = [:]
    @ObservationIgnored private var fingerprintsLoaded = false
    @ObservationIgnored private var fingerprintCacheStamp = Date.now
    @ObservationIgnored private var consecutiveSyncFailures = 0
    @ObservationIgnored private var nextSyncAllowedAt = Date.distantPast

    var isLoggedIn: Bool { !token.isEmpty }

    func startAutomaticSync(context: ModelContext) {
        guard saveObserver == nil else { return }
        syncContext = context
        saveObserver = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave,
            object: context,
            queue: .main
        ) { [weak self] _ in
            // Read `ignoreSaveNotifications` synchronously. Hopping through an
            // unstructured Task let the flag reset before this block ran, so
            // every deliberately-suppressed save still scheduled a sync.
            MainActor.assumeIsolated {
                guard let self, let context = self.syncContext else { return }
                self.localDataDidChange(context: context)
            }
        }
        automaticSyncLoop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self, let context = self.syncContext else { return }
                if context.hasChanges {
                    self.markPending()
                    try? self.saveWithoutScheduling(context)
                }
                // A sync in progress is left strictly alone. This tick used to
                // reach `scheduleAutomaticSync`, whose `debounceTask?.cancel()`
                // tore down the in-flight URLSession request every 3 seconds --
                // which is what crashed CFNetwork's loader queue.
                guard !self.isSynchronizing, self.isLoggedIn,
                      Date() >= self.nextSyncAllowedAt else { continue }
                let defaults = UserDefaults.standard
                if defaults.bool(forKey: Self.pendingChangesKey) {
                    self.scheduleAutomaticSync(context: context)
                } else if defaults.bool(forKey: Self.pendingOperatingLoopChangesKey),
                          Date().timeIntervalSince(self.lastOperatingLoopAttempt) >= 60 {
                    self.scheduleAutomaticSync(context: context)
                }
            }
        }
    }

    private func localDataDidChange(context: ModelContext) {
        guard !ignoreSaveNotifications else { return }
        if isSynchronizing {
            syncAgain = true
            markPending()
            return
        }
        markPending()
        scheduleAutomaticSync(context: context)
    }

    private func markPending() {
        UserDefaults.standard.set(true, forKey: Self.pendingChangesKey)
    }

    private func scheduleAutomaticSync(context: ModelContext) {
        guard isLoggedIn else { return }
        // `cancel()` below is only ever safe during the 700ms debounce window.
        // Once `sync` is running the same task owns the live HTTP request, so
        // queue a follow-up run instead of killing it.
        if isSynchronizing {
            syncAgain = true
            return
        }
        debounceTask?.cancel()
        debounceTask = Task { [weak self, weak context] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self, let context else { return }
            _ = await self.sync(context: context)
        }
    }

    func restoreSession() async {
        guard !token.isEmpty else { return }
        do {
            let api = CloudAPI(baseURL: serverURL, token: token)
            let account: AccountResponse = try await api.request("/auth/me", as: AccountResponse.self)
            let accountEmail = Self.normalizedEmail(account.email)
            guard dataOwnerEmail.isEmpty || dataOwnerEmail == accountEmail else {
                logout()
                status = "本机数据属于 \(dataOwnerEmail)，请使用该账号登录"
                return
            }
            claimLocalData(for: accountEmail)
            email = accountEmail
            UserDefaults.standard.set(email, forKey: "cloud.email")
            status = "已登录：\(email)"
        } catch {
            logout()
            status = "登录已过期，请重新登录"
        }
    }

    func login(register: Bool, context: ModelContext) async {
        do {
            let accountEmail = Self.normalizedEmail(email)
            guard dataOwnerEmail.isEmpty || dataOwnerEmail == accountEmail else {
                status = "无法登录：本机数据已属于 \(dataOwnerEmail)"
                return
            }
            let normalizedServerURL = try CloudAPI.normalizedBaseURL(serverURL)
            resetFingerprints()
            serverURL = normalizedServerURL
            let api = CloudAPI(baseURL: normalizedServerURL, token: nil)
            let credentials = Credentials(email: accountEmail, password: password)
            if register { _ = try await api.request("/auth/register", method: "POST", body: credentials, as: EmptyResponse.self) }
            let result: TokenResponse = try await api.request("/auth/login", method: "POST", body: credentials, as: TokenResponse.self)
            token = result.accessToken
            email = accountEmail
            claimLocalData(for: accountEmail)
            UserDefaults.standard.set(token, forKey: "cloud.token")
            UserDefaults.standard.set(serverURL, forKey: "cloud.serverURL")
            UserDefaults.standard.set(email, forKey: "cloud.email")
            password = ""
            status = "已登录：\(email)"
            await bootstrapSync(context: context)
        } catch { status = "登录失败：\(error.localizedDescription)" }
    }

    @discardableResult
    func sync(context: ModelContext) async -> Bool {
        guard !token.isEmpty else { status = "请先登录"; return false }
        guard dataOwnerEmail == Self.normalizedEmail(email) else {
            status = "同步已停止：本机数据与当前账号不匹配"
            return false
        }
        if isSynchronizing {
            syncAgain = true
            return false
        }
        isSynchronizing = true
        loadFingerprintsIfNeeded()
        defer {
            isSynchronizing = false
            // Keep whatever progress a partial run made, so an interrupted
            // sync resumes instead of restarting from the first record.
            persistFingerprints()
            if syncAgain {
                syncAgain = false
                scheduleAutomaticSync(context: context)
            }
        }
        do {
            let api = CloudAPI(baseURL: serverURL, token: token)
            var operatingLoopPushSucceeded = true
            if context.hasChanges { try saveWithoutScheduling(context) }
            try await flushPendingDeletes(api: api)
            let goals = try context.fetch(FetchDescriptor<Goal>())
            for goal in goals {
                let remote = try await pushIfChanged(
                    GoalPayload(goal), key: "goal:\(goal.id.uuidString)", path: "/goals", api: api
                )
                if let remote, let remoteID = CloudID.uuid(remote.id), remoteID != goal.id {
                    goal.id = remoteID
                }
            }
            // Newer servers persist the operating loop. During a rolling
            // deployment an older server can still sync the original Turtle
            // records without causing the client to lose local project links.
            do {
                let hypotheses = try context.fetch(FetchDescriptor<Hypothesis>())
                for hypothesis in hypotheses {
                    try await pushIfChanged(
                        HypothesisPayload(hypothesis),
                        key: "hypothesis:\(hypothesis.id.uuidString)",
                        path: "/hypotheses", api: api
                    )
                }
                let projects = try context.fetch(FetchDescriptor<ValidationProject>())
                for project in projects {
                    try await pushIfChanged(
                        ValidationProjectPayload(project),
                        key: "project:\(project.id.uuidString)",
                        path: "/projects", api: api
                    )
                }
                let updates = try context.fetch(FetchDescriptor<ProjectUpdate>())
                for update in updates {
                    try await pushIfChanged(
                        ProjectUpdatePayload(update),
                        key: "projectUpdate:\(update.id.uuidString)",
                        path: "/project-updates", api: api
                    )
                }
            } catch CloudAPIError.server(status: 404, detail: _) {
                // Backward-compatible rollout: keep the new records local until
                // the server exposes the operating-loop resources.
                operatingLoopPushSucceeded = false
            }
            lastOperatingLoopAttempt = .now
            let tasks = try context.fetch(FetchDescriptor<TaskItem>())
            for task in tasks {
                try await pushIfChanged(
                    TaskPayload(task), key: "task:\(task.id.uuidString)", path: "/tasks", api: api
                )
            }
            let sessions = try context.fetch(FetchDescriptor<FocusSession>())
            for session in sessions {
                try await pushIfChanged(
                    FocusSessionPayload(session), key: "session:\(session.id.uuidString)",
                    path: "/sessions", api: api
                )
            }
            let dailyReviews = try context.fetch(FetchDescriptor<DailyReview>())
            for review in dailyReviews {
                try await pushIfChanged(
                    DailyReviewPayload(review), key: "dailyReview:\(review.id.uuidString)",
                    path: "/reviews/daily", method: "PUT", api: api
                )
            }
            let weekNotes = try context.fetch(FetchDescriptor<WeekNote>())
            for note in weekNotes {
                try await pushIfChanged(
                    WeekNotePayload(note), key: "weekNote:\(note.id.uuidString)",
                    path: "/reviews/week", method: "PUT", api: api
                )
            }
            let events = try context.fetch(FetchDescriptor<AppEvent>())
            for event in events {
                try await pushIfChanged(
                    AppEventPayload(event), key: "event:\(event.id.uuidString)",
                    path: "/events", api: api
                )
            }
            let counts = try await pullNewRecords(context: context, api: api)
            let operatingLoopSynced = operatingLoopPushSucceeded && counts.supportsOperatingLoop
            lastServerRefresh = Date()
            consecutiveSyncFailures = 0
            nextSyncAllowedAt = .distantPast
            UserDefaults.standard.set(syncAgain, forKey: Self.pendingChangesKey)
            UserDefaults.standard.set(
                !operatingLoopSynced,
                forKey: Self.pendingOperatingLoopChangesKey
            )
            UserDefaults.standard.set(Self.automaticSyncVersion, forKey: "cloud.syncPayloadVersion")
            status = "已自动同步：\(counts.tasks) 个任务、\(counts.goals) 个目标、\(counts.sessions) 条专注记录"
            return true
        } catch {
            guard !Self.isCancellation(error) else { return false }
            consecutiveSyncFailures += 1
            let delay = min(
                Self.maximumRetryDelay,
                Self.minimumRetryDelay * pow(2, Double(consecutiveSyncFailures - 1))
            )
            nextSyncAllowedAt = Date().addingTimeInterval(delay)
            status = "同步失败，\(Int(delay)) 秒后重试：\(error.localizedDescription)"
            return false
        }
    }

    /// Migrate any pre-auto-sync local changes once, then treat the server as
    /// authoritative on subsequent launches.
    func bootstrapSync(context: ModelContext) async {
        guard !token.isEmpty, dataOwnerEmail == Self.normalizedEmail(email) else { return }
        do {
            try deduplicateLocalGoals(context: context)
            let api = CloudAPI(baseURL: serverURL, token: token)
            let defaults = UserDefaults.standard
            let needsMigration = defaults.integer(forKey: "cloud.syncPayloadVersion") < Self.automaticSyncVersion
            if needsMigration
                || defaults.bool(forKey: Self.pendingChangesKey)
                || defaults.bool(forKey: Self.pendingOperatingLoopChangesKey) {
                _ = await sync(context: context)
            } else {
                isSynchronizing = true
                isRefreshing = true
                defer {
                    isRefreshing = false
                    isSynchronizing = false
                }
                let counts = try await pullNewRecords(context: context, api: api)
                lastServerRefresh = Date()
                status = "已连接云端：\(counts.tasks) 个任务、\(counts.goals) 个目标"
            }
        } catch {
            status = "连接成功，自动同步失败：\(error.localizedDescription)"
        }
    }

    func refreshFromServer(context: ModelContext, force: Bool = false) async {
        guard isLoggedIn, !isSynchronizing else { return }
        guard force || Date().timeIntervalSince(lastServerRefresh) >= 2 else { return }
        if force { setRefreshFeedback(.refreshing) }
        isSynchronizing = true
        isRefreshing = true
        defer {
            isRefreshing = false
            isSynchronizing = false
        }
        do {
            let api = CloudAPI(baseURL: serverURL, token: token)
            let counts = try await pullNewRecords(context: context, api: api)
            lastServerRefresh = Date()
            status = "线上数据已更新：\(counts.tasks) 个任务、\(counts.goals) 个目标"
            if force { setRefreshFeedback(.succeeded, resetAfter: 2) }
        } catch {
            status = "线上刷新失败，将自动重试：\(error.localizedDescription)"
            if force { setRefreshFeedback(.failed, resetAfter: 2) }
        }
    }

    private func setRefreshFeedback(
        _ feedback: RefreshFeedback,
        resetAfter delay: TimeInterval? = nil
    ) {
        refreshFeedbackResetTask?.cancel()
        refreshFeedback = feedback
        guard let delay else { return }
        refreshFeedbackResetTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.refreshFeedback = .idle
        }
    }

    private func deduplicateLocalGoals(context: ModelContext) throws {
        let goals = try context.fetch(FetchDescriptor<Goal>(sortBy: [SortDescriptor(\Goal.createdAt)]))
        var survivors: [String: Goal] = [:]
        for goal in goals {
            let key = goalContentKey(goal)
            if let survivor = survivors[key] {
                for task in goal.tasks ?? [] { task.goal = survivor }
                context.delete(goal)
            } else {
                survivors[key] = goal
            }
        }
        try context.save()
    }

    private func goalContentKey(_ goal: Goal) -> String {
        [goal.title, goal.detail, goal.statusRaw, goal.colorTag, goal.horizonRaw, String(goal.order)]
            .joined(separator: "\u{1f}")
    }

    private func goalContentKey(_ goal: GoalPayload) -> String {
        [goal.title, goal.detail, goal.status, goal.colorTag, goal.horizon, String(goal.order)]
            .joined(separator: "\u{1f}")
    }

    private func pullNewRecords(context: ModelContext, api: CloudAPI) async throws -> CloudRecordCounts {
        let goals = try context.fetch(FetchDescriptor<Goal>())
        let hypotheses = try context.fetch(FetchDescriptor<Hypothesis>())
        let projects = try context.fetch(FetchDescriptor<ValidationProject>())
        let projectUpdates = try context.fetch(FetchDescriptor<ProjectUpdate>())
        let tasks = try context.fetch(FetchDescriptor<TaskItem>())
        let sessions = try context.fetch(FetchDescriptor<FocusSession>())
        let dailyReviews = try context.fetch(FetchDescriptor<DailyReview>())
        let weekNotes = try context.fetch(FetchDescriptor<WeekNote>())
        let events = try context.fetch(FetchDescriptor<AppEvent>())
        let cloudGoals: [GoalPayload] = try await api.request("/goals", as: [GoalPayload].self)
        var cloudHypotheses: [HypothesisPayload] = []
        var cloudProjects: [ValidationProjectPayload] = []
        var cloudProjectUpdates: [ProjectUpdatePayload] = []
        var supportsOperatingLoop = true
        do {
            cloudHypotheses = try await api.request("/hypotheses", as: [HypothesisPayload].self)
            cloudProjects = try await api.request("/projects", as: [ValidationProjectPayload].self)
            cloudProjectUpdates = try await api.request("/project-updates", as: [ProjectUpdatePayload].self)
        } catch CloudAPIError.server(status: 404, detail: _) {
            supportsOperatingLoop = false
        }
        let cloudTasks: [TaskPayload] = try await api.request("/tasks", as: [TaskPayload].self)
        let cloudSessions: [FocusSessionPayload] = try await api.request("/sessions", as: [FocusSessionPayload].self)
        let cloudDailyReviews: [DailyReviewPayload] = try await api.request("/reviews/daily", as: [DailyReviewPayload].self)
        let cloudWeekNotes: [WeekNotePayload] = try await api.request("/reviews/week", as: [WeekNotePayload].self)
        let cloudEvents: [AppEventPayload] = try await api.request("/events", as: [AppEventPayload].self)
        merge(
            cloudGoals: cloudGoals, cloudHypotheses: cloudHypotheses,
            cloudProjects: cloudProjects, cloudProjectUpdates: cloudProjectUpdates,
            cloudTasks: cloudTasks, cloudSessions: cloudSessions,
            cloudDailyReviews: cloudDailyReviews, cloudWeekNotes: cloudWeekNotes, cloudEvents: cloudEvents,
            goals: goals, hypotheses: hypotheses, projects: projects, projectUpdates: projectUpdates,
            tasks: tasks, sessions: sessions, dailyReviews: dailyReviews,
            weekNotes: weekNotes, events: events, context: context,
            supportsOperatingLoop: supportsOperatingLoop
        )
        if context.hasChanges { try saveWithoutScheduling(context) }
        return CloudRecordCounts(
            goals: cloudGoals.count,
            hypotheses: cloudHypotheses.count,
            projects: cloudProjects.count,
            projectUpdates: cloudProjectUpdates.count,
            tasks: cloudTasks.count,
            sessions: cloudSessions.count,
            dailyReviews: cloudDailyReviews.count,
            weekNotes: cloudWeekNotes.count,
            events: cloudEvents.count,
            supportsOperatingLoop: supportsOperatingLoop
        )
    }

    // MARK: - Incremental push

    private struct FingerprintCache: Codable {
        var createdAt: Date
        var digests: [String: String]
    }

    private static var fingerprintCacheURL: URL? {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(fingerprintCacheFileName)
    }

    private func loadFingerprintsIfNeeded() {
        guard !fingerprintsLoaded else { return }
        fingerprintsLoaded = true
        guard let url = Self.fingerprintCacheURL,
              let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(FingerprintCache.self, from: data),
              Date().timeIntervalSince(cache.createdAt) < Self.fingerprintCacheLifetime else { return }
        syncedFingerprints = cache.digests
    }

    private func persistFingerprints() {
        guard let url = Self.fingerprintCacheURL else { return }
        let cache = FingerprintCache(createdAt: fingerprintCacheStamp, digests: syncedFingerprints)
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func resetFingerprints() {
        syncedFingerprints = [:]
        fingerprintsLoaded = true
        fingerprintCacheStamp = .now
        if let url = Self.fingerprintCacheURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func fingerprint(_ payload: some Encodable) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(payload) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Upload a record only when its payload differs from the copy the server
    /// last accepted. A full push is one request per record (~1000 of them);
    /// in steady state this collapses to nothing.
    @discardableResult
    private func pushIfChanged<Payload: Codable>(
        _ payload: Payload, key: String, path: String,
        method: String = "POST", api: CloudAPI
    ) async throws -> Payload? {
        let digest = fingerprint(payload)
        if let digest, syncedFingerprints[key] == digest { return nil }
        let response: Payload = try await api.request(
            path, method: method, body: payload, as: Payload.self
        )
        if let digest { syncedFingerprints[key] = digest }
        return response
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return false
    }

    private func saveWithoutScheduling(_ context: ModelContext) throws {
        ignoreSaveNotifications = true
        defer { ignoreSaveNotifications = false }
        try context.save()
    }

    func deleteTask(_ task: TaskItem, context: ModelContext) {
        queueDelete(task.id.uuidString, key: Self.pendingTaskDeletesKey)
        context.delete(task)
        markPending()
        scheduleAutomaticSync(context: context)
    }

    func deleteGoal(_ goal: Goal, context: ModelContext) {
        queueDelete(goal.id.uuidString, key: Self.pendingGoalDeletesKey)
        context.delete(goal)
        markPending()
        scheduleAutomaticSync(context: context)
    }

    func deleteProject(_ project: ValidationProject, context: ModelContext) {
        queueDelete(project.id.uuidString, key: Self.pendingProjectDeletesKey)
        project.detachTasksForDeletion()
        context.delete(project)
        markPending()
        scheduleAutomaticSync(context: context)
    }

    private func queueDelete(_ id: String, key: String) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        ids.insert(id)
        UserDefaults.standard.set(Array(ids), forKey: key)
    }

    private func flushPendingDeletes(api: CloudAPI) async throws {
        try await flushDeletes(key: Self.pendingTaskDeletesKey, path: "/tasks", api: api)
        try await flushDeletes(key: Self.pendingProjectDeletesKey, path: "/projects", api: api)
        try await flushDeletes(key: Self.pendingGoalDeletesKey, path: "/goals", api: api)
    }

    private func flushDeletes(key: String, path: String, api: CloudAPI) async throws {
        var remaining = UserDefaults.standard.stringArray(forKey: key) ?? []
        for id in remaining {
            do {
                let _: EmptyResponse = try await api.request("\(path)/\(id)", method: "DELETE", as: EmptyResponse.self)
                remaining.removeAll { $0 == id }
                UserDefaults.standard.set(remaining, forKey: key)
            } catch CloudAPIError.server(status: 404, detail: _) {
                remaining.removeAll { $0 == id }
                UserDefaults.standard.set(remaining, forKey: key)
            }
        }
    }

    func createAgentToken() async {
        guard !token.isEmpty else { agentStatus = "请先登录"; return }
        do {
            let api = CloudAPI(baseURL: serverURL, token: token)
            let result: APITokenResponse = try await api.request(
                "/auth/tokens",
                method: "POST",
                body: APITokenRequest(name: "Turtle MCP"),
                as: APITokenResponse.self
            )
            generatedAPIToken = result.token
            agentStatus = "访问令牌已生成。请妥善保存，连接时作为 Bearer Token 使用。"
        } catch {
            agentStatus = "生成失败：\(error.localizedDescription)"
        }
    }

    var mcpURL: String {
        serverURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/mcp/"
    }

    func copyAgentConnection() {
        guard !generatedAPIToken.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            "MCP URL: \(mcpURL)\nAuthorization: Bearer \(generatedAPIToken)",
            forType: .string
        )
        agentStatus = "MCP 地址和访问令牌已复制"
    }

    func logout() {
        resetFingerprints()
        token = ""
        email = ""
        password = ""
        generatedAPIToken = ""
        agentStatus = ""
        UserDefaults.standard.removeObject(forKey: "cloud.token")
        UserDefaults.standard.removeObject(forKey: "cloud.email")
        status = "已退出登录"
    }

    private func claimLocalData(for email: String) {
        guard dataOwnerEmail.isEmpty else { return }
        dataOwnerEmail = email
        UserDefaults.standard.set(email, forKey: "cloud.dataOwnerEmail")
    }

    private static func normalizedEmail(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func merge(
        cloudGoals: [GoalPayload], cloudHypotheses: [HypothesisPayload],
        cloudProjects: [ValidationProjectPayload], cloudProjectUpdates: [ProjectUpdatePayload],
        cloudTasks: [TaskPayload], cloudSessions: [FocusSessionPayload],
        cloudDailyReviews: [DailyReviewPayload], cloudWeekNotes: [WeekNotePayload], cloudEvents: [AppEventPayload],
        goals: [Goal], hypotheses: [Hypothesis], projects: [ValidationProject],
        projectUpdates: [ProjectUpdate], tasks: [TaskItem], sessions: [FocusSession],
        dailyReviews: [DailyReview], weekNotes: [WeekNote], events: [AppEvent],
        context: ModelContext, supportsOperatingLoop: Bool
    ) {
        var goalMap = Dictionary(uniqueKeysWithValues: goals.map { (CloudID.key($0.id.uuidString), $0) })
        var goalContentMap: [String: Goal] = [:]
        for goal in goals where goalContentMap[goalContentKey(goal)] == nil {
            goalContentMap[goalContentKey(goal)] = goal
        }
        for remote in cloudGoals {
            let remoteKey = CloudID.key(remote.id)
            let goal: Goal
            if let existing = goalMap[remoteKey] ?? goalContentMap[goalContentKey(remote)] {
                goal = existing
            } else {
                goal = Goal()
                context.insert(goal)
            }
            if let id = CloudID.uuid(remote.id) { goal.id = id }
            goal.title = remote.title; goal.detail = remote.detail; goal.order = remote.order
            goal.statusRaw = remote.status; goal.colorTag = remote.colorTag; goal.horizonRaw = remote.horizon
            goal.targetDate = remote.targetDate.flatMap(Self.dayFormatter.date)
            if let createdAt = CloudDateFormatters.parseISO8601(remote.createdAt) { goal.createdAt = createdAt }
            goalMap[remoteKey] = goal
            goalContentMap[goalContentKey(remote)] = goal
        }

        var hypothesisMap = Dictionary(uniqueKeysWithValues: hypotheses.map { (CloudID.key($0.id.uuidString), $0) })
        for remote in cloudHypotheses {
            let remoteKey = CloudID.key(remote.id)
            let hypothesis = hypothesisMap[remoteKey] ?? Hypothesis()
            if let id = CloudID.uuid(remote.id) { hypothesis.id = id }
            hypothesis.title = remote.title
            hypothesis.bottleneck = remote.bottleneck
            hypothesis.rationale = remote.rationale
            hypothesis.successCriteria = remote.successCriteria
            hypothesis.statusRaw = remote.status
            hypothesis.isCurrentFocus = remote.isCurrentFocus
            hypothesis.order = remote.order
            if let createdAt = CloudDateFormatters.parseISO8601(remote.createdAt) {
                hypothesis.createdAt = createdAt
            }
            if hypothesisMap[remoteKey] == nil { context.insert(hypothesis) }
            hypothesisMap[remoteKey] = hypothesis
        }
        for remote in cloudHypotheses {
            hypothesisMap[CloudID.key(remote.id)]?.goal =
                goalMap[CloudID.key(remote.goalID)]
        }

        var projectMap = Dictionary(uniqueKeysWithValues: projects.map { (CloudID.key($0.id.uuidString), $0) })
        for remote in cloudProjects {
            let remoteKey = CloudID.key(remote.id)
            let project = projectMap[remoteKey] ?? ValidationProject()
            if let id = CloudID.uuid(remote.id) { project.id = id }
            project.title = remote.title
            project.question = remote.question
            project.successCriteria = remote.successCriteria
            project.statusRaw = remote.status
            project.startDate = Self.dayFormatter.date(from: remote.startDate) ?? project.startDate
            project.decisionDate = remote.decisionDate.flatMap(Self.dayFormatter.date)
            project.order = remote.order
            if let createdAt = CloudDateFormatters.parseISO8601(remote.createdAt) {
                project.createdAt = createdAt
            }
            if projectMap[remoteKey] == nil { context.insert(project) }
            projectMap[remoteKey] = project
        }
        for remote in cloudProjects {
            projectMap[CloudID.key(remote.id)]?.hypothesis =
                hypothesisMap[CloudID.key(remote.hypothesisID)]
        }

        var projectUpdateMap = Dictionary(
            uniqueKeysWithValues: projectUpdates.map { (CloudID.key($0.id.uuidString), $0) }
        )
        for remote in cloudProjectUpdates {
            let remoteKey = CloudID.key(remote.id)
            let update = projectUpdateMap[remoteKey] ?? ProjectUpdate()
            if let id = CloudID.uuid(remote.id) { update.id = id }
            update.observation = remote.observation
            update.conclusion = remote.conclusion
            update.nextMove = remote.nextMove
            if let createdAt = CloudDateFormatters.parseISO8601(remote.createdAt) {
                update.createdAt = createdAt
            }
            update.project = projectMap[CloudID.key(remote.projectID)]
            if projectUpdateMap[remoteKey] == nil { context.insert(update) }
            projectUpdateMap[remoteKey] = update
        }

        var taskMap = Dictionary(uniqueKeysWithValues: tasks.map { (CloudID.key($0.id.uuidString), $0) })
        for remote in cloudTasks {
            let remoteKey = CloudID.key(remote.id)
            let task = taskMap[remoteKey] ?? TaskItem()
            if let id = CloudID.uuid(remote.id) { task.id = id }
            task.note = remote.note; task.deliverable = remote.deliverable; task.isDone = remote.isDone
            task.isAbandoned = remote.isAbandoned; task.priorityRaw = remote.priority; task.estimatedMinutes = remote.estimatedMinutes
            task.title = remote.title; task.order = remote.order; task.timeSlotRaw = remote.timeSlot
            task.plannedDate = remote.plannedDate.flatMap(Self.dayFormatter.date)
            task.completedAt = remote.completedAt.flatMap(CloudDateFormatters.parseISO8601)
            task.abandonedAt = remote.abandonedAt.flatMap(CloudDateFormatters.parseISO8601)
            task.isParked = remote.isParked
            task.parkedAt = remote.parkedAt.flatMap(CloudDateFormatters.parseISO8601)
            task.resumeNote = remote.resumeNote
            if let createdAt = CloudDateFormatters.parseISO8601(remote.createdAt) { task.createdAt = createdAt }
            if taskMap[remoteKey] == nil { context.insert(task) }
            taskMap[remoteKey] = task
        }
        for remote in cloudTasks {
            guard let task = taskMap[CloudID.key(remote.id)] else { continue }
            if supportsOperatingLoop {
                task.project = remote.projectID.flatMap { projectMap[CloudID.key($0)] }
                task.goal = task.project?.hypothesis?.goal
            } else {
                task.goal = remote.goalID.flatMap { goalMap[CloudID.key($0)] }
            }
            task.parent = remote.parentID.flatMap { taskMap[CloudID.key($0)] }
        }

        var sessionMap = Dictionary(uniqueKeysWithValues: sessions.map { (CloudID.key($0.id.uuidString), $0) })
        for remote in cloudSessions {
            guard let id = CloudID.uuid(remote.id), let startedAt = CloudDateFormatters.parseISO8601(remote.startedAt) else { continue }
            let remoteKey = CloudID.key(remote.id)
            let session = sessionMap[remoteKey] ?? FocusSession(
                task: nil, kind: .focus, source: .pomodoro,
                startedAt: startedAt, plannedEndsAt: startedAt
            )
            session.id = id
            session.task = remote.taskID.flatMap { taskMap[CloudID.key($0)] }
            session.kindRaw = remote.kind; session.sourceRaw = remote.source
            session.startedAt = startedAt
            session.plannedEndsAt = remote.plannedEndsAt.flatMap(CloudDateFormatters.parseISO8601) ?? startedAt
            session.endedAt = remote.endedAt.flatMap(CloudDateFormatters.parseISO8601)
            session.wasCompleted = remote.wasCompleted
            if sessionMap[remoteKey] == nil { context.insert(session) }
            sessionMap[remoteKey] = session
        }

        for remote in cloudDailyReviews {
            guard let date = Self.dayFormatter.date(from: remote.date) else { continue }
            let review = dailyReviews.first { Self.dayFormatter.string(from: $0.date) == remote.date }
                ?? DailyReview(date: date)
            if let id = remote.id.flatMap(UUID.init(uuidString:)) { review.id = id }
            review.reflection = remote.reflection; review.energy = remote.energy; review.mood = remote.mood
            if !dailyReviews.contains(where: { $0 === review }) { context.insert(review) }
        }

        for remote in cloudWeekNotes {
            guard let weekStart = Self.dayFormatter.date(from: remote.weekStart) else { continue }
            let note = weekNotes.first { Self.dayFormatter.string(from: $0.weekStart) == remote.weekStart }
                ?? WeekNote(weekStart: weekStart)
            if let id = remote.id.flatMap(UUID.init(uuidString:)) { note.id = id }
            note.intention = remote.intention; note.reflection = remote.reflection
            note.focusGoalIDs = remote.focusGoalIDs.compactMap(CloudID.uuid)
            if !weekNotes.contains(where: { $0 === note }) { context.insert(note) }
        }

        var eventMap = Dictionary(uniqueKeysWithValues: events.map { (CloudID.key($0.id.uuidString), $0) })
        for remote in cloudEvents {
            let remoteKey = CloudID.key(remote.id)
            let event = eventMap[remoteKey] ?? AppEvent(type: .other)
            if let id = CloudID.uuid(remote.id) { event.id = id }
            if let timestamp = CloudDateFormatters.parseISO8601(remote.timestamp) { event.timestamp = timestamp }
            event.typeRaw = remote.type; event.payload = remote.payload
            event.taskID = remote.taskID.flatMap(CloudID.uuid)
            event.goalID = remote.goalID.flatMap(CloudID.uuid)
            if eventMap[remoteKey] == nil { context.insert(event) }
            eventMap[remoteKey] = event
        }
    }
    private static let dayFormatter: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
}

private struct CloudRecordCounts {
    let goals, hypotheses, projects, projectUpdates, tasks, sessions, dailyReviews, weekNotes, events: Int
    let supportsOperatingLoop: Bool
    var total: Int {
        goals + hypotheses + projects + projectUpdates + tasks + sessions + dailyReviews + weekNotes + events
    }
}

private enum CloudID {
    static func key(_ value: String) -> String {
        value.lowercased().replacingOccurrences(of: "-", with: "")
    }

    static func uuid(_ value: String) -> UUID? {
        let compact = key(value)
        guard compact.count == 32 else { return UUID(uuidString: value) }
        let parts = [8, 4, 4, 4, 12]
        var index = compact.startIndex
        var result: [Substring] = []
        for length in parts {
            let end = compact.index(index, offsetBy: length)
            result.append(compact[index..<end])
            index = end
        }
        return UUID(uuidString: result.joined(separator: "-"))
    }
}

struct CloudSyncView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: CloudSyncStore
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal)
            .padding(.top, 12)

            Form {
            if store.isLoggedIn {
                Section("账号") {
                    LabeledContent("已登录") { Text(store.email) }
                    LabeledContent("数据服务") { Text("线上服务") }
                }

                Section("数据同步") {
                    Text("任务、目标、复盘和专注记录会自动写入线上服务；网络中断时先保存在本机，恢复后自动重试。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("立即刷新") {
                        Task { await store.refreshFromServer(context: context, force: true) }
                    }
                    Text(store.status).font(.caption).foregroundStyle(.secondary)
                }

                Section("AI 助手 / MCP") {
                    LabeledContent("服务地址") {
                        Text(store.mcpURL)
                            .textSelection(.enabled)
                    }
                    Text("在另一台电脑上连接 Turtle MCP 时，需要服务地址和单独的访问令牌。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("生成访问令牌") {
                        Task { await store.createAgentToken() }
                    }
                    if !store.generatedAPIToken.isEmpty {
                        Text(store.generatedAPIToken)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .lineLimit(3)
                        Button("复制连接信息") { store.copyAgentConnection() }
                    }
                    if !store.agentStatus.isEmpty {
                        Text(store.agentStatus)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if store.serverURL.lowercased().hasPrefix("http://") {
                        Label("当前为 HTTP，仅建议个人联调使用。", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                Section {
                    Button("退出登录", role: .destructive) { store.logout() }
                }
            } else {
                Section("登录或创建账号") {
                    Text("登录后，你的任务和目标才会同步到自己的账号。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField(
                        "服务器地址",
                        text: $store.serverURL,
                        prompt: Text("https://your-turtle-server")
                    )
                    Text("填写你自己部署的 Turtle 后端地址（部署方式见 turtle-backend/README.md）。切换服务器后需要重新登录。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("邮箱", text: $store.email)
                    SecureField("密码", text: $store.password)
                    HStack {
                        Button("登录") { Task { await store.login(register: false, context: context) } }
                        Button("注册并登录") { Task { await store.login(register: true, context: context) } }
                    }
                    .disabled(store.serverURL.isEmpty || store.email.isEmpty || store.password.isEmpty)
                    Text(store.status).font(.caption).foregroundStyle(.secondary)
                }
            }
            }
            .formStyle(.grouped)
        }
        .frame(width: 420, height: 520)
    }
}

private struct Credentials: Codable { let email: String; let password: String }
private struct AccountResponse: Codable { let id, email: String }
private struct TokenResponse: Codable { let accessToken: String; enum CodingKeys: String, CodingKey { case accessToken = "access_token" } }
private struct APITokenRequest: Codable { let name: String }
private struct APITokenResponse: Codable { let token, name: String }
private struct EmptyResponse: Codable {}
private struct GoalPayload: Codable {
    let id, title, detail, status, colorTag, horizon: String
    let order: Int
    let targetDate: String?
    let createdAt: String
    enum CodingKeys: String, CodingKey {
        case id, title, detail, status, order, horizon
        case colorTag = "color_tag"
        case targetDate = "target_date"
        case createdAt = "created_at"
    }
    init(_ g: Goal) {
        id = g.id.uuidString; title = g.title; detail = g.detail; status = g.statusRaw
        colorTag = g.colorTag; horizon = g.horizonRaw; order = g.order
        targetDate = g.targetDate.map { CloudDateFormatters.day.string(from: $0) }
        createdAt = CloudDateFormatters.iso8601.string(from: g.createdAt)
    }
}
private struct HypothesisPayload: Codable {
    let id, title, bottleneck, rationale, successCriteria, status, goalID, createdAt: String
    let isCurrentFocus: Bool
    let order: Int

    enum CodingKeys: String, CodingKey {
        case id, title, bottleneck, rationale, status, order
        case successCriteria = "success_criteria"
        case isCurrentFocus = "is_current_focus"
        case goalID = "goal_id"
        case createdAt = "created_at"
    }

    init(_ hypothesis: Hypothesis) {
        id = hypothesis.id.uuidString
        title = hypothesis.title
        bottleneck = hypothesis.bottleneck
        rationale = hypothesis.rationale
        successCriteria = hypothesis.successCriteria
        status = hypothesis.statusRaw
        isCurrentFocus = hypothesis.isCurrentFocus
        goalID = hypothesis.goal?.id.uuidString ?? ""
        order = hypothesis.order
        createdAt = CloudDateFormatters.iso8601.string(from: hypothesis.createdAt)
    }
}
private struct ValidationProjectPayload: Codable {
    let id, title, question, successCriteria, status: String
    let startDate: String
    let decisionDate: String?
    let hypothesisID, createdAt: String
    let order: Int

    enum CodingKeys: String, CodingKey {
        case id, title, question, status, order
        case successCriteria = "success_criteria"
        case startDate = "start_date"
        case decisionDate = "decision_date"
        case hypothesisID = "hypothesis_id"
        case createdAt = "created_at"
    }

    init(_ project: ValidationProject) {
        id = project.id.uuidString
        title = project.title
        question = project.question
        successCriteria = project.successCriteria
        status = project.statusRaw
        startDate = CloudDateFormatters.day.string(from: project.startDate)
        decisionDate = project.decisionDate.map { CloudDateFormatters.day.string(from: $0) }
        hypothesisID = project.hypothesis?.id.uuidString ?? ""
        order = project.order
        createdAt = CloudDateFormatters.iso8601.string(from: project.createdAt)
    }
}
private struct ProjectUpdatePayload: Codable {
    let id, observation, conclusion, nextMove, createdAt, projectID: String

    enum CodingKeys: String, CodingKey {
        case id, observation, conclusion
        case nextMove = "next_move"
        case createdAt = "created_at"
        case projectID = "project_id"
    }

    init(_ update: ProjectUpdate) {
        id = update.id.uuidString
        observation = update.observation
        conclusion = update.conclusion
        nextMove = update.nextMove
        createdAt = CloudDateFormatters.iso8601.string(from: update.createdAt)
        projectID = update.project?.id.uuidString ?? ""
    }
}
struct TaskPayload: Codable {
    let id, title, note, deliverable, resumeNote: String
    let isDone, isAbandoned, isParked: Bool
    let plannedDate: String?
    let timeSlot: String
    let priority, estimatedMinutes, order: Int
    let goalID, parentID, projectID: String?
    let completedAt, abandonedAt, parkedAt: String?
    let createdAt: String
    enum CodingKeys: String, CodingKey {
        case id, title, note, deliverable, priority, order
        case isDone = "is_done"; case isAbandoned = "is_abandoned"; case isParked = "is_parked"
        case plannedDate = "planned_date"; case timeSlot = "time_slot"
        case estimatedMinutes = "estimated_minutes"; case goalID = "goal_id"; case parentID = "parent_id"
        case projectID = "project_id"
        case completedAt = "completed_at"; case abandonedAt = "abandoned_at"; case parkedAt = "parked_at"
        case resumeNote = "resume_note"; case createdAt = "created_at"
    }
    init(_ t: TaskItem) {
        id = t.id.uuidString; title = t.title; note = t.note; deliverable = t.deliverable
        isDone = t.isDone; isAbandoned = t.isAbandoned; isParked = t.isParked
        plannedDate = t.plannedDate.map { Self.dayFormatter.string(from: $0) }
        timeSlot = t.timeSlotRaw; priority = t.priorityRaw; estimatedMinutes = t.estimatedMinutes; order = t.order
        goalID = t.goal?.id.uuidString; parentID = t.parent?.id.uuidString
        projectID = t.project?.id.uuidString
        completedAt = t.completedAt.map { CloudDateFormatters.iso8601.string(from: $0) }
        abandonedAt = t.abandonedAt.map { CloudDateFormatters.iso8601.string(from: $0) }
        parkedAt = t.parkedAt.map { CloudDateFormatters.iso8601.string(from: $0) }
        resumeNote = t.resumeNote; createdAt = CloudDateFormatters.iso8601.string(from: t.createdAt)
    }

    /// Goal and project links are authoritative in the new client. Encode
    /// explicit nulls when a task moves back to "待归类"; older clients omit
    /// these keys, so the server can still distinguish legacy partial updates.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(note, forKey: .note)
        try container.encode(deliverable, forKey: .deliverable)
        try container.encode(resumeNote, forKey: .resumeNote)
        try container.encode(isDone, forKey: .isDone)
        try container.encode(isAbandoned, forKey: .isAbandoned)
        try container.encode(isParked, forKey: .isParked)
        try container.encodeIfPresent(plannedDate, forKey: .plannedDate)
        try container.encode(timeSlot, forKey: .timeSlot)
        try container.encode(priority, forKey: .priority)
        try container.encode(estimatedMinutes, forKey: .estimatedMinutes)
        try container.encode(order, forKey: .order)
        try container.encode(goalID, forKey: .goalID)
        try container.encode(projectID, forKey: .projectID)
        try container.encodeIfPresent(parentID, forKey: .parentID)
        try container.encodeIfPresent(completedAt, forKey: .completedAt)
        try container.encodeIfPresent(abandonedAt, forKey: .abandonedAt)
        try container.encodeIfPresent(parkedAt, forKey: .parkedAt)
        try container.encode(createdAt, forKey: .createdAt)
    }

    private static let dayFormatter: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
}
private struct FocusSessionPayload: Codable {
    let id: String
    let taskID: String?
    let startedAt: String
    let endedAt, plannedEndsAt: String?
    let kind, source: String
    let wasCompleted: Bool

    enum CodingKeys: String, CodingKey {
        case id, kind, source
        case taskID = "task_id"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case plannedEndsAt = "planned_ends_at"
        case wasCompleted = "was_completed"
    }

    init(_ session: FocusSession) {
        id = session.id.uuidString
        taskID = session.task?.id.uuidString
        startedAt = CloudDateFormatters.iso8601.string(from: session.startedAt)
        endedAt = session.endedAt.map { CloudDateFormatters.iso8601.string(from: $0) }
        plannedEndsAt = CloudDateFormatters.iso8601.string(from: session.plannedEndsAt)
        kind = session.kindRaw; source = session.sourceRaw; wasCompleted = session.wasCompleted
    }
}
private struct DailyReviewPayload: Codable {
    let id: String?
    let date, reflection: String
    let energy, mood: Int

    init(_ review: DailyReview) {
        id = review.id.uuidString
        date = CloudDateFormatters.day.string(from: review.date)
        reflection = review.reflection; energy = review.energy; mood = review.mood
    }
}
private struct WeekNotePayload: Codable {
    let id: String?
    let weekStart, intention, reflection: String
    let focusGoalIDs: [String]

    enum CodingKeys: String, CodingKey {
        case id, intention, reflection
        case weekStart = "week_start"
        case focusGoalIDs = "focus_goal_ids"
    }

    init(_ note: WeekNote) {
        id = note.id.uuidString
        weekStart = CloudDateFormatters.day.string(from: note.weekStart)
        intention = note.intention; reflection = note.reflection
        focusGoalIDs = note.focusGoalIDs.map(\.uuidString)
    }
}
private struct AppEventPayload: Codable {
    let id, timestamp, type, payload: String
    let taskID, goalID: String?

    enum CodingKeys: String, CodingKey {
        case id, timestamp, type, payload
        case taskID = "task_id"
        case goalID = "goal_id"
    }

    init(_ event: AppEvent) {
        id = event.id.uuidString
        timestamp = CloudDateFormatters.iso8601.string(from: event.timestamp)
        type = event.typeRaw; payload = event.payload
        taskID = event.taskID?.uuidString; goalID = event.goalID?.uuidString
    }
}
private enum CloudDateFormatters {
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    static let iso8601 = ISO8601DateFormatter()
    private static let fractionalISO8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let serverNaive: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter
    }()

    static func parseISO8601(_ value: String) -> Date? {
        iso8601.date(from: value)
            ?? fractionalISO8601.date(from: value)
            ?? serverNaive.date(from: String(value.prefix(19)))
    }
}
private struct CloudAPI {
    let baseURL: String; let token: String?

    /// A dedicated session rather than `URLSession.shared`: these responses are
    /// never reusable, but the shared session was filing every one of them in
    /// the on-disk URL cache and keeping CFNetwork's sqlite cache writer busy.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 4
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration)
    }()

    static func normalizedBaseURL(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "/")))
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              url.host != nil else {
            throw CloudAPIError.invalidServerURL
        }
        return trimmed
    }

    func request<T: Decodable>(_ path: String, method: String = "GET", body: (any Encodable)? = nil, as: T.Type) async throws -> T {
        let normalized = try Self.normalizedBaseURL(baseURL)
        guard let url = URL(string: normalized + path) else { throw CloudAPIError.invalidServerURL }
        var request = URLRequest(url: url); request.httpMethod = method; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONEncoder().encode(body) }
        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudAPIError.invalidResponse }
        guard 200..<300 ~= http.statusCode else {
            let detail = (try? JSONDecoder().decode(APIErrorResponse.self, from: data).detail)
            throw CloudAPIError.server(status: http.statusCode, detail: detail)
        }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw CloudAPIError.invalidResponse
        }
    }
}

private struct APIErrorResponse: Decodable { let detail: String }

private enum CloudAPIError: LocalizedError {
    case invalidServerURL
    case invalidResponse
    case server(status: Int, detail: String?)

    var errorDescription: String? {
        switch self {
        case .invalidServerURL:
            return "服务器地址无效，请填写完整的 http:// 或 https:// 地址"
        case .invalidResponse:
            return "服务器返回了无法识别的数据"
        case let .server(status, detail):
            if let detail, !detail.isEmpty { return "\(detail)（HTTP \(status)）" }
            return "服务器请求失败（HTTP \(status)）"
        }
    }
}
