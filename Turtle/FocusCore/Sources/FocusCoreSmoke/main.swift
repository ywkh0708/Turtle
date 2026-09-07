import Foundation
import FocusCore

// Minimal assertion harness so we can verify PomodoroEngine with only the
// Command Line Tools toolchain (no XCTest). Mirrors PomodoroEngineTests.

var failures = 0

@MainActor
func check(_ condition: Bool, _ message: String) {
    if condition {
        print("  ✓ \(message)")
    } else {
        print("  ✗ \(message)")
        failures += 1
    }
}

@MainActor
func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    check(actual == expected, "\(message) — got \(actual), expected \(expected)")
}

let t0 = Date(timeIntervalSinceReferenceDate: 0)
func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

print("PomodoroEngine smoke checks")

// Idle shows the full focus duration.
do {
    let engine = PomodoroEngine()
    checkEqual(engine.remaining(at: t0), 30 * 60, "idle remaining is full focus duration")
    check(!engine.isRunning, "idle is not running")
}

// Start runs and counts down from the end date.
do {
    var engine = PomodoroEngine()
    engine.start(at: t0)
    check(engine.isRunning, "start begins running")
    checkEqual(engine.remaining(at: at(60)), 29 * 60, "counts down one minute")
}

// Pause freezes remaining; resume continues from there.
do {
    var engine = PomodoroEngine()
    engine.start(at: t0)
    engine.pause(at: at(5 * 60))
    checkEqual(engine.remaining(at: at(10 * 60)), 25 * 60, "pause freezes remaining")
    engine.resume(at: at(10 * 60))
    checkEqual(engine.remaining(at: at(11 * 60)), 24 * 60, "resume continues from frozen value")
}

// Elapsed detection and clamping at zero.
do {
    var engine = PomodoroEngine()
    engine.start(at: t0)
    check(!engine.isElapsed(at: at(30 * 60 - 1)), "not elapsed just before end")
    check(engine.isElapsed(at: at(30 * 60)), "elapsed at end")
    checkEqual(engine.remaining(at: at(40 * 60)), 0, "remaining clamps at zero")
}

// Completed focus advances to a short break and is counted.
do {
    var engine = PomodoroEngine()
    engine.start(at: t0)
    engine.advance(at: t0, countsAsCompleted: true)
    checkEqual(engine.phase, .shortBreak, "focus -> short break")
    checkEqual(engine.completedFocusSessions, 1, "completed focus counted")
}

// Long break after the configured interval.
do {
    var engine = PomodoroEngine(
        settings: PomodoroSettings(longBreakInterval: 4, autoStartBreaks: false, autoStartFocus: false)
    )
    for session in 1...4 {
        engine.start(at: t0)
        engine.advance(at: t0, countsAsCompleted: true)
        if session < 4 {
            checkEqual(engine.phase, .shortBreak, "session \(session) is a short break")
            engine.advance(at: t0, countsAsCompleted: true)
        }
    }
    checkEqual(engine.phase, .longBreak, "4th focus -> long break")
    checkEqual(engine.completedFocusSessions, 4, "four focus sessions counted")
}

// Skipped focus does not count toward stats.
do {
    var engine = PomodoroEngine()
    engine.start(at: t0)
    engine.advance(at: t0, countsAsCompleted: false)
    checkEqual(engine.phase, .shortBreak, "skip focus -> short break")
    checkEqual(engine.completedFocusSessions, 0, "skipped focus not counted")
}

// Auto-start break begins running immediately.
do {
    var engine = PomodoroEngine(settings: PomodoroSettings(autoStartBreaks: true))
    engine.start(at: t0)
    engine.advance(at: t0, countsAsCompleted: true)
    check(engine.isRunning, "break auto-starts running")
    checkEqual(engine.remaining(at: t0), 10 * 60, "break shows short-break duration")
}

print("")
if failures == 0 {
    print("All checks passed ✅")
} else {
    print("\(failures) check(s) failed ❌")
    exit(1)
}
