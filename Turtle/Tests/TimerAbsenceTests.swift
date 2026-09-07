import XCTest
import SwiftData
import AppKit
@testable import Turtle

/// The engine counts down against an absolute end date, so wall-clock time keeps
/// draining for as long as the process lives. Only a *full system* sleep
/// suspends the app's timer; display sleep and a locked screen do not. These
/// tests pin the behaviour that used to let an untouched Mac keep "focusing".
@MainActor
final class TimerAbsenceTests: XCTestCase {
    /// Held for the lifetime of the test: a `ModelContext` does not keep its
    /// container alive, and every SwiftData call traps once it is gone.
    private var container: ModelContainer?

    override func tearDown() {
        container = nil
        super.tearDown()
    }

    private func makeController() throws -> (TimerController, ModelContext) {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Goal.self, Hypothesis.self, ValidationProject.self, ProjectUpdate.self,
            TaskItem.self, FocusSession.self, DailyReview.self, AppEvent.self, WeekNote.self,
            configurations: configuration
        )
        self.container = container
        return (TimerController(context: container.mainContext), container.mainContext)
    }

    /// Observers are delivered on the main queue, which may or may not run them
    /// inline depending on the posting thread — so poll rather than assume.
    private func waitUntil(
        _ condition: () -> Bool, timeout: TimeInterval = 2
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return condition()
    }

    private func assertSuspendsFocus(
        on name: Notification.Name, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let (timer, context) = try makeController()
        timer.start(task: nil)
        XCTAssertTrue(timer.isRunning, file: file, line: line)

        NSWorkspace.shared.notificationCenter.post(name: name, object: nil)
        XCTAssertTrue(
            waitUntil { !timer.isRunning },
            "\(name.rawValue) must stop the countdown", file: file, line: line
        )

        // Paused state stores the remaining interval, so the countdown is frozen
        // rather than merely re-rendered.
        let frozen = timer.remaining
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(timer.remaining, frozen, accuracy: 0.001, file: file, line: line)

        // The open stretch is closed at the moment the user left, so time spent
        // away never lands in the record.
        let sessions = try context.fetch(FetchDescriptor<FocusSession>())
        XCTAssertEqual(sessions.count, 1, file: file, line: line)
        let session = try XCTUnwrap(sessions.first, file: file, line: line)
        let endedAt = try XCTUnwrap(session.endedAt, "session must be closed", file: file, line: line)
        XCTAssertLessThan(endedAt.timeIntervalSinceNow, 1, file: file, line: line)
    }

    func testDisplaySleepStopsTheCountdown() throws {
        try assertSuspendsFocus(on: NSWorkspace.screensDidSleepNotification)
    }

    func testSystemSleepStopsTheCountdown() throws {
        try assertSuspendsFocus(on: NSWorkspace.willSleepNotification)
    }

    func testFastUserSwitchStopsTheCountdown() throws {
        try assertSuspendsFocus(on: NSWorkspace.sessionDidResignActiveNotification)
    }

    /// Waking the Mac is not the same as returning to the task: the user has to
    /// restart the block deliberately.
    func testWakingDoesNotResumeOnItsOwn() throws {
        let (timer, _) = try makeController()
        timer.start(task: nil)
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.screensDidSleepNotification, object: nil
        )
        XCTAssertTrue(waitUntil { !timer.isRunning })

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.screensDidWakeNotification, object: nil
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(timer.isRunning, "the timer must stay paused until the user resumes it")
    }

    /// An idle timer has nothing to suspend — absence must not spawn phantom
    /// sessions or disturb the phase.
    func testAbsenceWhileIdleIsInert() throws {
        let (timer, context) = try makeController()
        XCTAssertTrue(timer.isIdle)

        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.screensDidSleepNotification, object: nil
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertTrue(timer.isIdle)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FocusSession>()).count, 0)
    }
}
