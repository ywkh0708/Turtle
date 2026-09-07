import Foundation
import SwiftUI
import SwiftData
import AppKit
import FocusCore

/// Bridges the pure `PomodoroEngine` to SwiftUI and persistence: drives a 0.5s
/// tick, records each focus/break stretch as a `FocusSession`, fires end-of-phase
/// notifications, and logs events.
@MainActor
@Observable
final class TimerController {
    private(set) var engine: PomodoroEngine
    private(set) var currentTask: TaskItem?
    /// Refreshed each tick so the countdown re-renders.
    private(set) var now: Date = .now
    /// True when a focus phase hit zero and is waiting for the user to choose
    /// break vs keep going — the session stays open and keeps accruing time.
    private(set) var awaitingDecision = false
    /// Bumped each time a fresh focus block starts — drives auto-Zen.
    private(set) var focusStartToken = 0
    /// A task held for a "clarify deliverable" prompt before it actually starts.
    private(set) var pendingStart: TaskItem?

    private let context: ModelContext
    private var activeSession: FocusSession?
    private var ticker: Timer?
    private var lastTickAt: Date?
    private var alertPanel: NSPanel?
    private let absenceObservers = ObserverTokens()

    init(context: ModelContext) {
        self.context = context
        self.engine = PomodoroEngine(settings: Self.loadSettings())
        observeUserAbsence()
    }


    // MARK: Derived for the UI

    var phase: PomodoroPhase { engine.phase }
    var isRunning: Bool { engine.isRunning }
    var isIdle: Bool {
        if case .idle = engine.runState { return true }
        return false
    }
    var remaining: TimeInterval { engine.remaining(at: now) }
    var progress: Double {
        let total = engine.currentDuration
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / total))
    }
    /// Seconds focused past the planned end while awaiting the break decision.
    var overtime: TimeInterval {
        guard awaitingDecision, let end = engine.endsAt else { return 0 }
        return max(0, now.timeIntervalSince(end))
    }
    var completedFocusToday: Int { engine.completedFocusSessions }

    // MARK: Controls

    /// Entry point for starting focus. If a top-level task has no deliverable
    /// yet, hold it for a quick "what will this produce?" prompt instead of
    /// starting. Subtasks can start directly; their title is already the action.
    func requestStart(task: TaskItem?) {
        if let task, task.parent == nil, task.deliverable.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pendingStart = task
        } else {
            start(task: task)
        }
    }

    func confirmPendingStart() {
        let task = pendingStart
        pendingStart = nil
        start(task: task)
    }

    func cancelPendingStart() { pendingStart = nil }

    func start(task: TaskItem?) {
        awaitingDecision = false
        dismissPhaseEndAlert()
        // Switching to an UNRELATED task parks the previous one. Switching within
        // the same family (parent↔subtask, siblings) is continuing the same work.
        if let prev = currentTask, activeSession != nil, !prev.isDone,
           prev.id != task?.id, !sameFamily(prev, task) {
            prev.isParked = true
            prev.parkedAt = Date()
            context.insert(AppEvent(type: .taskParked, taskID: prev.id))
        }
        if activeSession != nil { closeSession(at: .now, completed: false) }
        currentTask = task
        // Resuming a parked task un-parks it.
        if let task, task.isParked {
            task.isParked = false
            task.parkedAt = nil
            context.insert(AppEvent(type: .taskResumed, taskID: task.id))
        }
        let t = Date()
        engine.start(taskID: task?.id, at: t)
        openSession(at: t)
        startTicker()
        if engine.phase == .focus { focusStartToken += 1 }
    }

    /// Explicitly set the current task aside with a resume note ("续点").
    func park(resumeNote: String) {
        guard let task = currentTask else { return }
        let t = Date()
        awaitingDecision = false
        dismissPhaseEndAlert()
        closeSession(at: t, completed: false)
        task.isParked = true
        task.parkedAt = t
        task.resumeNote = resumeNote.trimmingCharacters(in: .whitespacesAndNewlines)
        context.insert(AppEvent(type: .taskParked, payload: task.resumeNote, taskID: task.id))
        engine.reset()
        stopTicker()
        now = t
        currentTask = nil
    }

    /// Same task family — parent↔subtask or siblings under one parent.
    private func sameFamily(_ a: TaskItem, _ b: TaskItem?) -> Bool {
        guard let b else { return false }
        if a.parent?.id == b.id || b.parent?.id == a.id { return true }
        if let pa = a.parent?.id, let pb = b.parent?.id { return pa == pb }
        return false
    }

    func toggle() { engine.isRunning ? pause() : resume() }

    /// Detach from a task that's about to be deleted so the UI never reads a
    /// dangling model object.
    func taskWillBeDeleted(_ task: TaskItem) {
        guard currentTask?.id == task.id else { return }
        reset()
        currentTask = nil
    }

    func pause() {
        guard !awaitingDecision else { return }
        let t = Date()
        engine.pause(at: t)
        closeSession(at: t, completed: false)
        stopTicker()
        now = t
    }

    func resume() {
        guard !awaitingDecision else { return }
        let t = Date()
        engine.resume(at: t)
        guard engine.isRunning else { return }
        openSession(at: t)
        startTicker()
    }

    func skip() {
        awaitingDecision = false
        dismissPhaseEndAlert()
        let t = Date()
        closeSession(at: t, completed: false)
        engine.advance(at: t, countsAsCompleted: false)
        handlePhaseChange(at: t)
    }

    func reset() {
        awaitingDecision = false
        dismissPhaseEndAlert()
        let t = Date()
        closeSession(at: t, completed: false)
        engine.reset()
        stopTicker()
        now = t
    }

    // MARK: Presence

    /// Stop the clock when the user is demonstrably away.
    ///
    /// The engine is wall-clock based (`running(endsAt:)`), so a countdown keeps
    /// draining for as long as the process is alive. Only a *full system* sleep
    /// suspends our timer, and that is all `tick`'s gap detector can notice.
    /// Display sleep, a locked screen and fast user switching all leave the app
    /// running at full speed — so an untouched Mac kept racking up focus time.
    private func observeUserAbsence() {
        let workspace = NSWorkspace.shared.notificationCenter
        let sources: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.screensDidSleepNotification),
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")),
        ]
        for (center, name) in sources {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.suspendForAbsence(at: Date()) }
            }
            absenceObservers.tokens.append((center, token))
        }
    }

    /// Freeze the timer at `t` and close the open session, so time spent away
    /// never lands in the record. Resuming stays manual: the Mac waking up is
    /// not the same as the user returning to the task.
    private func suspendForAbsence(at t: Date) {
        guard engine.isRunning else { return }
        awaitingDecision = false
        dismissPhaseEndAlert()
        engine.pause(at: t)
        closeSession(at: t, completed: false)
        stopTicker()
        now = t
    }

    // MARK: Ticking

    private func startTicker() {
        stopTicker()
        now = .now
        lastTickAt = now
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
        lastTickAt = nil
    }

    private func tick() {
        let tickTime = Date()
        if engine.isRunning, let lastTickAt, tickTime.timeIntervalSince(lastTickAt) > 60 {
            // Backstop for a suspension we were never notified about: rewind to
            // the last moment we actually observed.
            suspendForAbsence(at: lastTickAt)
            now = tickTime
            return
        }
        lastTickAt = tickTime
        now = tickTime
        guard engine.isRunning, engine.isElapsed(at: now) else { return }
        if engine.phase == .focus {
            // Focus time's up: don't auto-advance. Wait for the user's choice
            // while the session stays open and keeps accruing real focus time.
            if !awaitingDecision {
                awaitingDecision = true
                alertPhaseEnd()
            }
            return
        }
        let end = engine.endsAt ?? now
        closeSession(at: end, completed: true)
        engine.advance(at: end, countsAsCompleted: true)
        handlePhaseChange(at: end)
    }

    private func alertPhaseEnd() {
        NSSound.beep()
        NSApp?.requestUserAttention(.criticalRequest)
        presentPhaseEndAlert()
    }

    private func presentPhaseEndAlert() {
        if alertPanel == nil {
            let host = NSHostingController(rootView: PhaseEndAlertView().environment(self))
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
                styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.contentViewController = host
            panel.setContentSize(host.view.fittingSize)
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.isMovableByWindowBackground = true
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.standardWindowButton(.closeButton)?.isHidden = true
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            alertPanel = panel
        }
        if let panel = alertPanel, let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.midY - size.height / 2 + 60
            ))
            panel.orderFrontRegardless()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func dismissPhaseEndAlert() {
        alertPanel?.orderOut(nil)
    }

    /// User chose to rest — finalize the focus block (incl. overtime) and start the break.
    func takeBreak() {
        guard awaitingDecision else { return }
        awaitingDecision = false
        dismissPhaseEndAlert()
        let t = Date()
        closeSession(at: t, completed: true)
        engine.advance(at: t, countsAsCompleted: true)
        if !engine.isRunning { engine.start(at: t) }
        openSession(at: t)
        startTicker()
    }

    /// User chose to keep going — record the finished block (incl. overtime) and
    /// start a fresh focus block on the same task.
    func keepFocusing() {
        guard awaitingDecision else { return }
        awaitingDecision = false
        dismissPhaseEndAlert()
        let t = Date()
        closeSession(at: t, completed: true)
        engine.reset()
        engine.start(at: t)
        openSession(at: t)
        startTicker()
        focusStartToken += 1
    }

    private func handlePhaseChange(at t: Date) {
        if engine.isRunning {
            openSession(at: t)   // a phase auto-started
            startTicker()
        } else {
            stopTicker()
            now = t
        }
    }

    // MARK: Session persistence

    private func openSession(at t: Date) {
        let kind = SessionKind(engine.phase)
        let session = FocusSession(
            task: engine.phase == .focus ? currentTask : nil,
            kind: kind,
            source: .pomodoro,
            startedAt: t,
            plannedEndsAt: t.addingTimeInterval(engine.currentDuration)
        )
        context.insert(session)
        context.insert(AppEvent(type: .sessionStarted, payload: kind.rawValue, taskID: session.task?.id))
        activeSession = session
        scheduleNotification()
    }

    private func closeSession(at t: Date, completed: Bool) {
        NotificationManager.shared.cancelPhaseEnd()
        guard let session = activeSession else { return }
        session.endedAt = t
        session.wasCompleted = completed
        context.insert(AppEvent(
            type: completed ? .sessionCompleted : .sessionAborted,
            payload: session.kindRaw,
            taskID: session.task?.id
        ))
        activeSession = nil
    }

    private func scheduleNotification() {
        guard let end = engine.endsAt else { return }
        let title: String
        let body: String
        switch engine.phase {
        case .focus:
            title = "专注结束 🍅"
            body = currentTask.map { "「\($0.title)」告一段落,休息一下" } ?? "休息一下吧"
        case .shortBreak, .longBreak:
            title = "休息结束 ☕️"
            body = "回来继续专注"
        }
        NotificationManager.shared.schedulePhaseEnd(at: end, title: title, body: body)
    }

    // MARK: Settings (persisted to UserDefaults)

    var settings: PomodoroSettings { engine.settings }

    func saveSettings(_ newSettings: PomodoroSettings) {
        engine.updateSettings(newSettings)
        if isIdle { now = .now } // refresh displayed duration
        let d = UserDefaults.standard
        d.set(newSettings.focusDuration / 60, forKey: Keys.focus)
        d.set(newSettings.shortBreakDuration / 60, forKey: Keys.short)
        d.set(newSettings.longBreakDuration / 60, forKey: Keys.long)
        d.set(newSettings.longBreakInterval, forKey: Keys.every)
        d.set(newSettings.autoStartBreaks, forKey: Keys.autoBreaks)
        d.set(newSettings.autoStartFocus, forKey: Keys.autoFocus)
    }

    private enum Keys {
        static let focus = "pomodoro.focusMin"
        static let short = "pomodoro.shortMin"
        static let long = "pomodoro.longMin"
        static let every = "pomodoro.longEvery"
        static let autoBreaks = "pomodoro.autoBreaks"
        static let autoFocus = "pomodoro.autoFocus"
    }

    private static func loadSettings() -> PomodoroSettings {
        let d = UserDefaults.standard
        guard d.object(forKey: Keys.focus) != nil else { return .init() }
        return PomodoroSettings(
            focusDuration: d.double(forKey: Keys.focus) * 60,
            shortBreakDuration: d.double(forKey: Keys.short) * 60,
            longBreakDuration: d.double(forKey: Keys.long) * 60,
            longBreakInterval: d.integer(forKey: Keys.every),
            autoStartBreaks: d.bool(forKey: Keys.autoBreaks),
            autoStartFocus: d.bool(forKey: Keys.autoFocus)
        )
    }
}

/// Owns the notification tokens so they are unregistered when the controller
/// goes away — `TimerController.deinit` is nonisolated and cannot touch
/// main-actor state, but this box can clean up on its own.
private final class ObserverTokens {
    var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    deinit { for (center, token) in tokens { center.removeObserver(token) } }
}

extension SessionKind {
    init(_ phase: PomodoroPhase) {
        switch phase {
        case .focus: self = .focus
        case .shortBreak: self = .shortBreak
        case .longBreak: self = .longBreak
        }
    }
}
