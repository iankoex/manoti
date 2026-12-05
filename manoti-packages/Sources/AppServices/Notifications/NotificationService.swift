//
//  NotificationService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData
import UserNotifications

/// Builds the local notification plan from the store and hands it to
/// `UNUserNotificationCenter`. Scheduling is always one-shot; every refresh replaces the
/// recurring requests and preserves an imminent budget or large-transaction alert until it
/// has fired.
@Observable
nonisolated public final class NotificationService: Loggable {
    public static let identifierPrefix = "manoti."

    private static let budgetIdentifierPrefix = "manoti.budget."
    private static let largeIdentifierPrefix = "manoti.large."
    private static let everyTransactionIdentifierPrefix = "manoti.tx.each."
    private static let reviewIdentifierPrefix = "manoti.tx.review."

    private let context: ModelContext
    private let center: UserNotificationCentering
    private let budgetService: BudgetService
    private let insightsService: InsightsService
    private let ledger: NotificationDeliveryLedger

    /// The last set handed to the center, so a refresh only broadcasts when the plan changed.
    private var lastPlannedIdentifiers: [String] = []
    private var isRefreshing = false
    private var needsRefresh = false

    public init(context: ModelContext, center: UserNotificationCentering = SystemNotificationCenter()) {
        self.context = context
        self.center = center
        self.budgetService = BudgetService(context: context)
        self.insightsService = InsightsService(context: context)
        self.ledger = NotificationDeliveryLedger(context: context)
    }

    // MARK: - Authorization

    public func requestAuthorization() async -> Bool {
        let granted = await center.requestAuthorization()

        if !granted {
            log("Notification authorization was denied", level: .warning)
        }

        return granted
    }

    /// Reads the current iOS authorization and presentation settings without prompting.
    public func authorizationState() async -> NotificationAuthorizationState {
        await center.authorizationState()
    }

    /// Removes every pending and delivered request this app owns.
    ///
    /// The app has no notification server and owns every local request in its process, so an
    /// unfiltered removal cannot touch Messages, Shortcuts or another app.
    public func cancelAll() {
        center.removePending(identifiers: nil)
        center.removeDelivered(identifiers: nil)
        lastPlannedIdentifiers = []
    }

    // MARK: - Refresh

    /// A refresh never prompts unless the caller is handling an explicit user action.
    @discardableResult
    public func refresh(promptForPermission: Bool = false) async -> Bool {
        if isRefreshing {
            // A write arrived while a plan was in flight. Run one more pass afterwards
            // instead of dropping the change.
            needsRefresh = true
            return false
        }

        isRefreshing = true
        defer { isRefreshing = false }

        var success = true

        repeat {
            needsRefresh = false
            let pass = await refreshOnce(promptForPermission: promptForPermission)
            success = success && pass
        } while needsRefresh

        return success
    }

    private func refreshOnce(promptForPermission: Bool) async -> Bool {
        let now = Date()

        do {
            let settings = try settingsRow()

            var settingsChanged = settings.migrateRoutineScheduleIfNeeded()
            settingsChanged = settings.migrateTransactionDeliveryIfNeeded() || settingsChanged

            if settingsChanged {
                try context.save()
            }

            // A nil baseline is the one-time migration path. It deliberately treats every
            // existing entry as history, so an update cannot replay old transactions.
            if settings.notificationBaselineAt == nil {
                settings.notificationBaselineAt = now
                settings.lastNotificationScanAt = now
                try context.save()
            }

            guard settings.notificationsEnabled else {
                advanceBaseline(settings, to: now)
                try context.save()
                cancelAll()
                return true
            }

            let authorization = await center.authorizationState()

            switch authorization.status {
                case .denied:
                    // Keep the user's intent. iOS permission can be restored in Settings;
                    // writing false here would silently discard the chosen setup.
                    advanceBaseline(settings, to: now)
                    try context.save()
                    cancelAll()
                    return true

                case .notDetermined:
                    // A background intent and a screen open cannot present the system prompt.
                    guard promptForPermission else {
                        advanceBaseline(settings, to: now)
                        try context.save()
                        cancelAll()
                        return true
                    }

                    guard await requestAuthorization() else {
                        advanceBaseline(settings, to: now)
                        try context.save()
                        cancelAll()
                        return true
                    }

                case .authorized, .provisional, .ephemeral:
                    break
            }

            let calendar = effectiveCalendar(weekStartsOn: settings.weekStartsOn)
            let displayCurrency = CurrencyCatalog.currency(for: settings.displayCurrencyCode)
            // Privacy Mode always wins over the configured notification detail level.
            let effectivePrivacy: NotificationPrivacyLevel =
                settings.privacyModeEnabled ? .`private` : settings.notificationPrivacyLevel
            let preferences = NotificationPreferences(
                masterEnabled: settings.notificationsEnabled,
                dailyReminderEnabled: settings.dailyReminderEnabled,
                inboxReminderEnabled: settings.inboxReminderEnabled,
                weeklySummaryEnabled: settings.weeklySummaryEnabled,
                budgetAlertsEnabled: settings.budgetAlertsEnabled,
                largeTransactionAlertsEnabled: settings.largeTransactionAlertsEnabled,
                transactionReviewAlertsEnabled: settings.transactionReviewAlertsEnabled,
                privacyLevel: effectivePrivacy,
                transactionDeliveryMode: settings.transactionAlertDeliveryMode,
                transactionAlertDailyCap: settings.transactionAlertDailyCapClamped,
                displayCurrency: displayCurrency,
                largeTransactionThresholdMinor: settings.largeTransactionThresholdMinor,
                reminderTimesMinutes: settings.reminderTimesMinutes,
                activeWeekdaysMask: settings.activeWeekdaysMask,
                routineReminderDailyCap: settings.routineReminderDailyCap,
                quietHoursEnabled: settings.quietHoursEnabled,
                quietHoursStartMinutes: settings.quietHoursStartMinutes,
                quietHoursEndMinutes: settings.quietHoursEndMinutes
            )

            let hasLoggedToday = try hasLoggedToday(now: now, calendar: calendar)
            let inboxCount = try pendingInboxCount()
            let unreadableCount = try unreadableMessageCount()
            let weekSpend = try weekSpend(now: now, calendar: calendar, displayCurrency: displayCurrency)
            let budgetRows = try currentBudgetRows(
                now: now,
                calendar: calendar,
                displayCurrency: displayCurrency
            )

            let pending = Set(await center.pendingIdentifiers())
            let pendingDigestEntryIDs = try ledger.reconcileDigestRecords(
                requestIdentifier: NotificationPlanner.digestIdentifier,
                isPending: pending.contains(NotificationPlanner.digestIdentifier),
                at: now
            )
            let candidates = try transactionCandidates(
                since: settings.notificationBaselineAt ?? now,
                now: now,
                displayCurrency: displayCurrency,
                calendar: calendar,
                preferences: preferences
            )
            try reconcilePendingCandidates(candidates, pending: pending, at: now)
            let unalerted = try candidates.filter { try !ledger.hasAlert(forEntryID: $0.entryID) }
            let digestReserved = try notificationEntries(
                forEntryIDs: pendingDigestEntryIDs,
                displayCurrency: displayCurrency,
                calendar: calendar
            )
            let individualAlertsSentToday = try ledger.countScheduledTransactionAlerts(
                on: now,
                calendar: calendar
            )

            let planned = NotificationPlanner.plan(
                now: now,
                calendar: calendar,
                hasLoggedToday: hasLoggedToday,
                inboxCount: inboxCount,
                unreadableCount: unreadableCount,
                weekSpend: weekSpend,
                budgetRows: budgetRows,
                transactionEntries: unalerted,
                digestEntries: digestReserved,
                individualAlertsSentToday: individualAlertsSentToday,
                preferences: preferences
            )

            let scheduled = await schedule(planned, preferences: preferences, now: now, calendar: calendar)
            let budgetChanged = try persistBudgetAlerts(planned: planned, scheduled: scheduled)
            let ledgerChanged = try recordTransactionAlerts(planned: planned, scheduled: scheduled, at: now)

            // A failed or unavailable transaction request must not move the baseline past an
            // entry that still has no durable delivery record. Successful siblings are already
            // in the delivery ledger.
            let allNewEntriesAccounted = try unalerted.allSatisfy {
                try ledger.hasAlert(forEntryID: $0.entryID)
            }

            if allNewEntriesAccounted {
                advanceBaseline(settings, to: now)
            }

            try context.save()

            let identifiers = planned.map(\.identifier)
            if budgetChanged || ledgerChanged || identifiers != lastPlannedIdentifiers {
                ManotiNotifications.postDataChanged()
            }
            lastPlannedIdentifiers = identifiers
            return true
        } catch {
            log("Notification refresh failed: \(error.localizedDescription)", level: .error)
            return false
        }
    }

    private func advanceBaseline(_ settings: AppSettings, to date: Date) {
        settings.notificationBaselineAt = date
        settings.lastNotificationScanAt = date
    }

    // MARK: - Scheduling

    private func schedule(
        _ planned: [PlannedNotification],
        preferences: NotificationPreferences,
        now: Date,
        calendar: Calendar
    ) async -> Set<String> {
        let plannedIdentifiers = Set(planned.map(\.identifier))
        let pending = (await center.pendingIdentifiers()).filter { $0.hasPrefix(Self.identifierPrefix) }

        // An alert scheduled seconds from now must survive the next refresh, which no longer
        // sees the triggering entry or envelope state.
        let preserved = pending.filter {
            !plannedIdentifiers.contains($0) && shouldPreserve($0, preferences: preferences)
        }

        let stale = pending.filter {
            !plannedIdentifiers.contains($0) && !preserved.contains($0)
        }

        if !stale.isEmpty {
            center.removePending(identifiers: stale)
        }

        var scheduled: Set<String> = []

        for notification in planned {
            do {
                try await center.add(Self.request(for: notification, now: now, calendar: calendar))
                scheduled.insert(notification.identifier)
            } catch NotificationSchedulingError.notAuthorized {
                log("Notifications are not authorized; skipping \(notification.identifier)", level: .warning)
            } catch {
                log("Could not schedule \(notification.identifier): \(error.localizedDescription)", level: .error)
            }
        }

        return scheduled
    }

    private func shouldPreserve(_ identifier: String, preferences: NotificationPreferences) -> Bool {
        if identifier == NotificationPlanner.digestIdentifier {
            return preferences.transactionDeliveryMode != .off
                && !preferences.reminderTimesMinutes.isEmpty
        }

        if identifier.hasPrefix(Self.budgetIdentifierPrefix) {
            return preferences.budgetAlertsEnabled
        }

        if identifier.hasPrefix(Self.largeIdentifierPrefix) {
            return preferences.largeTransactionAlertsEnabled && preferences.largeTransactionThresholdMinor > 0
        }

        if identifier.hasPrefix(Self.everyTransactionIdentifierPrefix) {
            return preferences.transactionDeliveryMode == .individual
        }

        if identifier.hasPrefix(Self.reviewIdentifierPrefix) {
            return preferences.transactionReviewAlertsEnabled
        }

        return false
    }

    private static func request(
        for notification: PlannedNotification,
        now: Date,
        calendar: Calendar
    ) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        content.threadIdentifier = "manoti"
        var userInfo: [String: String] = ["manoti.kind": notification.kind.rawValue]

        if let route = notification.route {
            userInfo[ManotiNotificationRoute.userInfoKey] = route
        }

        content.userInfo = userInfo

        let interval = notification.fireDate.timeIntervalSince(now)
        let trigger: UNNotificationTrigger

        if interval < 60 {
            trigger = UNTimeIntervalNotificationTrigger(
                timeInterval: max(1, interval),
                repeats: notification.repeats
            )
        } else {
            let components = calendar.dateComponents(
                [.year, .month, .day, .hour, .minute],
                from: notification.fireDate
            )
            trigger = UNCalendarNotificationTrigger(
                dateMatching: components,
                repeats: notification.repeats
            )
        }

        return UNNotificationRequest(identifier: notification.identifier, content: content, trigger: trigger)
    }

    // MARK: - Budget markers

    /// Records the period that fired for each scheduled budget alert. The marker is what stops
    /// the same envelope crossing the same threshold twice in one period.
    private func persistBudgetAlerts(
        planned: [PlannedNotification],
        scheduled: Set<String>
    ) throws -> Bool {
        var changed = false

        for notification in planned {
            guard notification.kind == .budgetWarning || notification.kind == .budgetOver,
                scheduled.contains(notification.identifier),
                let envelopeID = notification.budgetEnvelopeID,
                let threshold = notification.budgetThresholdPercent,
                let periodStart = notification.budgetPeriodStart
            else {
                continue
            }

            let descriptor = FetchDescriptor<BudgetAlert>(
                predicate: #Predicate<BudgetAlert> {
                    $0.thresholdPercent == threshold && $0.envelope?.id == envelopeID
                }
            )

            let alert: BudgetAlert

            if let existing = try context.fetch(descriptor).first {
                alert = existing
            } else {
                let envelopeDescriptor = FetchDescriptor<Envelope>(
                    predicate: #Predicate<Envelope> { $0.id == envelopeID }
                )

                guard let envelope = try context.fetch(envelopeDescriptor).first else {
                    continue
                }

                alert = BudgetAlert(envelope: envelope, thresholdPercent: threshold)
                context.insert(alert)
                changed = true
            }

            if alert.lastTriggeredPeriodStart != periodStart {
                alert.lastTriggeredPeriodStart = periodStart
                changed = true
            }
        }

        return changed
    }

    // MARK: - Store context

    private func settingsRow() throws -> AppSettings {
        var descriptor = FetchDescriptor<AppSettings>()
        descriptor.fetchLimit = 1

        if let existing = try context.fetch(descriptor).first {
            return existing
        }

        let created = AppSettings()
        context.insert(created)
        return created
    }

    private func effectiveCalendar(weekStartsOn: Int) -> Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = weekStartsOn
        return calendar
    }

    private func hasLoggedToday(now: Date, calendar: Calendar) throws -> Bool {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        let descriptor = FetchDescriptor<LedgerEntry>(
            predicate: #Predicate<LedgerEntry> {
                !$0.isSoftDeleted && $0.statusRaw != "ignored" && $0.occurredAt >= start && $0.occurredAt < end
            }
        )

        return try context.fetchCount(descriptor) > 0
    }

    private func pendingInboxCount() throws -> Int {
        let descriptor = FetchDescriptor<LedgerEntry>(
            predicate: #Predicate<LedgerEntry> {
                !$0.isSoftDeleted && $0.statusRaw == "needsReview" && $0.transfer == nil
            }
        )

        return try context.fetchCount(descriptor)
    }

    private func unreadableMessageCount() throws -> Int {
        let descriptor = FetchDescriptor<UnparsedMessage>(
            predicate: #Predicate<UnparsedMessage> {
                !$0.isDismissed
            }
        )

        return try context.fetchCount(descriptor)
    }

    private func weekSpend(now: Date, calendar: Calendar, displayCurrency: Currency) throws -> Money {
        let interval = BudgetPeriodKind.week.dateInterval(containing: now, calendar: calendar)
        let total = try insightsService.total(
            kind: .expense,
            from: interval.start,
            to: interval.end,
            displayCurrency: displayCurrency
        )
        return total.amount
    }

    private func currentBudgetRows(
        now: Date,
        calendar: Calendar,
        displayCurrency: Currency
    ) throws -> [NotificationBudgetRow] {
        let interval = BudgetPeriodKind.month.dateInterval(containing: now, calendar: calendar)
        let kindRaw = BudgetPeriodKind.month.rawValue
        let start = interval.start
        let descriptor = FetchDescriptor<BudgetPeriod>(
            predicate: #Predicate<BudgetPeriod> {
                $0.kindRaw == kindRaw && $0.startDate == start
            }
        )

        guard let period = try context.fetch(descriptor).first else {
            return []
        }

        let summary = try budgetService.summary(for: period, displayCurrency: displayCurrency, now: now)
        let envelopes = try budgetService.envelopes(for: period)
        var lastAlert: [UUID: Int] = [:]
        var alertable: Set<UUID> = []

        for envelope in envelopes {
            guard !envelope.isArchived, envelope.category?.isArchived == false else {
                continue
            }

            alertable.insert(envelope.id)

            let current = (envelope.alerts ?? [])
                .filter { $0.lastTriggeredPeriodStart == period.startDate }
                .map(\.thresholdPercent)

            if let highest = current.max() {
                lastAlert[envelope.id] = highest
            }
        }

        return summary.envelopes.filter { alertable.contains($0.envelopeID) }.map { row in
            NotificationBudgetRow(
                envelopeID: row.envelopeID,
                categoryName: row.categoryName,
                spentMinor: row.spent.minorUnits,
                limitMinor: row.limit.minorUnits,
                periodStart: period.startDate,
                lastAlertPercent: lastAlert[row.envelopeID] ?? 0
            )
        }
    }

    // MARK: - Transaction candidates

    /// Returns every eligible entry created since the baseline, not just the newest one.
    ///
    /// `createdAt` is used so a backdated or imported entry still qualifies. Entries before the
    /// baseline are history, and the delivery ledger removes anything already alerted.
    private func transactionCandidates(
        since: Date,
        now: Date,
        displayCurrency: Currency,
        calendar: Calendar,
        preferences: NotificationPreferences
    ) throws -> [NotificationEntry] {
        let largeEnabled =
            preferences.largeTransactionAlertsEnabled
            && preferences.largeTransactionThresholdMinor > 0

        guard
            preferences.transactionDeliveryMode != .off
                || preferences.transactionReviewAlertsEnabled
                || largeEnabled
        else {
            return []
        }

        let descriptor = FetchDescriptor<LedgerEntry>(
            predicate: #Predicate<LedgerEntry> {
                !$0.isSoftDeleted && $0.statusRaw != "ignored"
                    && $0.createdAt > since && $0.createdAt <= now
            },
            sortBy: [
                SortDescriptor(\LedgerEntry.createdAt, order: .forward),
                SortDescriptor(\LedgerEntry.id, order: .forward),
            ]
        )

        let entries = try context.fetch(descriptor)
        let book = ExchangeRateBook(
            records: try context.fetch(FetchDescriptor<ExchangeRateRecord>()),
            calendar: calendar
        )

        return entries.compactMap {
            notificationEntry(from: $0, book: book, displayCurrency: displayCurrency)
        }
    }

    /// Rebuilds the entries already reserved by a digest that is still pending.
    ///
    /// The baseline may have moved past these rows, so they are fetched by identity rather
    /// than by creation date. They stay in the digest even if the cap resets or the app
    /// relaunches.
    private func notificationEntries(
        forEntryIDs ids: Set<UUID>,
        displayCurrency: Currency,
        calendar: Calendar
    ) throws -> [NotificationEntry] {
        guard !ids.isEmpty else {
            return []
        }

        let idList = Array(ids)
        let descriptor = FetchDescriptor<LedgerEntry>(
            predicate: #Predicate<LedgerEntry> {
                idList.contains($0.id) && !$0.isSoftDeleted && $0.statusRaw != "ignored"
            }
        )
        let entries = try context.fetch(descriptor)
        let book = ExchangeRateBook(
            records: try context.fetch(FetchDescriptor<ExchangeRateRecord>()),
            calendar: calendar
        )

        return entries.compactMap {
            notificationEntry(from: $0, book: book, displayCurrency: displayCurrency)
        }
    }

    private func notificationEntry(
        from entry: LedgerEntry,
        book: ExchangeRateBook,
        displayCurrency: Currency
    ) -> NotificationEntry? {
        guard entry.kind == .expense || entry.kind == .income else {
            return nil
        }

        // A transfer, loan or investment movement is one event with several legs. Those
        // stay with their own screens instead of becoming transaction alerts.
        guard entry.transfer == nil, entry.loan == nil, entry.investmentCashFlow == nil else {
            return nil
        }

        let amount = Money(minorUnits: abs(entry.signedAmountMinor), currency: entry.currency)
        let converted =
            book.convert(amount, to: displayCurrency, on: entry.occurredAt)
            ?? Money(decimal: amount.decimalValue, currency: displayCurrency)
            ?? .zero(in: displayCurrency)

        return NotificationEntry(
            entryID: entry.id,
            kind: entry.kind,
            status: entry.status,
            amountMinor: converted.minorUnits,
            currencyCode: displayCurrency.code,
            payee: entry.payee,
            occurredAt: entry.occurredAt,
            createdAt: entry.createdAt,
            isLargeEligible: entry.kind == .expense
        )
    }

    /// A request can already be pending when its ledger row was lost to a crash. Recording the
    /// pending identity here keeps the next refresh from scheduling the same entry again.
    private func reconcilePendingCandidates(
        _ candidates: [NotificationEntry],
        pending: Set<String>,
        at date: Date
    ) throws {
        for entry in candidates {
            let identities: [(String, NotificationAlertKind)] = [
                (Self.everyIdentifier(for: entry.entryID), .everyTransaction),
                (Self.reviewIdentifier(for: entry.entryID), .transactionReview),
                (Self.largeIdentifier(for: entry.entryID), .largeTransaction),
            ]

            guard let match = identities.first(where: { pending.contains($0.0) }) else {
                continue
            }

            _ = try ledger.recordScheduled(
                kind: match.1,
                entryID: entry.entryID,
                requestIdentifier: match.0,
                at: date
            )
        }
    }

    private func recordTransactionAlerts(
        planned: [PlannedNotification],
        scheduled: Set<String>,
        at date: Date
    ) throws -> Bool {
        var changed = false

        for notification in planned where scheduled.contains(notification.identifier) {
            if notification.kind == .transactionDigest {
                for entryID in notification.digestEntryIDs {
                    changed =
                        try ledger.recordScheduled(
                            kind: .transactionDigest,
                            entryID: entryID,
                            requestIdentifier: notification.identifier,
                            at: date
                        ) || changed
                }
            } else if notification.kind.isTransactionAlert, let entryID = notification.entryID {
                let kind: NotificationAlertKind =
                    switch notification.kind {
                        case .everyTransaction: .everyTransaction
                        case .transactionReview: .transactionReview
                        case .largeTransaction: .largeTransaction
                        default: .everyTransaction
                    }

                changed =
                    try ledger.recordScheduled(
                        kind: kind,
                        entryID: entryID,
                        requestIdentifier: notification.identifier,
                        at: date
                    ) || changed
            }

            if notification.kind == .budgetWarning || notification.kind == .budgetOver,
                let envelopeID = notification.budgetEnvelopeID
            {
                let kind: NotificationAlertKind =
                    notification.kind == .budgetOver ? .budgetOver : .budgetWarning

                changed =
                    try ledger.recordScheduled(
                        kind: kind,
                        envelopeID: envelopeID,
                        requestIdentifier: notification.identifier,
                        at: date
                    ) || changed
            }
        }

        return changed
    }

    private static func everyIdentifier(for entryID: UUID) -> String {
        everyTransactionIdentifierPrefix + entryID.uuidString
    }

    private static func reviewIdentifier(for entryID: UUID) -> String {
        reviewIdentifierPrefix + entryID.uuidString
    }

    private static func largeIdentifier(for entryID: UUID) -> String {
        largeIdentifierPrefix + entryID.uuidString
    }
}

/// Durable, device-local alert identities for transaction and budget notifications.
///
/// A record is written only after the system accepted the request. That makes a schedule failure
/// retriable while a successful schedule, app relaunch or enrichment pass is not.
nonisolated public final class NotificationDeliveryLedger {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public static func identityKey(kind: NotificationAlertKind, entryID: UUID) -> String {
        "\(kind.rawValue):\(entryID.uuidString)"
    }

    public static func identityKey(kind: NotificationAlertKind, envelopeID: UUID) -> String {
        "\(kind.rawValue):\(envelopeID.uuidString)"
    }

    /// True when any transaction alert has already been accepted for this entry.
    public func hasAlert(forEntryID entryID: UUID) throws -> Bool {
        let descriptor = FetchDescriptor<NotificationAlertRecord>(
            predicate: #Predicate<NotificationAlertRecord> {
                $0.entryID == entryID
            }
        )

        return try context.fetchCount(descriptor) > 0
    }

    public func hasAlert(identityKey: String) throws -> Bool {
        let descriptor = FetchDescriptor<NotificationAlertRecord>(
            predicate: #Predicate<NotificationAlertRecord> {
                $0.identityKey == identityKey
            }
        )

        return try context.fetchCount(descriptor) > 0
    }

    public func records() throws -> [NotificationAlertRecord] {
        try context.fetch(
            FetchDescriptor<NotificationAlertRecord>(
                sortBy: [SortDescriptor(\NotificationAlertRecord.scheduledAt, order: .reverse)]
            )
        )
    }

    @discardableResult
    public func recordScheduled(
        kind: NotificationAlertKind,
        entryID: UUID,
        requestIdentifier: String,
        at date: Date = Date()
    ) throws -> Bool {
        try recordScheduled(
            identityKey: Self.identityKey(kind: kind, entryID: entryID),
            kind: kind,
            requestIdentifier: requestIdentifier,
            at: date,
            entryID: entryID,
            envelopeID: nil
        )
    }

    @discardableResult
    public func recordScheduled(
        kind: NotificationAlertKind,
        envelopeID: UUID,
        requestIdentifier: String,
        at date: Date = Date()
    ) throws -> Bool {
        try recordScheduled(
            identityKey: Self.identityKey(kind: kind, envelopeID: envelopeID),
            kind: kind,
            requestIdentifier: requestIdentifier,
            at: date,
            entryID: nil,
            envelopeID: envelopeID
        )
    }

    @discardableResult
    private func recordScheduled(
        identityKey: String,
        kind: NotificationAlertKind,
        requestIdentifier: String,
        at date: Date,
        entryID: UUID?,
        envelopeID: UUID?
    ) throws -> Bool {
        let descriptor = FetchDescriptor<NotificationAlertRecord>(
            predicate: #Predicate<NotificationAlertRecord> {
                $0.identityKey == identityKey
            }
        )

        if let existing = try context.fetch(descriptor).first {
            guard existing.state != .scheduled else {
                return false
            }

            existing.state = .scheduled
            existing.requestIdentifier = requestIdentifier
            existing.scheduledAt = date
            return true
        }

        let record = NotificationAlertRecord(
            identityKey: identityKey,
            kind: kind,
            requestIdentifier: requestIdentifier,
            scheduledAt: date,
            entryID: entryID,
            envelopeID: envelopeID
        )
        context.insert(record)
        return true
    }

    /// Keeps digest reservations accurate across refreshes.
    ///
    /// While the digest request is pending, its ledger entries stay reserved so the next
    /// refresh can rebuild the same digest with a new count. Once the request is gone, those
    /// entries are marked delivered so they can never be counted again. Returns the entries
    /// still covered by the pending digest.
    public func reconcileDigestRecords(
        requestIdentifier: String,
        isPending: Bool,
        at date: Date
    ) throws -> Set<UUID> {
        let descriptor = FetchDescriptor<NotificationAlertRecord>(
            predicate: #Predicate<NotificationAlertRecord> {
                $0.kindRaw == "transactionDigest"
            }
        )
        let records = try context.fetch(descriptor)
        var pendingEntryIDs: Set<UUID> = []

        for record in records where record.state == .scheduled {

            if isPending, record.requestIdentifier == requestIdentifier, let entryID = record.entryID {
                pendingEntryIDs.insert(entryID)
            } else {
                record.state = .delivered
                record.scheduledAt = date
            }
        }

        return pendingEntryIDs
    }

    /// Number of individual transaction alerts already scheduled for the local day.
    public func countScheduledTransactionAlerts(on day: Date, calendar: Calendar) throws -> Int {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            return 0
        }

        let kindRaw = NotificationAlertKind.everyTransaction.rawValue
        let descriptor = FetchDescriptor<NotificationAlertRecord>(
            predicate: #Predicate<NotificationAlertRecord> {
                $0.kindRaw == kindRaw && $0.scheduledAt >= start && $0.scheduledAt < end
            }
        )

        return try context.fetchCount(descriptor)
    }
}
