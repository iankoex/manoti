//
//  NotificationPlannerTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import AppServices

@Suite("NotificationPlanner")
struct NotificationPlannerTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        calendar.firstWeekday = 1
        return calendar
    }

    private func makeDate(
        year: Int = 2026,
        month: Int = 11,
        day: Int,
        hour: Int,
        minute: Int = 0
    ) throws -> Date {
        var components = DateComponents()
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        return try #require(calendar.date(from: components))
    }

    private func preferences(
        master: Bool = true,
        daily: Bool = false,
        inbox: Bool = false,
        weekly: Bool = false,
        budget: Bool = false,
        large: Bool = false,
        every: Bool = false,
        review: Bool = false,
        hideAmounts: Bool = false,
        deliveryMode: TransactionAlertDeliveryMode? = nil,
        privacy: NotificationPrivacyLevel = .full,
        transactionDailyCap: Int = TransactionAlertDeliveryMode.defaultDailyCap,
        currencyCode: String = "KES",
        thresholdMinor: Int64 = 0,
        reminderTimes: [Int] = NotificationSchedule.defaultReminderTimes,
        weekdaysMask: Int = NotificationWeekdays.everyDay.rawValue,
        dailyCap: Int = 1,
        quietHours: Bool = false,
        quietStart: Int = NotificationSchedule.defaultQuietHoursStartMinutes,
        quietEnd: Int = NotificationSchedule.defaultQuietHoursEndMinutes
    ) -> NotificationPreferences {
        NotificationPreferences(
            masterEnabled: master,
            dailyReminderEnabled: daily,
            inboxReminderEnabled: inbox,
            weeklySummaryEnabled: weekly,
            budgetAlertsEnabled: budget,
            largeTransactionAlertsEnabled: large,
            transactionReviewAlertsEnabled: review,
            privacyLevel: hideAmounts ? .merchantOnly : privacy,
            transactionDeliveryMode: deliveryMode ?? (every ? .individual : .off),
            transactionAlertDailyCap: transactionDailyCap,
            displayCurrency: CurrencyCatalog.currency(for: currencyCode),
            largeTransactionThresholdMinor: thresholdMinor,
            reminderTimesMinutes: reminderTimes,
            activeWeekdaysMask: weekdaysMask,
            routineReminderDailyCap: dailyCap,
            quietHoursEnabled: quietHours,
            quietHoursStartMinutes: quietStart,
            quietHoursEndMinutes: quietEnd
        )
    }

    private func money(_ minorUnits: Int64, _ code: String = "KES") -> Money {
        Money(minorUnits: minorUnits, currency: CurrencyCatalog.currency(for: code))
    }

    private func plan(
        now: Date,
        hasLoggedToday: Bool = true,
        inboxCount: Int = 0,
        unreadableCount: Int = 0,
        weekSpend: Money? = nil,
        budgetRows: [NotificationBudgetRow] = [],
        transactionEntries: [NotificationEntry] = [],
        digestEntries: [NotificationEntry] = [],
        individualAlertsSentToday: Int = 0,
        preferences: NotificationPreferences
    ) -> [PlannedNotification] {
        NotificationPlanner.plan(
            now: now,
            calendar: calendar,
            hasLoggedToday: hasLoggedToday,
            inboxCount: inboxCount,
            unreadableCount: unreadableCount,
            weekSpend: weekSpend ?? money(0),
            budgetRows: budgetRows,
            transactionEntries: transactionEntries,
            digestEntries: digestEntries,
            individualAlertsSentToday: individualAlertsSentToday,
            preferences: preferences
        )
    }

    // MARK: - Master

    @Test("Notifications are empty when the master switch is off")
    func masterOff() throws {
        let now = try makeDate(day: 22, hour: 12)
        let row = NotificationBudgetRow(
            envelopeID: UUID(),
            categoryName: "Food",
            spentMinor: 9_000,
            limitMinor: 10_000,
            periodStart: try makeDate(day: 1, hour: 0)
        )
        let entry = NotificationEntry(
            entryID: UUID(),
            kind: .expense,
            status: .confirmed,
            amountMinor: 90_000,
            currencyCode: "KES",
            payee: "Shop",
            occurredAt: now,
            isLargeEligible: true
        )

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            inboxCount: 3,
            weekSpend: money(50_000),
            budgetRows: [row],
            transactionEntries: [entry],
            preferences: preferences(
                master: false,
                daily: true,
                inbox: true,
                weekly: true,
                budget: true,
                large: true,
                thresholdMinor: 1_000
            )
        )

        #expect(planned.isEmpty)
    }

    // MARK: - Daily

    @Test("The daily check-in uses the next selected 20:00 in the future")
    func dailyNextFire() throws {
        let evening = try makeDate(day: 22, hour: 19, minute: 30)
        let after = try makeDate(day: 22, hour: 21)

        let early = try #require(
            plan(now: evening, hasLoggedToday: false, preferences: preferences(daily: true)).first
        )
        let late = try #require(
            plan(now: after, hasLoggedToday: false, preferences: preferences(daily: true)).first
        )

        #expect(early.identifier == "manoti.reminder.1200")
        #expect(early.kind == .routineReminder)
        #expect(early.fireDate == (try makeDate(day: 22, hour: 20)))
        #expect(late.fireDate == (try makeDate(day: 23, hour: 20)))
    }

    @Test("The daily reminder is skipped when something was logged today")
    func dailySkipsLoggedDay() throws {
        let now = try makeDate(day: 22, hour: 12)

        let planned = plan(now: now, hasLoggedToday: true, preferences: preferences(daily: true))

        #expect(planned.isEmpty)
    }

    // MARK: - Inbox

    @Test("The Inbox digest uses the next selected time and needs pending messages")
    func inboxReminder() throws {
        let now = try makeDate(day: 22, hour: 18)
        let after = try makeDate(day: 22, hour: 21)

        let planned = try #require(
            plan(now: now, inboxCount: 2, preferences: preferences(inbox: true)).first
        )
        let later = try #require(
            plan(now: after, inboxCount: 1, preferences: preferences(inbox: true)).first
        )

        #expect(planned.identifier == "manoti.reminder.1200")
        #expect(planned.kind == .routineReminder)
        #expect(planned.fireDate == (try makeDate(day: 22, hour: 20)))
        #expect(planned.body.contains("2"))
        #expect(later.fireDate == (try makeDate(day: 23, hour: 20)))
    }

    @Test("An empty Inbox schedules no reminder")
    func inboxReminderSkippedWhenEmpty() throws {
        let now = try makeDate(day: 22, hour: 18)

        #expect(plan(now: now, inboxCount: 0, preferences: preferences(inbox: true)).isEmpty)
    }

    // MARK: - Weekly

    @Test("The weekly summary targets the last day of the user's week")
    func weeklyNextFire() throws {
        // This calendar starts on Sunday, so the last day is Saturday 28 November.
        let sundayNoon = try makeDate(day: 22, hour: 12)
        let sundayEvening = try makeDate(day: 22, hour: 19)

        let sameWeek = try #require(plan(now: sundayNoon, preferences: preferences(weekly: true)).first)
        let laterThatWeek = try #require(plan(now: sundayEvening, preferences: preferences(weekly: true)).first)

        #expect(sameWeek.identifier == "manoti.weekly")
        #expect(sameWeek.fireDate == (try makeDate(day: 28, hour: 18)))
        #expect(laterThatWeek.fireDate == (try makeDate(day: 28, hour: 18)))
    }

    @Test("The weekly summary stays generic so stale text cannot mislead")
    func weeklySummaryText() throws {
        let now = try makeDate(day: 22, hour: 12)
        let spend = money(1_234_000)

        let visible = try #require(
            plan(now: now, weekSpend: spend, preferences: preferences(weekly: true)).first
        )
        let hidden = try #require(
            plan(
                now: now,
                weekSpend: spend,
                preferences: preferences(weekly: true, hideAmounts: true)
            ).first
        )

        #expect(visible.body == "Open Manoti to review your week.")
        #expect(hidden.body == "Open Manoti to review your week.")
        #expect(!visible.body.contains("KES"))
    }

    // MARK: - Budget

    private func budgetRow(
        id: UUID = UUID(),
        name: String = "Food",
        spent: Int64,
        limit: Int64 = 10_000,
        lastAlertPercent: Int = 0
    ) throws -> NotificationBudgetRow {
        NotificationBudgetRow(
            envelopeID: id,
            categoryName: name,
            spentMinor: spent,
            limitMinor: limit,
            periodStart: try makeDate(day: 1, hour: 0),
            lastAlertPercent: lastAlertPercent
        )
    }

    @Test("A budget alerts once at 80% and at 100%")
    func budgetThresholds() throws {
        let now = try makeDate(day: 22, hour: 12)
        let warning = try #require(
            plan(
                now: now,
                budgetRows: [try budgetRow(spent: 8_000)],
                preferences: preferences(budget: true)
            ).first
        )
        let over = try #require(
            plan(
                now: now,
                budgetRows: [try budgetRow(spent: 10_000)],
                preferences: preferences(budget: true)
            ).first
        )

        #expect(warning.kind == .budgetWarning)
        #expect(warning.identifier.hasPrefix("manoti.budget."))
        #expect(warning.identifier.hasSuffix(".80"))
        #expect(warning.body.contains("80%"))
        #expect(warning.fireDate == now.addingTimeInterval(NotificationPlanner.immediateDelay))

        #expect(over.kind == .budgetOver)
        #expect(over.identifier.hasSuffix(".100"))
    }

    @Test("A budget below 80% or with a zero limit schedules nothing")
    func budgetBelowThreshold() throws {
        let now = try makeDate(day: 22, hour: 12)

        #expect(
            plan(
                now: now,
                budgetRows: [try budgetRow(spent: 7_999)],
                preferences: preferences(budget: true)
            ).isEmpty
        )
        #expect(
            plan(
                now: now,
                budgetRows: [try budgetRow(spent: 5_000, limit: 0)],
                preferences: preferences(budget: true)
            ).isEmpty
        )
    }

    @Test("An already-alerted threshold is suppressed, but crossing the next one is not")
    func budgetSuppression() throws {
        let now = try makeDate(day: 22, hour: 12)

        #expect(
            plan(
                now: now,
                budgetRows: [try budgetRow(spent: 8_500, lastAlertPercent: 80)],
                preferences: preferences(budget: true)
            ).isEmpty
        )

        let over = try #require(
            plan(
                now: now,
                budgetRows: [try budgetRow(spent: 10_500, lastAlertPercent: 80)],
                preferences: preferences(budget: true)
            ).first
        )

        #expect(over.kind == .budgetOver)
        #expect(over.identifier.hasSuffix(".100"))
    }

    @Test("Budget alerts are ordered by envelope and omit amounts when hidden")
    func budgetOrderAndRedaction() throws {
        let now = try makeDate(day: 22, hour: 12)
        let firstID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let secondID = try #require(UUID(uuidString: "00000000-0000-0000-0000-000000000002"))
        let rows = [
            try budgetRow(id: secondID, name: "Travel", spent: 9_000),
            try budgetRow(id: firstID, name: "Food", spent: 9_000),
        ]

        let planned = plan(now: now, budgetRows: rows, preferences: preferences(budget: true))
        let hidden = try #require(
            plan(
                now: now,
                budgetRows: rows,
                preferences: preferences(budget: true, hideAmounts: true)
            ).first
        )

        #expect(
            planned.map(\.identifier) == [
                "manoti.budget.\(firstID.uuidString).80",
                "manoti.budget.\(secondID.uuidString).80",
            ])
        #expect(!hidden.body.contains("KES"))
        #expect(hidden.body.contains("90%"))
    }

    // MARK: - Large transactions

    private func largeEntry(
        id: UUID = UUID(),
        amount: Int64 = 5_000,
        payee: String = "Furniture",
        status: LedgerEntryStatus = .confirmed
    ) -> NotificationEntry {
        NotificationEntry(
            entryID: id,
            kind: .expense,
            status: status,
            amountMinor: amount,
            currencyCode: "KES",
            payee: payee,
            occurredAt: Date(timeIntervalSince1970: 1_800_000_000),
            isLargeEligible: true
        )
    }

    @Test("A large transaction alerts at the threshold, not below it")
    func largeThreshold() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = largeEntry()
        let planned = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(large: true, thresholdMinor: 5_000)
            ).first
        )

        #expect(planned.identifier == "manoti.large.\(entry.entryID.uuidString)")
        #expect(planned.kind == .largeTransaction)
        #expect(planned.body.contains("Furniture"))
        #expect(planned.body.contains("KES"))

        #expect(
            plan(
                now: now,
                transactionEntries: [largeEntry(amount: 4_999)],
                preferences: preferences(large: true, thresholdMinor: 5_000)
            ).isEmpty
        )
        #expect(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(large: true, thresholdMinor: 0)
            ).isEmpty
        )
        #expect(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(large: false, thresholdMinor: 1_000)
            ).isEmpty
        )
    }

    @Test("A large transaction omits the amount in privacy mode")
    func largeRedaction() throws {
        let now = try makeDate(day: 22, hour: 12)
        let planned = try #require(
            plan(
                now: now,
                transactionEntries: [largeEntry()],
                preferences: preferences(large: true, hideAmounts: true, thresholdMinor: 1_000)
            ).first
        )

        #expect(planned.body.contains("Furniture"))
        #expect(!planned.body.contains("KES"))
    }

    @Test("Every transaction uses the ledger entry identity and an entry route")
    func everyTransactionAlert() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = largeEntry(payee: "Cafe")
        let planned = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(every: true)
            ).first
        )

        #expect(planned.identifier == "manoti.tx.each.\(entry.entryID.uuidString)")
        #expect(planned.kind == .everyTransaction)
        #expect(planned.entryID == entry.entryID)
        #expect(planned.route == ManotiNotificationRoute.entry(entry.entryID))
        #expect(planned.body.contains("Cafe"))
        #expect(planned.body.contains("KES"))
    }

    @Test("A needs-review alert uses the review identity and route")
    func reviewAlert() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = largeEntry(status: .needsReview)
        let planned = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(review: true)
            ).first
        )

        #expect(planned.identifier == "manoti.tx.review.\(entry.entryID.uuidString)")
        #expect(planned.kind == .transactionReview)
        #expect(planned.entryID == entry.entryID)
        #expect(planned.route == ManotiNotificationRoute.entry(entry.entryID))
        #expect(planned.body.contains("needs review"))
    }

    @Test("Overlapping categories still produce one alert per entry")
    func oneAlertPerEntry() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = largeEntry(amount: 90_000, status: .needsReview)

        let large = plan(
            now: now,
            transactionEntries: [entry],
            preferences: preferences(large: true, every: true, review: true, thresholdMinor: 5_000)
        )
        let review = plan(
            now: now,
            transactionEntries: [entry],
            preferences: preferences(every: true, review: true)
        )

        #expect(large.count == 1)
        #expect(large.first?.kind == .largeTransaction)
        #expect(review.count == 1)
        #expect(review.first?.kind == .transactionReview)
    }

    @Test("Transaction alerts omit amounts in privacy mode")
    func transactionRedaction() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = largeEntry(payee: "Cafe")

        let every = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(every: true, hideAmounts: true)
            ).first
        )
        let review = try #require(
            plan(
                now: now,
                transactionEntries: [largeEntry(status: .needsReview)],
                preferences: preferences(review: true, hideAmounts: true)
            ).first
        )

        #expect(!every.body.contains("KES"))
        #expect(!every.body.contains("50"))
        #expect(review.body.contains("needs review"))
        #expect(!review.body.contains("KES"))
    }

    @Test("The full plan has deterministic identifiers and order")
    func deterministicPlan() throws {
        let now = try makeDate(day: 22, hour: 12)
        let envelopeID = try #require(UUID(uuidString: "00000000-0000-0000-0000-0000000000AA"))
        let entry = largeEntry(id: try #require(UUID(uuidString: "00000000-0000-0000-0000-0000000000BB")))
        let all = preferences(
            daily: true,
            inbox: true,
            weekly: true,
            budget: true,
            large: true,
            thresholdMinor: 1_000
        )

        let first = plan(
            now: now,
            hasLoggedToday: false,
            inboxCount: 1,
            weekSpend: money(1_000),
            budgetRows: [try budgetRow(id: envelopeID, spent: 9_000)],
            transactionEntries: [entry],
            preferences: all
        )
        let second = plan(
            now: now,
            hasLoggedToday: false,
            inboxCount: 1,
            weekSpend: money(1_000),
            budgetRows: [try budgetRow(id: envelopeID, spent: 9_000)],
            transactionEntries: [entry],
            preferences: all
        )

        #expect(first.map(\.identifier) == second.map(\.identifier))
        #expect(
            first.map(\.identifier) == [
                "manoti.reminder.1200",
                "manoti.weekly",
                "manoti.budget.\(envelopeID.uuidString).80",
                "manoti.large.\(entry.entryID.uuidString)",
            ])
    }

    // MARK: - Configurable routines

    @Test("Each selected reminder time expands into its own check")
    func reminderTimeExpansion() throws {
        let now = try makeDate(day: 22, hour: 7)

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            preferences: preferences(
                daily: true,
                reminderTimes: [
                    NotificationSchedule.morningMinutes,
                    NotificationSchedule.noonMinutes,
                    NotificationSchedule.eveningMinutes,
                ],
                dailyCap: 3
            )
        )

        #expect(
            planned.map(\.identifier) == [
                "manoti.reminder.480",
                "manoti.reminder.720",
                "manoti.reminder.1200",
            ])
        #expect(
            planned.map(\.fireDate) == [
                try makeDate(day: 22, hour: 8),
                try makeDate(day: 22, hour: 12),
                try makeDate(day: 22, hour: 20),
            ])
        #expect(planned.allSatisfy { $0.kind == .routineReminder })
    }

    @Test("A reminder skips inactive days to the next selected weekday")
    func activeWeekdays() throws {
        // 22 November 2026 is a Sunday.
        let now = try makeDate(day: 22, hour: 12)

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            preferences: preferences(
                daily: true,
                reminderTimes: [NotificationSchedule.morningMinutes],
                weekdaysMask: NotificationWeekdays.monday.rawValue
            )
        )

        let notification = try #require(planned.first)
        #expect(notification.fireDate == (try makeDate(day: 23, hour: 8)))
        #expect(notification.identifier == "manoti.reminder.480")
    }

    @Test("No active days means no routine checks")
    func noActiveDays() throws {
        let now = try makeDate(day: 22, hour: 12)

        #expect(
            plan(
                now: now,
                hasLoggedToday: false,
                preferences: preferences(daily: true, weekdaysMask: 0)
            ).isEmpty
        )
    }

    @Test("A quiet evening occurrence rolls over to the quiet-hours end")
    func quietHoursEveningRollover() throws {
        let now = try makeDate(day: 22, hour: 20)

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            preferences: preferences(
                daily: true,
                reminderTimes: [23 * 60],
                quietHours: true
            )
        )

        let notification = try #require(planned.first)
        #expect(notification.fireDate == (try makeDate(day: 23, hour: 7)))
    }

    @Test("A morning quiet occurrence moves to the same day's quiet-hours end")
    func quietHoursMorningShift() throws {
        let now = try makeDate(day: 22, hour: 5)

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            preferences: preferences(
                daily: true,
                reminderTimes: [6 * 60],
                quietHours: true
            )
        )

        let notification = try #require(planned.first)
        #expect(notification.fireDate == (try makeDate(day: 22, hour: 7)))
    }

    @Test("A reminder exactly at the quiet-hours end is not shifted")
    func quietHoursEndIsAllowed() throws {
        let now = try makeDate(day: 22, hour: 5)

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            preferences: preferences(
                daily: true,
                reminderTimes: [7 * 60],
                quietHours: true
            )
        )

        let notification = try #require(planned.first)
        #expect(notification.fireDate == (try makeDate(day: 22, hour: 7)))
    }

    @Test("Overlapping quiet shifts produce one notification")
    func quietShiftDeduplicates() throws {
        let now = try makeDate(day: 22, hour: 20)

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            preferences: preferences(
                daily: true,
                reminderTimes: [23 * 60, 23 * 60 + 30],
                dailyCap: 3,
                quietHours: true
            )
        )

        #expect(planned.count == 1)
        #expect(planned.first?.identifier == "manoti.reminder.1380")
        #expect(planned.first?.fireDate == (try makeDate(day: 23, hour: 7)))
    }

    @Test("The daily cap keeps the next occurrences in time order")
    func dailyCap() throws {
        let now = try makeDate(day: 22, hour: 7)
        let times = [
            NotificationSchedule.morningMinutes,
            NotificationSchedule.noonMinutes,
            NotificationSchedule.eveningMinutes,
        ]

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            preferences: preferences(daily: true, reminderTimes: times, dailyCap: 2)
        )

        #expect(
            planned.map(\.identifier) == [
                "manoti.reminder.480",
                "manoti.reminder.720",
            ])
    }

    @Test("The daily cap uses today's upcoming check rather than a stale earlier time")
    func dailyCapUsesNextOccurrence() throws {
        let now = try makeDate(day: 22, hour: 10)
        let times = [
            NotificationSchedule.morningMinutes,
            NotificationSchedule.noonMinutes,
            NotificationSchedule.eveningMinutes,
        ]

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            preferences: preferences(daily: true, reminderTimes: times, dailyCap: 1)
        )

        #expect(planned.map(\.identifier) == ["manoti.reminder.720"])
        #expect(planned.first?.fireDate == (try makeDate(day: 22, hour: 12)))
    }

    @Test("Review and unreadable conditions combine into one digest body")
    func combinedDigest() throws {
        let now = try makeDate(day: 22, hour: 12)

        let planned = plan(
            now: now,
            inboxCount: 3,
            unreadableCount: 1,
            preferences: preferences(inbox: true)
        )

        let notification = try #require(planned.first)
        #expect(notification.body == "3 transactions to review and 1 unreadable message.")
        #expect(notification.title == "Inbox needs review")
        #expect(notification.route == ManotiNotificationRoute.inbox)
    }

    @Test("A singular combined digest reads naturally")
    func combinedDigestSingular() throws {
        let now = try makeDate(day: 22, hour: 12)

        let planned = plan(
            now: now,
            inboxCount: 1,
            unreadableCount: 1,
            preferences: preferences(inbox: true)
        )

        #expect(planned.first?.body == "1 transaction to review and 1 unreadable message.")
    }

    @Test("A routine check with nothing to report schedules nothing")
    func emptyRoutineSkips() throws {
        let now = try makeDate(day: 22, hour: 12)

        #expect(
            plan(
                now: now,
                hasLoggedToday: true,
                inboxCount: 0,
                unreadableCount: 0,
                preferences: preferences(daily: true, inbox: true)
            ).isEmpty
        )
    }

    // MARK: - Phase 4 privacy and delivery

    private func deliveryEntry(
        payee: String,
        amount: Int64 = 5_000,
        status: LedgerEntryStatus = .confirmed,
        createdAt: Date
    ) -> NotificationEntry {
        NotificationEntry(
            entryID: UUID(),
            kind: .expense,
            status: status,
            amountMinor: amount,
            currencyCode: "KES",
            payee: payee,
            occurredAt: createdAt,
            createdAt: createdAt,
            isLargeEligible: true
        )
    }

    @Test("Private transaction text hides merchant and amount")
    func privateTransactionText() throws {
        let now = try makeDate(day: 22, hour: 12)
        let planned = try #require(
            plan(
                now: now,
                transactionEntries: [largeEntry(payee: "Cafe")],
                preferences: preferences(deliveryMode: .individual, privacy: .`private`)
            ).first
        )

        #expect(planned.body == "A transaction was recorded. Open Manoti to review it.")
        #expect(!planned.body.contains("Cafe"))
        #expect(!planned.body.contains("KES"))
    }

    @Test("Merchant-only transaction text shows the merchant but not the amount")
    func merchantOnlyTransactionText() throws {
        let now = try makeDate(day: 22, hour: 12)
        let planned = try #require(
            plan(
                now: now,
                transactionEntries: [largeEntry(payee: "Cafe")],
                preferences: preferences(deliveryMode: .individual, privacy: .merchantOnly)
            ).first
        )

        #expect(planned.body.contains("Cafe"))
        #expect(!planned.body.contains("KES"))
    }

    @Test("Full transaction text shows the merchant and amount")
    func fullTransactionText() throws {
        let now = try makeDate(day: 22, hour: 12)
        let planned = try #require(
            plan(
                now: now,
                transactionEntries: [largeEntry(payee: "Cafe")],
                preferences: preferences(deliveryMode: .individual, privacy: .full)
            ).first
        )

        #expect(planned.body.contains("Cafe"))
        #expect(planned.body.contains("KES"))
    }

    @Test("Privacy levels apply to review alerts")
    func privacyReviewMatrix() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = largeEntry(payee: "Cafe", status: .needsReview)

        let privateText = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(review: true, privacy: .`private`)
            ).first
        )
        let merchantText = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(review: true, privacy: .merchantOnly)
            ).first
        )
        let fullText = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(review: true, privacy: .full)
            ).first
        )

        #expect(privateText.body == "A transaction needs review. Open Manoti to check it.")
        #expect(!privateText.body.contains("Cafe"))
        #expect(!privateText.body.contains("KES"))
        #expect(merchantText.body.contains("Cafe"))
        #expect(!merchantText.body.contains("KES"))
        #expect(fullText.body.contains("Cafe"))
        #expect(fullText.body.contains("KES"))
    }

    @Test("Privacy levels apply to large-transaction alerts")
    func privacyLargeMatrix() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = largeEntry(payee: "Furniture")

        let privateText = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(large: true, privacy: .`private`, thresholdMinor: 1_000)
            ).first
        )
        let merchantText = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(large: true, privacy: .merchantOnly, thresholdMinor: 1_000)
            ).first
        )
        let fullText = try #require(
            plan(
                now: now,
                transactionEntries: [entry],
                preferences: preferences(large: true, privacy: .full, thresholdMinor: 1_000)
            ).first
        )

        #expect(privateText.body == "A large transaction was recorded. Open Manoti to review it.")
        #expect(!privateText.body.contains("Furniture"))
        #expect(!privateText.body.contains("KES"))
        #expect(merchantText.body.contains("Furniture"))
        #expect(!merchantText.body.contains("KES"))
        #expect(fullText.body.contains("Furniture"))
        #expect(fullText.body.contains("KES"))
    }

    @Test("Privacy levels apply to budget alerts")
    func privacyBudgetMatrix() throws {
        let now = try makeDate(day: 22, hour: 12)
        let row = try budgetRow(name: "Food", spent: 8_000)

        let privateText = try #require(
            plan(now: now, budgetRows: [row], preferences: preferences(budget: true, privacy: .`private`))
                .first
        )
        let merchantText = try #require(
            plan(
                now: now,
                budgetRows: [row],
                preferences: preferences(budget: true, privacy: .merchantOnly)
            ).first
        )
        let fullText = try #require(
            plan(now: now, budgetRows: [row], preferences: preferences(budget: true, privacy: .full))
                .first
        )

        #expect(privateText.body == "You've used 80% of a budget.")
        #expect(!privateText.body.contains("Food"))
        #expect(!privateText.body.contains("KES"))
        #expect(merchantText.body == "You've used 80% of Food.")
        #expect(!merchantText.body.contains("KES"))
        #expect(fullText.body.contains("Food"))
        #expect(fullText.body.contains("KES"))
    }

    @Test("Privacy levels apply to the transaction digest")
    func privacyDigestMatrix() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entries = [
            deliveryEntry(payee: "Cafe", createdAt: now.addingTimeInterval(-2)),
            deliveryEntry(payee: "Shop", createdAt: now.addingTimeInterval(-1)),
        ]

        let privateText = try #require(
            plan(
                now: now,
                transactionEntries: entries,
                preferences: preferences(deliveryMode: .digest, privacy: .`private`)
            ).first
        )
        let merchantText = try #require(
            plan(
                now: now,
                transactionEntries: entries,
                preferences: preferences(deliveryMode: .digest, privacy: .merchantOnly)
            ).first
        )
        let fullText = try #require(
            plan(
                now: now,
                transactionEntries: entries,
                preferences: preferences(deliveryMode: .digest, privacy: .full)
            ).first
        )

        #expect(privateText.body == "2 transactions recorded.")
        #expect(!privateText.body.contains("Cafe"))
        #expect(!privateText.body.contains("KES"))
        #expect(merchantText.body.contains("2 transactions recorded"))
        #expect(merchantText.body.contains("Cafe"))
        #expect(!merchantText.body.contains("KES"))
        #expect(fullText.body.contains("2 transactions recorded"))
        #expect(fullText.body.contains("Cafe"))
        #expect(fullText.body.contains("KES"))
    }

    @Test("Delivery mode off schedules no ordinary transaction alert")
    func deliveryOff() throws {
        let now = try makeDate(day: 22, hour: 12)

        #expect(
            plan(
                now: now,
                transactionEntries: [deliveryEntry(payee: "Cafe", createdAt: now)],
                preferences: preferences(deliveryMode: .off)
            ).isEmpty
        )
    }

    @Test("Individual delivery schedules one alert per entry")
    func deliveryIndividual() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = deliveryEntry(payee: "Cafe", createdAt: now)

        let planned = plan(
            now: now,
            transactionEntries: [entry],
            preferences: preferences(deliveryMode: .individual)
        )

        #expect(planned.count == 1)
        #expect(planned.first?.kind == .everyTransaction)
        #expect(planned.first?.identifier == "manoti.tx.each.\(entry.entryID.uuidString)")
    }

    @Test("Digest delivery schedules one summary instead of individual alerts")
    func deliveryDigest() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entries = [
            deliveryEntry(payee: "Cafe", createdAt: now.addingTimeInterval(-2)),
            deliveryEntry(payee: "Shop", createdAt: now.addingTimeInterval(-1)),
        ]

        let planned = plan(
            now: now,
            transactionEntries: entries,
            preferences: preferences(deliveryMode: .digest)
        )

        #expect(planned.count == 1)
        #expect(planned.first?.kind == .transactionDigest)
        #expect(planned.first?.identifier == NotificationPlanner.digestIdentifier)
        #expect(planned.first?.body.contains("2 transactions recorded") == true)
        #expect(planned.first?.route == ManotiNotificationRoute.home)
        #expect(planned.first?.digestEntryIDs.count == 2)
    }

    @Test("Digest requires at least one reminder time")
    func digestNeedsReminderTime() throws {
        let now = try makeDate(day: 22, hour: 12)

        #expect(
            plan(
                now: now,
                transactionEntries: [deliveryEntry(payee: "Cafe", createdAt: now)],
                preferences: preferences(deliveryMode: .digest, reminderTimes: [])
            ).isEmpty
        )
    }

    @Test("The individual daily cap overflows into one digest")
    func individualCapOverflow() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entries = (0..<5).map { index in
            deliveryEntry(
                payee: "Shop \(index)",
                createdAt: now.addingTimeInterval(TimeInterval(index - 5))
            )
        }

        let planned = plan(
            now: now,
            transactionEntries: entries,
            preferences: preferences(deliveryMode: .individual, transactionDailyCap: 3)
        )
        let individual = planned.filter { $0.kind == .everyTransaction }
        let digest = try #require(planned.first { $0.kind == .transactionDigest })

        #expect(individual.count == 3)
        #expect(digest.digestEntryIDs.count == 2)
        #expect(digest.body.contains("2 transactions recorded"))
    }

    @Test("An entry already reserved by a digest is never also sent individually")
    func digestReservationWins() throws {
        let now = try makeDate(day: 22, hour: 12)
        let entry = deliveryEntry(payee: "Cafe", createdAt: now)

        let planned = plan(
            now: now,
            transactionEntries: [entry],
            digestEntries: [entry],
            preferences: preferences(deliveryMode: .individual)
        )

        #expect(planned.count == 1)
        #expect(planned.first?.kind == .transactionDigest)
        #expect(planned.first?.digestEntryIDs == [entry.entryID])
    }

    @Test("Nothing logged is reported only when it applies")
    func nothingLoggedOnlyWhenApplicable() throws {
        let now = try makeDate(day: 22, hour: 12)

        let planned = plan(
            now: now,
            hasLoggedToday: false,
            inboxCount: 0,
            unreadableCount: 0,
            preferences: preferences(daily: true, inbox: true)
        )

        let notification = try #require(planned.first)
        #expect(notification.title == "Nothing logged today")
        #expect(notification.body == "Add today's spending in Manoti.")

        #expect(
            plan(
                now: now,
                hasLoggedToday: true,
                inboxCount: 0,
                unreadableCount: 0,
                preferences: preferences(inbox: true)
            ).isEmpty
        )
    }
}
