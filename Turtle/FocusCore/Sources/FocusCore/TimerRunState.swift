import Foundation

/// Run state of the countdown.
///
/// A running timer is represented by its **absolute end date**, not a ticking
/// counter. Remaining time is always derived as `endsAt - now`, so the value
/// stays correct across app backgrounding, sleep, and cross-device sync — every
/// client renders the same countdown from the same `endsAt`.
public enum TimerRunState: Sendable, Equatable {
    case idle
    case running(endsAt: Date)
    case paused(remaining: TimeInterval)
}
