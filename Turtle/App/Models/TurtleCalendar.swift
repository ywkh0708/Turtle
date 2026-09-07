import Foundation

/// Turtle uses a stable Monday-to-Sunday week regardless of the Mac's language
/// or regional first-weekday preference.
enum TurtleCalendar {
    static var current: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "zh_CN")
        calendar.timeZone = .autoupdatingCurrent
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }

    static func weekInterval(containing date: Date = .now) -> DateInterval {
        current.dateInterval(of: .weekOfYear, for: date)
            ?? DateInterval(start: current.startOfDay(for: date), duration: 7 * 24 * 60 * 60)
    }
}
