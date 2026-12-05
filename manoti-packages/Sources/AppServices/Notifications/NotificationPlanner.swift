//
//  NotificationPlanner.swift
//  AppServices
//

import AppModels
import Foundation

/// Decides which local notifications should be pending. Pure and independent of the store so
/// the rules are directly testable.
nonisolated public enum NotificationPlanner {
    public static let dailyHour = 20
    public static let inboxHour = 19
    public static let weeklyHour = 18
    public static let routineIdentifierPrefix = "manoti.reminder."
    /// One stable identifier for the pending transaction digest. Rescheduling replaces it.
    public static let digestIdentifier = "manoti.tx.digest"

    /// The last day of the user's week, using `Calendar`'s weekday numbering.
    public static func lastWeekday(in calendar: Calendar) -> Int {
        calendar.firstWeekday == 1 ? 7 : calendar.firstWeekday - 1
    }

    /// Budget and large-transaction alerts fire a few seconds after the refresh that noticed
    /// them, rather than interrupting the user mid-task.
    public static let immediateDelay: TimeInterval = 5

    public static let warningThresholdPercent = 80
    public static let overThresholdPercent = 100

    public static func plan(
        now: Date,
        calendar: Calendar,
        hasLoggedToday: Bool,
        inboxCount: Int,
        unreadableCount: Int = 0,
        weekSpend: Money,
        budgetRows: [NotificationBudgetRow],
        transactionEntries: [NotificationEntry],
        digestEntries: [NotificationEntry] = [],
        individualAlertsSentToday: Int = 0,
        preferences: NotificationPreferences
    ) -> [PlannedNotification] {
        guard preferences.masterEnabled else {
            return []
        }

        var planned: [PlannedNotification] = []

        planned.append(
            contentsOf: routineNotifications(
                now: now,
                calendar: calendar,
                hasLoggedToday: hasLoggedToday,
                inboxCount: inboxCount,
                unreadableCount: unreadableCount,
                preferences: preferences
            )
        )

        if preferences.weeklySummaryEnabled,
            let fireDate = nextOccurrence(
                hour: weeklyHour,
                weekday: lastWeekday(in: calendar),
                after: now,
                calendar: calendar
            )
        {
            // The body is computed now but may fire days later, so it stays generic.
            planned.append(
                PlannedNotification(
                    identifier: "manoti.weekly",
                    title: "Your week in Manoti",
                    body: "Open Manoti to review your week.",
                    fireDate: fireDate,
                    kind: .weeklySummary
                )
            )
        }

        if preferences.budgetAlertsEnabled {
            planned.append(
                contentsOf: budgetNotifications(
                    now: now,
                    rows: budgetRows,
                    preferences: preferences
                )
            )
        }

        planned.append(
            contentsOf: transactionNotifications(
                now: now,
                calendar: calendar,
                entries: transactionEntries,
                digestEntries: digestEntries,
                individualAlertsSentToday: individualAlertsSentToday,
                preferences: preferences
            )
        )

        return planned
    }

    // MARK: - Routines

    /// One current-state check per selected time on an active day.
    ///
    /// Each check is a single notification that combines every due condition. A time with
    /// nothing to report is omitted entirely, so a reminder never wakes someone just to say
    /// the Inbox is empty. The daily cap is applied after ordering the next real occurrences,
    /// which keeps the choice deterministic across refreshes.
    private static func routineNotifications(
        now: Date,
        calendar: Calendar,
        hasLoggedToday: Bool,
        inboxCount: Int,
        unreadableCount: Int,
        preferences: NotificationPreferences
    ) -> [PlannedNotification] {
        let times = NotificationSchedule.normalisedTimes(preferences.reminderTimesMinutes)
        let weekdays = NotificationWeekdays(rawValue: preferences.activeWeekdaysMask)
        guard !times.isEmpty, !weekdays.isEmpty else {
            return []
        }

        let reviewCount = preferences.inboxReminderEnabled ? max(0, inboxCount) : 0
        let unreadable = preferences.inboxReminderEnabled ? max(0, unreadableCount) : 0
        let includeDaily = preferences.dailyReminderEnabled && !hasLoggedToday
        guard includeDaily || reviewCount > 0 || unreadable > 0 else {
            return []
        }

        struct Candidate {
            let minute: Int
            let fireDate: Date
        }

        var candidates: [Candidate] = []

        for minute in times {
            guard
                var fireDate = nextRoutineOccurrence(
                    minutes: minute,
                    weekdays: weekdays,
                    after: now,
                    calendar: calendar
                )
            else {
                continue
            }

            if preferences.quietHoursEnabled {
                guard
                    let adjusted = quietAdjustedOccurrence(
                        fireDate,
                        weekdays: weekdays,
                        preferences: preferences,
                        calendar: calendar
                    )
                else {
                    continue
                }

                fireDate = adjusted
            }

            guard fireDate > now else {
                continue
            }

            candidates.append(Candidate(minute: minute, fireDate: fireDate))
        }

        candidates.sort {
            if $0.fireDate == $1.fireDate {
                return $0.minute < $1.minute
            }

            return $0.fireDate < $1.fireDate
        }

        // Two selected times can converge after a quiet-hours shift. Keep one notification.
        var seenFireDates: Set<Date> = []
        let unique = candidates.filter { seenFireDates.insert($0.fireDate).inserted }
        let cap = min(3, max(1, preferences.routineReminderDailyCap))

        return unique.prefix(cap).map { candidate in
            let content = routineContent(
                reviewCount: reviewCount,
                unreadableCount: unreadable,
                includeDaily: includeDaily
            )

            return PlannedNotification(
                identifier: routineIdentifierPrefix + String(candidate.minute),
                title: content.title,
                body: content.body,
                fireDate: candidate.fireDate,
                kind: .routineReminder,
                route: content.hasInboxCounts ? ManotiNotificationRoute.inbox : nil
            )
        }
    }

    private static func routineContent(
        reviewCount: Int,
        unreadableCount: Int,
        includeDaily: Bool
    ) -> (title: String, body: String, hasInboxCounts: Bool) {
        var parts: [String] = []

        if reviewCount > 0 {
            let noun = reviewCount == 1 ? "transaction" : "transactions"
            parts.append("\(reviewCount) \(noun) to review")
        }

        if unreadableCount > 0 {
            let noun = unreadableCount == 1 ? "unreadable message" : "unreadable messages"
            parts.append("\(unreadableCount) \(noun)")
        }

        if includeDaily {
            parts.append("nothing logged today")
        }

        let hasInboxCounts = reviewCount > 0 || unreadableCount > 0

        if !hasInboxCounts {
            return (
                "Nothing logged today",
                "Add today's spending in Manoti.",
                false
            )
        }

        return (
            "Inbox needs review",
            joinedSentence(parts) + ".",
            true
        )
    }

    private static func joinedSentence(_ parts: [String]) -> String {
        switch parts.count {
            case 0: ""
            case 1: parts[0]
            case 2: "\(parts[0]) and \(parts[1])"
            default: parts.dropLast().joined(separator: ", ") + ", and " + (parts.last ?? "")
        }
    }

    /// Finds the next selected time on an active weekday.
    private static func nextRoutineOccurrence(
        minutes: Int,
        weekdays: NotificationWeekdays,
        after now: Date,
        calendar: Calendar
    ) -> Date? {
        guard NotificationSchedule.isValidMinute(minutes), !weekdays.isEmpty else {
            return nil
        }

        let start = calendar.startOfDay(for: now)

        for offset in 0...14 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start),
                let candidate = NotificationSchedule.date(
                    forMinutes: minutes,
                    on: day,
                    calendar: calendar
                ),
                candidate > now,
                weekdays.contains(calendarWeekday: calendar.component(.weekday, from: candidate))
            else {
                continue
            }

            return candidate
        }

        return nil
    }

    /// Moves a quiet-hour occurrence to the end of quiet hours on the next active day.
    /// Returning nil would also be valid product behaviour; shifting preserves the check.
    private static func quietAdjustedOccurrence(
        _ fireDate: Date,
        weekdays: NotificationWeekdays,
        preferences: NotificationPreferences,
        calendar: Calendar
    ) -> Date? {
        let start = preferences.quietHoursStartMinutes
        let end = preferences.quietHoursEndMinutes
        let minute = NotificationSchedule.minutes(from: fireDate, calendar: calendar)

        guard NotificationSchedule.isQuiet(minute: minute, start: start, end: end) else {
            return fireDate
        }

        var targetDay = calendar.startOfDay(for: fireDate)

        // A wrap-around quiet period that starts today ends tomorrow. A morning quiet
        // period ends later the same day.
        if start > end, minute >= start {
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: targetDay) else {
                return nil
            }
            targetDay = tomorrow
        }

        guard
            var target = NotificationSchedule.date(
                forMinutes: end,
                on: targetDay,
                calendar: calendar
            )
        else {
            return nil
        }

        if target <= fireDate {
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: targetDay),
                let nextTarget = NotificationSchedule.date(
                    forMinutes: end,
                    on: nextDay,
                    calendar: calendar
                )
            else {
                return nil
            }

            targetDay = nextDay
            target = nextTarget
        }

        guard weekdays.contains(calendarWeekday: calendar.component(.weekday, from: target)) else {
            for _ in 0..<14 {
                guard let nextDay = calendar.date(byAdding: .day, value: 1, to: targetDay),
                    let candidate = NotificationSchedule.date(
                        forMinutes: end,
                        on: nextDay,
                        calendar: calendar
                    )
                else {
                    return nil
                }

                targetDay = nextDay

                if weekdays.contains(calendarWeekday: calendar.component(.weekday, from: candidate)) {
                    return candidate
                }
            }

            return nil
        }

        return target
    }

    // MARK: - Budget

    private static func budgetNotifications(
        now: Date,
        rows: [NotificationBudgetRow],
        preferences: NotificationPreferences
    ) -> [PlannedNotification] {
        let ordered = rows.sorted { $0.envelopeID.uuidString < $1.envelopeID.uuidString }
        let fireDate = now.addingTimeInterval(immediateDelay)
        var notifications: [PlannedNotification] = []

        for row in ordered where row.limitMinor > 0 {

            let percent = Int((row.spentMinor * 100) / row.limitMinor)
            let threshold: Int
            let kind: PlannedNotification.Kind

            if percent >= overThresholdPercent {
                threshold = overThresholdPercent
                kind = .budgetOver
            } else if percent >= warningThresholdPercent {
                threshold = warningThresholdPercent
                kind = .budgetWarning
            } else {
                continue
            }

            guard row.lastAlertPercent < threshold else {
                continue
            }

            let spent = Money(minorUnits: row.spentMinor, currency: preferences.displayCurrency)
            let limit = Money(minorUnits: row.limitMinor, currency: preferences.displayCurrency)
            let title = kind == .budgetOver ? "Budget exceeded" : "Budget almost used"
            let body: String

            switch preferences.privacyLevel {
                case .`private`:
                    body =
                        kind == .budgetOver
                        ? "A budget is over."
                        : "You've used \(percent)% of a budget."
                case .merchantOnly:
                    body =
                        kind == .budgetOver
                        ? "\(row.categoryName) is over budget."
                        : "You've used \(percent)% of \(row.categoryName)."
                case .full:
                    body =
                        kind == .budgetOver
                        ? "\(row.categoryName) is over budget (\(spent.formatted()) of \(limit.formatted()))."
                        : "You've used \(percent)% of \(row.categoryName) (\(spent.formatted()) of \(limit.formatted()))."
            }

            notifications.append(
                PlannedNotification(
                    identifier: "manoti.budget.\(row.envelopeID.uuidString).\(threshold)",
                    title: title,
                    body: body,
                    fireDate: fireDate,
                    kind: kind,
                    route: ManotiNotificationRoute.review,
                    budgetEnvelopeID: row.envelopeID,
                    budgetThresholdPercent: threshold,
                    budgetPeriodStart: row.periodStart
                )
            )
        }

        return notifications
    }

    // MARK: - Transactions

    /// Chooses at most one alert per ledger entry. A large alert wins over a review alert,
    /// and a review alert wins over an ordinary transaction alert. Entries already reserved
    /// for a pending digest stay in that digest so an enrichment pass cannot double-alert.
    private static func transactionNotifications(
        now: Date,
        calendar: Calendar,
        entries: [NotificationEntry],
        digestEntries: [NotificationEntry],
        individualAlertsSentToday: Int,
        preferences: NotificationPreferences
    ) -> [PlannedNotification] {
        guard
            preferences.transactionDeliveryMode != .off
                || preferences.transactionReviewAlertsEnabled
                || (preferences.largeTransactionAlertsEnabled
                    && preferences.largeTransactionThresholdMinor > 0)
        else {
            return []
        }

        let largeEnabled =
            preferences.largeTransactionAlertsEnabled
            && preferences.largeTransactionThresholdMinor > 0
        let fireDate = now.addingTimeInterval(immediateDelay)
        let cap = TransactionAlertDeliveryMode.clampedDailyCap(preferences.transactionAlertDailyCap)
        var individualUsed = max(0, individualAlertsSentToday)
        var seen: Set<UUID> = []
        var digestPool: [NotificationEntry] = []
        var notifications: [PlannedNotification] = []

        // Entries already counted toward the pending digest keep their place.
        for entry in digestEntries where seen.insert(entry.entryID).inserted {
            digestPool.append(entry)
        }

        let ordered = entries.sorted { lhs, rhs in
            if lhs.createdAt == rhs.createdAt {
                return lhs.entryID.uuidString < rhs.entryID.uuidString
            }

            return lhs.createdAt < rhs.createdAt
        }

        for entry in ordered where seen.insert(entry.entryID).inserted {
            let money = Money(
                minorUnits: entry.amountMinor,
                currency: CurrencyCatalog.currency(for: entry.currencyCode)
            )
            let route = ManotiNotificationRoute.entry(entry.entryID)

            if largeEnabled,
                entry.isLargeEligible,
                entry.amountMinor >= preferences.largeTransactionThresholdMinor
            {
                notifications.append(
                    largeTransactionNotification(
                        entry: entry,
                        money: money,
                        fireDate: fireDate,
                        route: route,
                        preferences: preferences
                    )
                )
                continue
            }

            if preferences.transactionReviewAlertsEnabled, entry.status == .needsReview {
                notifications.append(
                    reviewNotification(
                        entry: entry,
                        money: money,
                        fireDate: fireDate,
                        route: route,
                        preferences: preferences
                    )
                )
                continue
            }

            switch preferences.transactionDeliveryMode {
                case .off:
                    break
                case .individual:
                    if individualUsed < cap {
                        notifications.append(
                            everyTransactionNotification(
                                entry: entry,
                                money: money,
                                fireDate: fireDate,
                                route: route,
                                preferences: preferences
                            )
                        )
                        individualUsed += 1
                    } else {
                        digestPool.append(entry)
                    }
                case .digest:
                    digestPool.append(entry)
            }
        }

        if !digestPool.isEmpty,
            let digestDate = nextDigestFireDate(
                now: now,
                calendar: calendar,
                preferences: preferences
            )
        {
            notifications.append(
                digestNotification(
                    entries: digestPool,
                    fireDate: digestDate,
                    preferences: preferences
                )
            )
        }

        return notifications
    }

    private static func largeTransactionNotification(
        entry: NotificationEntry,
        money: Money,
        fireDate: Date,
        route: String,
        preferences: NotificationPreferences
    ) -> PlannedNotification {
        let needsReview = entry.status == .needsReview
        let body: String

        switch preferences.privacyLevel {
            case .`private`:
                body =
                    needsReview
                    ? "A large transaction needs review. Open Manoti to check it."
                    : "A large transaction was recorded. Open Manoti to review it."
            case .merchantOnly:
                if entry.payee.isEmpty {
                    body =
                        needsReview
                        ? "A large transaction needs review. Open Manoti to check it."
                        : "A large transaction was recorded. Open Manoti to review it."
                } else {
                    body =
                        needsReview
                        ? "\(entry.payee) — a large transaction needs review. Open Manoti to check it."
                        : "\(entry.payee) — a large transaction was recorded. Open Manoti to review it."
                }
            case .full:
                if entry.payee.isEmpty {
                    body =
                        needsReview
                        ? "\(money.formatted()) needs review. Open Manoti to check it."
                        : "\(money.formatted()) was recorded. Open Manoti to review it."
                } else {
                    body =
                        needsReview
                        ? "\(entry.payee) — \(money.formatted()). A large transaction needs review."
                        : "\(entry.payee) — \(money.formatted()). Open Manoti to review it."
                }
        }

        return PlannedNotification(
            identifier: "manoti.large.\(entry.entryID.uuidString)",
            title: "Large transaction",
            body: body,
            fireDate: fireDate,
            kind: .largeTransaction,
            entryID: entry.entryID,
            route: route
        )
    }

    private static func reviewNotification(
        entry: NotificationEntry,
        money: Money,
        fireDate: Date,
        route: String,
        preferences: NotificationPreferences
    ) -> PlannedNotification {
        let body: String

        switch preferences.privacyLevel {
            case .`private`:
                body = "A transaction needs review. Open Manoti to check it."
            case .merchantOnly:
                body =
                    entry.payee.isEmpty
                    ? "A transaction needs review. Open Manoti to check it."
                    : "\(entry.payee) needs review. Open Manoti to check it."
            case .full:
                if entry.payee.isEmpty {
                    body = "\(money.formatted()) needs review. Open Manoti to check it."
                } else {
                    body = "\(entry.payee) — \(money.formatted()) needs review."
                }
        }

        return PlannedNotification(
            identifier: "manoti.tx.review.\(entry.entryID.uuidString)",
            title: "Transaction needs review",
            body: body,
            fireDate: fireDate,
            kind: .transactionReview,
            entryID: entry.entryID,
            route: route
        )
    }

    private static func everyTransactionNotification(
        entry: NotificationEntry,
        money: Money,
        fireDate: Date,
        route: String,
        preferences: NotificationPreferences
    ) -> PlannedNotification {
        let body: String

        switch preferences.privacyLevel {
            case .`private`:
                body = "A transaction was recorded. Open Manoti to review it."
            case .merchantOnly:
                body =
                    entry.payee.isEmpty
                    ? "A transaction was recorded. Open Manoti to review it."
                    : "\(entry.payee) — a transaction was recorded."
            case .full:
                if entry.payee.isEmpty {
                    body = "\(money.formatted()) was recorded. Open Manoti to review it."
                } else {
                    body = "\(entry.payee) — \(money.formatted())."
                }
        }

        return PlannedNotification(
            identifier: "manoti.tx.each.\(entry.entryID.uuidString)",
            title: "Transaction recorded",
            body: body,
            fireDate: fireDate,
            kind: .everyTransaction,
            entryID: entry.entryID,
            route: route
        )
    }

    private static func digestNotification(
        entries: [NotificationEntry],
        fireDate: Date,
        preferences: NotificationPreferences
    ) -> PlannedNotification {
        let count = entries.count
        let noun = count == 1 ? "transaction" : "transactions"
        let lead = "\(count) \(noun) recorded"
        let merchant = entries.first { !$0.payee.isEmpty }?.payee
        let body: String

        switch preferences.privacyLevel {
            case .`private`:
                body = lead + "."
            case .merchantOnly:
                if let merchant {
                    body = lead + ", including \(merchant)."
                } else {
                    body = lead + "."
                }
            case .full:
                let total = Money(
                    minorUnits: entries.reduce(Int64(0)) { $0 + max(0, $1.amountMinor) },
                    currency: preferences.displayCurrency
                )

                if let merchant {
                    body = lead + ", including \(merchant), totalling \(total.formatted())."
                } else {
                    body = lead + ", totalling \(total.formatted())."
                }
        }

        return PlannedNotification(
            identifier: digestIdentifier,
            title: "Transactions recorded",
            body: body,
            fireDate: fireDate,
            kind: .transactionDigest,
            digestEntryIDs: entries.map(\.entryID),
            route: ManotiNotificationRoute.home
        )
    }

    /// The next selected reminder time on an active day, with quiet hours applied.
    private static func nextDigestFireDate(
        now: Date,
        calendar: Calendar,
        preferences: NotificationPreferences
    ) -> Date? {
        let times = NotificationSchedule.normalisedTimes(preferences.reminderTimesMinutes)
        let weekdays = NotificationWeekdays(rawValue: preferences.activeWeekdaysMask)
        guard !times.isEmpty, !weekdays.isEmpty else {
            return nil
        }

        var candidates: [Date] = []

        for minute in times {
            guard
                var fireDate = nextRoutineOccurrence(
                    minutes: minute,
                    weekdays: weekdays,
                    after: now,
                    calendar: calendar
                )
            else {
                continue
            }

            if preferences.quietHoursEnabled,
                let adjusted = quietAdjustedOccurrence(
                    fireDate,
                    weekdays: weekdays,
                    preferences: preferences,
                    calendar: calendar
                )
            {
                fireDate = adjusted
            }

            if fireDate > now {
                candidates.append(fireDate)
            }
        }

        return candidates.min()
    }

    // MARK: - Dates

    private static func nextOccurrence(
        hour: Int,
        weekday: Int? = nil,
        after now: Date,
        calendar: Calendar
    ) -> Date? {
        var components = DateComponents()
        components.hour = hour
        components.minute = 0
        components.second = 0
        components.weekday = weekday

        return calendar.nextDate(
            after: now,
            matching: components,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        )
    }
}
