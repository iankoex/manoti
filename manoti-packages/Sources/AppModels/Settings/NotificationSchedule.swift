//
//  NotificationSchedule.swift
//  AppModels
//

import Foundation

/// A calendar weekday using Foundation's numbering: Sunday is 1, Saturday is 7.
nonisolated public enum NotificationWeekday: Int, CaseIterable, Codable, Sendable, Identifiable {
    case sunday = 1
    case monday = 2
    case tuesday = 3
    case wednesday = 4
    case thursday = 5
    case friday = 6
    case saturday = 7

    public var id: Int { rawValue }

    /// A short English name. The UI may prefer the user's calendar symbols.
    public var shortName: String {
        switch self {
            case .sunday: "Sun"
            case .monday: "Mon"
            case .tuesday: "Tue"
            case .wednesday: "Wed"
            case .thursday: "Thu"
            case .friday: "Fri"
            case .saturday: "Sat"
        }
    }
}

/// A compact persisted representation of the weekdays a routine reminder may fire on.
nonisolated public struct NotificationWeekdays: OptionSet, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let sunday = NotificationWeekdays(rawValue: 1 << 0)
    public static let monday = NotificationWeekdays(rawValue: 1 << 1)
    public static let tuesday = NotificationWeekdays(rawValue: 1 << 2)
    public static let wednesday = NotificationWeekdays(rawValue: 1 << 3)
    public static let thursday = NotificationWeekdays(rawValue: 1 << 4)
    public static let friday = NotificationWeekdays(rawValue: 1 << 5)
    public static let saturday = NotificationWeekdays(rawValue: 1 << 6)

    public static let everyDay: NotificationWeekdays = [
        .sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday,
    ]
    public static let weekdays: NotificationWeekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
    public static let weekends: NotificationWeekdays = [.sunday, .saturday]

    public static let allBits = everyDay.rawValue

    public init(_ weekday: NotificationWeekday) {
        self = Self(rawValue: 1 << (weekday.rawValue - 1))
    }

    /// The calendar weekday uses Foundation's 1...7 numbering.
    public func contains(calendarWeekday: Int) -> Bool {
        guard (1...7).contains(calendarWeekday) else {
            return false
        }

        return contains(Self(rawValue: 1 << (calendarWeekday - 1)))
    }

    public var isEveryDay: Bool {
        self == .everyDay
    }

    public var isEmpty: Bool {
        rawValue == 0
    }
}

/// Helpers shared by settings, the planner, and the Notifications screen.
nonisolated public enum NotificationSchedule {
    public static let morningMinutes = 8 * 60
    public static let noonMinutes = 12 * 60
    public static let eveningMinutes = 20 * 60
    /// The Inbox reminder's old fixed time, used only while migrating existing users.
    public static let legacyInboxMinutes = 19 * 60

    public static let presetMinutes = [morningMinutes, noonMinutes, eveningMinutes]
    public static let defaultReminderTimes = [eveningMinutes]

    public static let defaultQuietHoursStartMinutes = 22 * 60
    public static let defaultQuietHoursEndMinutes = 7 * 60

    public static func isValidMinute(_ minute: Int) -> Bool {
        (0...1_439).contains(minute)
    }

    /// Removes invalid values and duplicates, then sorts ascending so planning is deterministic.
    public static func normalisedTimes(_ times: [Int]) -> [Int] {
        Array(Set(times.filter(isValidMinute))).sorted()
    }

    public static func parseReminderTimes(_ text: String) -> [Int] {
        normalisedTimes(
            text.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        )
    }

    public static func serializeReminderTimes(_ times: [Int]) -> String {
        normalisedTimes(times).map(String.init).joined(separator: ",")
    }

    /// True when the minute falls inside the quiet interval. The start is inclusive and the
    /// end is exclusive, so a reminder at exactly the end time is allowed.
    public static func isQuiet(minute: Int, start: Int, end: Int) -> Bool {
        guard start != end else {
            return false
        }

        if start < end {
            return minute >= start && minute < end
        }

        return minute >= start || minute < end
    }

    public static func minutes(from date: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    public static func date(
        forMinutes minute: Int,
        on day: Date,
        calendar: Calendar
    ) -> Date? {
        let start = calendar.startOfDay(for: day)
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: start)
    }

    /// A localized short time such as "8:00 AM" or "20:00", depending on the locale.
    public static func formatted(minute: Int, locale: Locale = .current) -> String {
        var components = DateComponents()
        components.hour = minute / 60
        components.minute = minute % 60

        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        guard let date = calendar.date(from: components) else {
            return String(format: "%02d:%02d", minute / 60, minute % 60)
        }

        return date.formatted(date: .omitted, time: .shortened)
    }
}
