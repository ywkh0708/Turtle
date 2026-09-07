import Foundation
import UserNotifications

/// Local notifications fired when a focus/break phase reaches its end — so the
/// alert lands even if Turtle is in the background.
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    private let center = UNUserNotificationCenter.current()
    private let phaseEndID = "turtle.phase.end"

    func requestAuthorization() {
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func schedulePhaseEnd(at date: Date, title: String, body: String) {
        cancelPhaseEnd()
        let interval = date.timeIntervalSinceNow
        guard interval > 0.5 else { return }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: phaseEndID, content: content, trigger: trigger)
        center.add(request)
    }

    func cancelPhaseEnd() {
        center.removePendingNotificationRequests(withIdentifiers: [phaseEndID])
    }

    /// Show the banner + sound even when Turtle is the active app.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
