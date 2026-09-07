import XCTest
@testable import FocusCore

final class PomodoroEngineTests: XCTestCase {
    /// Fixed reference instant so every test is deterministic.
    let t0 = Date(timeIntervalSinceReferenceDate: 0)

    private func makeEngine(_ settings: PomodoroSettings = .init()) -> PomodoroEngine {
        PomodoroEngine(settings: settings)
    }

    func testIdleRemainingIsFullFocusDuration() {
        let engine = makeEngine()
        XCTAssertEqual(engine.remaining(at: t0), 30 * 60)
        XCTAssertFalse(engine.isRunning)
    }

    func testStartRunsAndCountsDown() {
        var engine = makeEngine()
        engine.start(at: t0)
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(engine.remaining(at: t0), 30 * 60)
        XCTAssertEqual(engine.remaining(at: t0.addingTimeInterval(60)), 29 * 60)
    }

    func testPauseFreezesAndResumeContinues() {
        var engine = makeEngine()
        engine.start(at: t0)
        engine.pause(at: t0.addingTimeInterval(5 * 60))
        // Remaining is frozen at 25 min regardless of wall-clock drift.
        XCTAssertEqual(engine.remaining(at: t0.addingTimeInterval(10 * 60)), 25 * 60)
        engine.resume(at: t0.addingTimeInterval(10 * 60))
        XCTAssertEqual(engine.remaining(at: t0.addingTimeInterval(11 * 60)), 24 * 60)
    }

    func testElapsedAndClampedAtZero() {
        var engine = makeEngine()
        engine.start(at: t0)
        XCTAssertFalse(engine.isElapsed(at: t0.addingTimeInterval(30 * 60 - 1)))
        XCTAssertTrue(engine.isElapsed(at: t0.addingTimeInterval(30 * 60)))
        XCTAssertEqual(engine.remaining(at: t0.addingTimeInterval(40 * 60)), 0)
    }

    func testFocusAdvancesToShortBreakAndCounts() {
        var engine = makeEngine()
        engine.start(at: t0)
        engine.advance(at: t0, countsAsCompleted: true)
        XCTAssertEqual(engine.phase, .shortBreak)
        XCTAssertEqual(engine.completedFocusSessions, 1)
    }

    func testLongBreakAfterInterval() {
        var engine = makeEngine(
            PomodoroSettings(longBreakInterval: 4, autoStartBreaks: false, autoStartFocus: false)
        )
        for session in 1...4 {
            engine.start(at: t0)
            engine.advance(at: t0, countsAsCompleted: true) // focus -> break
            if session < 4 {
                XCTAssertEqual(engine.phase, .shortBreak, "session \(session) should be a short break")
                engine.advance(at: t0, countsAsCompleted: true) // break -> focus
            }
        }
        XCTAssertEqual(engine.phase, .longBreak)
        XCTAssertEqual(engine.completedFocusSessions, 4)
    }

    func testSkippedFocusDoesNotCount() {
        var engine = makeEngine()
        engine.start(at: t0)
        engine.advance(at: t0, countsAsCompleted: false)
        XCTAssertEqual(engine.phase, .shortBreak)
        XCTAssertEqual(engine.completedFocusSessions, 0)
    }

    func testAutoStartBreakBeginsRunning() {
        var engine = makeEngine(PomodoroSettings(autoStartBreaks: true))
        engine.start(at: t0)
        engine.advance(at: t0, countsAsCompleted: true)
        XCTAssertTrue(engine.isRunning)
        XCTAssertEqual(engine.remaining(at: t0), 10 * 60)
    }
}
