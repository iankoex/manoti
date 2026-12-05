//
//  NotificationServiceTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing
import UserNotifications

@testable import AppModels
@testable import AppServices

nonisolated private final class FakeNotificationCenter: UserNotificationCentering {
    var authorized = true
    var authorization: UNAuthorizationStatus = .authorized
    var failingIdentifiers: Set<String> = []
    private(set) var added: [UNNotificationRequest] = []
    private(set) var removals: [[String]?] = []
    private(set) var deliveredRemovals: [[String]?] = []
    private(set) var pending: [String] = []
    var delivered: [String] = []

    func requestAuthorization() async -> Bool {
        authorized
    }

    func authorizationState() async -> NotificationAuthorizationState {
        let status: NotificationAuthorizationState.Status =
            switch authorization {
                case .notDetermined: .notDetermined
                case .denied: .denied
                case .authorized: .authorized
                case .provisional: .provisional
                case .ephemeral: .ephemeral
                @unknown default: .notDetermined
            }

        return NotificationAuthorizationState(
            status: status,
            alertsEnabled: authorized,
            soundsEnabled: authorized,
            badgesEnabled: authorized,
            notificationCenterEnabled: authorized,
            lockScreenEnabled: authorized,
            previews: .always
        )
    }

    func add(_ request: UNNotificationRequest) async throws {
        guard authorized, !failingIdentifiers.contains(request.identifier) else {
            throw NotificationSchedulingError.notAuthorized
        }

        added.append(request)
        pending.removeAll { $0 == request.identifier }
        pending.append(request.identifier)
    }

    func pendingIdentifiers() async -> [String] {
        pending
    }

    func removePending(identifiers: [String]?) {
        removals.append(identifiers)

        if let identifiers {
            pending.removeAll { identifiers.contains($0) }
        } else {
            pending.removeAll()
        }
    }

    func deliveredIdentifiers() async -> [String] {
        delivered
    }

    func removeDelivered(identifiers: [String]?) {
        deliveredRemovals.append(identifiers)

        if let identifiers {
            delivered.removeAll { identifiers.contains($0) }
        } else {
            delivered.removeAll()
        }
    }
}

@MainActor
@Suite("NotificationService")
struct NotificationServiceTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.make(inMemory: true)
        return ModelContext(container)
    }

    @discardableResult
    private func insertSettings(
        in context: ModelContext,
        configure: (AppSettings) -> Void = { _ in }
    ) throws -> AppSettings {
        let settings = AppSettings()
        settings.notificationsEnabled = true
        configure(settings)
        context.insert(settings)
        try context.save()
        return settings
    }

    private func makeService(
        context: ModelContext,
        fake: FakeNotificationCenter
    ) -> NotificationService {
        NotificationService(context: context, center: fake)
    }

    @Test("A refresh schedules the routine reminders as one-shot requests")
    func schedulesRecurringNotifications() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
            settings.weeklySummaryEnabled = true
        }
        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)

        await service.refresh()

        #expect(fake.pending.contains("manoti.reminder.1200"))
        #expect(fake.pending.contains("manoti.weekly"))
        #expect(fake.pending.count == Set(fake.pending).count)
        #expect(settings.lastNotificationScanAt != nil)

        let daily = fake.added.first { $0.identifier == "manoti.reminder.1200" }
        let weekly = fake.added.first { $0.identifier == "manoti.weekly" }
        #expect(daily?.trigger?.repeats == false)
        #expect(weekly?.trigger?.repeats == false)
    }

    @Test("A first refresh still alerts a just-created large entry")
    func firstLargeAlert() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.largeTransactionAlertsEnabled = true
            settings.largeTransactionThresholdMinor = 100_000
            settings.notificationBaselineAt = Date().addingTimeInterval(-60)
        }

        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let entry = try ledger.record(kind: .expense, amountMinor: 200_000, account: account)

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        #expect(fake.pending.contains("manoti.large.\(entry.id.uuidString)"))
    }

    @Test("A background refresh never prompts for permission")
    func backgroundRefreshDoesNotPrompt() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context)
        let fake = FakeNotificationCenter()
        fake.authorization = .notDetermined
        fake.authorized = false
        let service = makeService(context: context, fake: fake)

        await service.refresh()

        #expect(fake.pending.isEmpty)
        #expect(settings.notificationsEnabled)
        #expect(settings.notificationBaselineAt != nil)
    }

    @Test("A failed large alert does not advance the baseline")
    func failedLargeAlertRetries() async throws {
        let context = try makeContext()
        let past = Date().addingTimeInterval(-3_600)
        let settings = try insertSettings(in: context) { settings in
            settings.largeTransactionAlertsEnabled = true
            settings.largeTransactionThresholdMinor = 100_000
            settings.notificationBaselineAt = past
            settings.lastNotificationScanAt = past
        }

        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let entry = try ledger.record(kind: .expense, amountMinor: 200_000, account: account)

        let fake = FakeNotificationCenter()
        fake.failingIdentifiers = ["manoti.large.\(entry.id.uuidString)"]
        let service = makeService(context: context, fake: fake)

        await service.refresh()
        #expect(settings.notificationBaselineAt == past)
        #expect(settings.lastNotificationScanAt == past)

        fake.failingIdentifiers = []
        await service.refresh()
        #expect((settings.notificationBaselineAt ?? past) > past)
        #expect(fake.pending.contains("manoti.large.\(entry.id.uuidString)"))
    }

    @Test("Nothing is scheduled while the master switch is off")
    func masterOffCancels() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context) { settings in
            settings.notificationsEnabled = false
        }
        let fake = FakeNotificationCenter()
        fake.delivered = ["manoti.large.old"]
        let service = makeService(context: context, fake: fake)

        await service.refresh()

        #expect(fake.added.isEmpty)
        #expect(fake.pending.isEmpty)
        #expect(fake.delivered.isEmpty)
        #expect(settings.notificationBaselineAt != nil)
    }

    @Test("A second refresh replaces requests instead of duplicating them")
    func refreshReplacesPending() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
            settings.weeklySummaryEnabled = true
        }
        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)

        await service.refresh()
        await service.refresh()

        #expect(fake.pending.count == Set(fake.pending).count)

        settings.dailyReminderEnabled = false
        try context.save()

        await service.refresh()

        #expect(!fake.pending.contains("manoti.reminder.1200"))
        #expect(fake.pending.contains("manoti.weekly"))
    }

    @Test("A large transaction is scheduled once and survives the next refresh")
    func largeTransactionScheduledOnce() async throws {
        let context = try makeContext()
        let scan = Date(timeIntervalSinceNow: -60)
        let settings = try insertSettings(in: context) { settings in
            settings.notificationBaselineAt = scan
            settings.lastNotificationScanAt = scan
            settings.largeTransactionAlertsEnabled = true
            settings.largeTransactionThresholdMinor = 5_000
        }
        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 9_000,
            currencyCode: "KES",
            payee: "Furniture",
            source: .manual
        )
        entry.status = .confirmed
        context.insert(entry)
        try context.save()

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)

        await service.refresh()

        let identifier = "manoti.large.\(entry.id.uuidString)"
        #expect(fake.pending.contains(identifier))
        #expect(settings.notificationBaselineAt ?? scan > scan)

        await service.refresh()

        #expect(fake.pending.contains(identifier))
        #expect(fake.added.filter { $0.identifier == identifier }.count == 1)
        #expect(try context.fetch(FetchDescriptor<NotificationAlertRecord>()).count == 1)
    }

    @Test("Budget alert markers are written once per envelope and period")
    func budgetAlertMarkersAreIdempotent() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context) { settings in
            settings.budgetAlertsEnabled = true
        }
        let budgetService = BudgetService(context: context)
        let now = Date()
        let period = try budgetService.currentPeriod(kind: .month, containing: now, calendar: .current)
        let category = SpendingCategory(
            name: "Food",
            symbolName: "fork.knife",
            colorHex: "#FF9500",
            isFixed: false,
            sortIndex: 0
        )
        context.insert(category)
        let envelope = try budgetService.setEnvelope(
            category: category,
            limitMinor: 10_000,
            rolloverEnabled: false,
            in: period
        )
        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 8_500,
            currencyCode: "KES",
            occurredAt: now,
            payee: "Lunch",
            source: .manual
        )
        entry.attachSingleLine(category: category, in: context)
        entry.status = .confirmed
        context.insert(entry)
        try context.save()

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)

        await service.refresh()

        let identifier = "manoti.budget.\(envelope.id.uuidString).80"
        let alerts = try context.fetch(FetchDescriptor<BudgetAlert>())
        #expect(alerts.count == 1)
        #expect(alerts.first?.thresholdPercent == 80)
        #expect(alerts.first?.lastTriggeredPeriodStart == period.startDate)
        #expect(fake.pending.contains(identifier))

        await service.refresh()

        let after = try context.fetch(FetchDescriptor<BudgetAlert>())
        #expect(after.count == 1)
        #expect(after.first?.lastTriggeredPeriodStart == period.startDate)
        #expect(fake.pending.contains(identifier))
        #expect(fake.added.filter { $0.identifier == identifier }.count == 1)
        #expect(settings.lastNotificationScanAt != nil)
    }

    @Test("A budget alerts once at 80% and once at 100% in the same period")
    func budgetThresholdsFireOncePerPeriod() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.budgetAlertsEnabled = true
        }
        let budgetService = BudgetService(context: context)
        let now = Date()
        let period = try budgetService.currentPeriod(kind: .month, containing: now, calendar: .current)
        let category = SpendingCategory(
            name: "Food",
            symbolName: "fork.knife",
            colorHex: "#FF9500",
            isFixed: false,
            sortIndex: 0
        )
        context.insert(category)
        let envelope = try budgetService.setEnvelope(
            category: category,
            limitMinor: 10_000,
            rolloverEnabled: false,
            in: period
        )

        let first = LedgerEntry(
            kind: .expense,
            amountMinor: 8_500,
            currencyCode: "KES",
            occurredAt: now,
            payee: "Lunch",
            source: .manual
        )
        first.attachSingleLine(category: category, in: context)
        context.insert(first)
        try context.save()

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        let warningID = "manoti.budget.\(envelope.id.uuidString).80"
        #expect(fake.pending.contains(warningID))

        let second = LedgerEntry(
            kind: .expense,
            amountMinor: 2_000,
            currencyCode: "KES",
            occurredAt: now,
            payee: "Dinner",
            source: .manual
        )
        second.attachSingleLine(category: category, in: context)
        context.insert(second)
        try context.save()

        await service.refresh()

        let overID = "manoti.budget.\(envelope.id.uuidString).100"
        #expect(fake.pending.contains(overID))
        #expect(fake.added.filter { $0.identifier == warningID }.count == 1)
        #expect(fake.added.filter { $0.identifier == overID }.count == 1)

        await service.refresh()

        #expect(fake.added.filter { $0.identifier == warningID }.count == 1)
        #expect(fake.added.filter { $0.identifier == overID }.count == 1)
        #expect(try context.fetch(FetchDescriptor<BudgetAlert>()).count == 2)
    }

    @Test("A denied authorization is logged without throwing or crashing")
    func deniedAuthorization() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context)
        let fake = FakeNotificationCenter()
        fake.authorized = false
        fake.authorization = .denied
        let service = makeService(context: context, fake: fake)

        let granted = await service.requestAuthorization()
        await service.refresh()

        #expect(!granted)
        #expect(fake.added.isEmpty)
        #expect(fake.pending.isEmpty)
        // Authorization can be restored in iOS Settings, so the user's intent stays on.
        #expect(settings.notificationsEnabled)
    }

    @Test("An undetermined authorization refusal keeps the user's intent")
    func undeterminedAuthorization() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context)
        let fake = FakeNotificationCenter()
        fake.authorized = false
        fake.authorization = .notDetermined
        let service = makeService(context: context, fake: fake)

        await service.refresh(promptForPermission: true)

        #expect(fake.added.isEmpty)
        #expect(settings.notificationsEnabled)
    }

    @Test("An undetermined authorization that is granted schedules normally")
    func undeterminedThenGranted() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
        }
        let fake = FakeNotificationCenter()
        fake.authorization = .notDetermined
        let service = makeService(context: context, fake: fake)

        await service.refresh(promptForPermission: true)

        #expect(settings.notificationsEnabled)
        #expect(fake.pending.contains("manoti.reminder.1200"))
    }

    @Test("Every transaction alerts once and enrichment does not repeat it")
    func everyTransactionAlertsOnce() async throws {
        let context = try makeContext()
        let baseline = Date().addingTimeInterval(-60)
        _ = try insertSettings(in: context) { settings in
            settings.transactionAlertDeliveryMode = .individual
            settings.transactionDeliveryMigrated = true
            settings.notificationBaselineAt = baseline
        }

        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let entry = try ledger.record(kind: .expense, amountMinor: 45_000, account: account)

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        let identifier = "manoti.tx.each.\(entry.id.uuidString)"
        #expect(fake.pending.contains(identifier))
        #expect(fake.added.filter { $0.identifier == identifier }.count == 1)
        #expect(try context.fetch(FetchDescriptor<NotificationAlertRecord>()).count == 1)

        // A later merchant/reference match, sync or retry updates the same ledger entry.
        entry.payee = "Enriched merchant"
        entry.externalRef = "REF-123"
        entry.status = .confirmed
        try context.save()

        await service.refresh()

        #expect(fake.added.filter { $0.identifier == identifier }.count == 1)
        #expect(try context.fetch(FetchDescriptor<NotificationAlertRecord>()).count == 1)
    }

    @Test("A needs-review transaction uses the review identity")
    func reviewTransactionAlert() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.transactionReviewAlertsEnabled = true
            settings.notificationBaselineAt = Date().addingTimeInterval(-60)
        }

        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let entry = try ledger.record(kind: .expense, amountMinor: 12_000, account: account)
        entry.status = .needsReview
        try context.save()

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        #expect(fake.pending.contains("manoti.tx.review.\(entry.id.uuidString)"))
        #expect(!fake.pending.contains("manoti.tx.each.\(entry.id.uuidString)"))
    }

    @Test("One refresh can alert every eligible large entry, not just the newest")
    func largeCandidateQueryAlertsAll() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.largeTransactionAlertsEnabled = true
            settings.largeTransactionThresholdMinor = 5_000
            settings.notificationBaselineAt = Date().addingTimeInterval(-60)
        }

        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let first = try ledger.record(kind: .expense, amountMinor: 6_000, account: account)
        let second = try ledger.record(kind: .expense, amountMinor: 7_000, account: account)

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        #expect(fake.pending.contains("manoti.large.\(first.id.uuidString)"))
        #expect(fake.pending.contains("manoti.large.\(second.id.uuidString)"))
    }

    @Test("A migration baseline prevents old entries from replaying")
    func baselinePreventsReplay() async throws {
        let context = try makeContext()
        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let old = try ledger.record(kind: .expense, amountMinor: 45_000, account: account)

        let settings = try insertSettings(in: context) { settings in
            settings.transactionAlertDeliveryMode = .individual
            settings.transactionDeliveryMigrated = true
            settings.notificationBaselineAt = nil
        }

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        #expect(settings.notificationBaselineAt != nil)
        #expect(!fake.pending.contains("manoti.tx.each.\(old.id.uuidString)"))

        let new = try ledger.record(kind: .expense, amountMinor: 1_000, account: account)
        await service.refresh()

        #expect(fake.pending.contains("manoti.tx.each.\(new.id.uuidString)"))
        #expect(!fake.pending.contains("manoti.tx.each.\(old.id.uuidString)"))
    }

    @Test("A transaction request carries its tap route in userInfo")
    func transactionRequestCarriesRoute() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.transactionAlertDeliveryMode = .individual
            settings.transactionDeliveryMigrated = true
            settings.notificationBaselineAt = Date().addingTimeInterval(-60)
        }

        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let entry = try ledger.record(kind: .expense, amountMinor: 1_000, account: account)

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        let request = try #require(
            fake.added.first { $0.identifier == "manoti.tx.each.\(entry.id.uuidString)" }
        )
        #expect(
            request.content.userInfo[ManotiNotificationRoute.userInfoKey] as? String
                == ManotiNotificationRoute.entry(entry.id)
        )
    }

    @Test("New capability flags stay off for an existing settings row")
    func migrationLeavesNewFlagsOff() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context)

        #expect(!settings.everyTransactionAlertsEnabled)
        #expect(!settings.transactionReviewAlertsEnabled)

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        #expect(!settings.everyTransactionAlertsEnabled)
        #expect(!settings.transactionReviewAlertsEnabled)
        #expect(settings.notificationBaselineAt != nil)
    }

    @Test("The baseline migration never writes over existing category choices")
    func existingCategoryChoicesArePreserved() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
            settings.inboxReminderEnabled = true
            settings.weeklySummaryEnabled = true
            settings.budgetAlertsEnabled = true
            settings.largeTransactionAlertsEnabled = true
            settings.largeTransactionThresholdMinor = 25_000
            settings.notificationBaselineAt = nil
        }

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        #expect(settings.dailyReminderEnabled)
        #expect(settings.inboxReminderEnabled)
        #expect(settings.weeklySummaryEnabled)
        #expect(settings.budgetAlertsEnabled)
        #expect(settings.largeTransactionAlertsEnabled)
        #expect(settings.largeTransactionThresholdMinor == 25_000)
        #expect(settings.notificationBaselineAt != nil)
    }

    // MARK: - Phase 3 routines

    @Test("A routine request is one-shot and carries the selected time")
    func routineRequestIsOneShot() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
            settings.reminderTimesMinutes = [NotificationSchedule.morningMinutes]
        }
        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)

        await service.refresh()

        let request = try #require(
            fake.added.first { $0.identifier == "manoti.reminder.480" }
        )
        #expect(request.trigger?.repeats == false)
        #expect(request.content.title == "Nothing logged today")

        if let trigger = request.trigger as? UNCalendarNotificationTrigger {
            #expect(trigger.dateComponents.hour == 8)
            #expect(trigger.dateComponents.minute == 0)
            #expect(trigger.dateComponents.day != nil)
        }
    }

    @Test("Changing reminder times cancels the stale one-shot")
    func changingTimesCancelsStaleRequest() async throws {
        let context = try makeContext()
        let settings = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
            settings.reminderTimesMinutes = [NotificationSchedule.morningMinutes]
        }
        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)

        await service.refresh()
        #expect(fake.pending.contains("manoti.reminder.480"))

        settings.reminderTimesMinutes = [NotificationSchedule.eveningMinutes]
        try context.save()
        await service.refresh()

        #expect(!fake.pending.contains("manoti.reminder.480"))
        #expect(fake.pending.contains("manoti.reminder.1200"))
        #expect(
            fake.removals.contains { identifiers in
                identifiers?.contains("manoti.reminder.480") == true
            }
        )
    }

    @Test("A routine check combines review and unreadable counts")
    func routineCombinedDigest() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.inboxReminderEnabled = true
            settings.reminderTimesMinutes = [NotificationSchedule.morningMinutes]
        }

        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 1_000,
            currencyCode: "KES",
            payee: "Shop",
            source: .manual
        )
        entry.status = .needsReview
        context.insert(entry)
        context.insert(UnparsedMessage(rawText: "unreadable bank alert", sender: "Bank"))
        try context.save()

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        let request = try #require(
            fake.added.first { $0.identifier == "manoti.reminder.480" }
        )
        #expect(request.content.body == "1 transaction to review and 1 unreadable message.")
        #expect(request.content.title == "Inbox needs review")
    }

    @Test("An empty current state schedules no routine reminder")
    func routineEmptyStateSkips() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
            settings.inboxReminderEnabled = true
            settings.reminderTimesMinutes = [NotificationSchedule.morningMinutes]
        }

        // A confirmed entry today means "nothing logged" does not apply.
        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 500,
            currencyCode: "KES",
            payee: "Cafe",
            source: .manual
        )
        entry.status = .confirmed
        context.insert(entry)
        try context.save()

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        #expect(!fake.pending.contains { $0.hasPrefix(NotificationPlanner.routineIdentifierPrefix) })
    }

    @Test("A daily cap limits the number of routine checks")
    func routineDailyCap() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
            settings.routineReminderDailyCap = 1
            settings.reminderTimesMinutes = [
                NotificationSchedule.morningMinutes,
                NotificationSchedule.noonMinutes,
                NotificationSchedule.eveningMinutes,
            ]
        }
        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)

        await service.refresh()

        let routines = fake.pending.filter {
            $0.hasPrefix(NotificationPlanner.routineIdentifierPrefix)
        }
        #expect(routines.count == 1)
    }

    // MARK: - Phase 4 delivery modes and privacy

    @Test("Digest mode combines new transactions and never re-alerts an enriched entry")
    func digestModeCombinesAndDedupes() async throws {
        let context = try makeContext()
        let baseline = Date().addingTimeInterval(-60)
        _ = try insertSettings(in: context) { settings in
            settings.transactionAlertDeliveryMode = .digest
            settings.transactionDeliveryMigrated = true
            settings.notificationBaselineAt = baseline
        }

        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let first = try ledger.record(kind: .expense, amountMinor: 1_000, account: account)
        let second = try ledger.record(kind: .expense, amountMinor: 2_000, account: account)

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        #expect(!fake.pending.contains { $0.hasPrefix("manoti.tx.each.") })
        #expect(fake.pending.contains(NotificationPlanner.digestIdentifier))
        let firstRequest = try #require(
            fake.added.last { $0.identifier == NotificationPlanner.digestIdentifier }
        )
        #expect(firstRequest.content.body.contains("2 transactions recorded"))
        #expect(try context.fetch(FetchDescriptor<NotificationAlertRecord>()).count == 2)

        first.payee = "Enriched merchant"
        first.externalRef = "REF-123"
        try context.save()

        await service.refresh()

        #expect(fake.pending.filter { $0 == NotificationPlanner.digestIdentifier }.count == 1)
        #expect(try context.fetch(FetchDescriptor<NotificationAlertRecord>()).count == 2)

        _ = try ledger.record(kind: .expense, amountMinor: 3_000, account: account)
        await service.refresh()

        let updatedRequest = try #require(
            fake.added.last { $0.identifier == NotificationPlanner.digestIdentifier }
        )
        #expect(updatedRequest.content.body.contains("3 transactions recorded"))
        #expect(fake.pending.filter { $0 == NotificationPlanner.digestIdentifier }.count == 1)
        #expect(try context.fetch(FetchDescriptor<NotificationAlertRecord>()).count == 3)
    }

    @Test("Individual mode stops at the daily cap and digests the remainder")
    func individualModeDailyCapOverflow() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.transactionAlertDeliveryMode = .individual
            settings.transactionDeliveryMigrated = true
            settings.transactionAlertDailyCap = 3
            settings.notificationBaselineAt = Date().addingTimeInterval(-60)
        }

        let accounts = AccountService(context: context)
        let ledger = LedgerService(context: context)
        let account = try accounts.create(name: "M-Pesa", kind: .mobileMoney)

        for amount in 1...5 {
            _ = try ledger.record(kind: .expense, amountMinor: Int64(amount * 1_000), account: account)
        }

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        let individual = fake.pending.filter { $0.hasPrefix("manoti.tx.each.") }
        let digest = try #require(
            fake.added.last { $0.identifier == NotificationPlanner.digestIdentifier }
        )

        #expect(individual.count == 3)
        #expect(digest.content.body.contains("2 transactions recorded"))
        #expect(try context.fetch(FetchDescriptor<NotificationAlertRecord>()).count == 5)
    }

    @Test("Privacy Mode forces private text even when full details are selected")
    func privacyModeForcesPrivateText() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.transactionAlertDeliveryMode = .individual
            settings.transactionDeliveryMigrated = true
            settings.notificationPrivacyLevel = .full
            settings.privacyModeEnabled = true
            settings.notificationBaselineAt = Date().addingTimeInterval(-60)
        }

        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 5_000,
            currencyCode: "KES",
            payee: "Cafe",
            source: .manual
        )
        entry.status = .confirmed
        context.insert(entry)
        try context.save()

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        let request = try #require(
            fake.added.first { $0.identifier == "manoti.tx.each.\(entry.id.uuidString)" }
        )
        #expect(request.content.body == "A transaction was recorded. Open Manoti to review it.")
        #expect(!request.content.body.contains("Cafe"))
        #expect(!request.content.body.contains("KES"))
    }

    @Test("Large alerts never cover income, transfers, loans or investments")
    func largeAlertsAreExpensesOnly() async throws {
        let context = try makeContext()
        _ = try insertSettings(in: context) { settings in
            settings.largeTransactionAlertsEnabled = true
            settings.largeTransactionThresholdMinor = 5_000
            settings.notificationBaselineAt = Date().addingTimeInterval(-60)
        }

        let income = LedgerEntry(kind: .income, amountMinor: 200_000, currencyCode: "KES")
        let transfer = Transfer()
        context.insert(transfer)
        let transferLinked = LedgerEntry(kind: .expense, amountMinor: 200_000, currencyCode: "KES")
        transferLinked.transfer = transfer

        let loan = Loan(direction: .lent, counterparty: "Friend", principalMinor: 200_000)
        context.insert(loan)
        let loanLinked = LedgerEntry(kind: .expense, amountMinor: 200_000, currencyCode: "KES")
        loanLinked.loan = loan

        let cashFlow = InvestmentCashFlow(kind: .coupon, grossMinor: 200_000)
        context.insert(cashFlow)
        let investmentLinked = LedgerEntry(kind: .expense, amountMinor: 200_000, currencyCode: "KES")
        investmentLinked.investmentCashFlow = cashFlow

        let eligible = LedgerEntry(kind: .expense, amountMinor: 200_000, currencyCode: "KES")
        eligible.status = .confirmed

        for entry in [income, transferLinked, loanLinked, investmentLinked, eligible] {
            context.insert(entry)
        }
        try context.save()

        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)
        await service.refresh()

        let largeIDs = Set(fake.pending.filter { $0.hasPrefix("manoti.large.") })
        #expect(largeIDs == ["manoti.large.\(eligible.id.uuidString)"])
    }

    @Test("An active weekday is used for the one-shot fire date")
    func routineActiveWeekday() async throws {
        let context = try makeContext()
        let calendar = Calendar.current
        let today = calendar.component(.weekday, from: Date())
        let otherDay = today == 2 ? 3 : 2
        _ = try insertSettings(in: context) { settings in
            settings.dailyReminderEnabled = true
            settings.activeWeekdaysMask = 1 << (otherDay - 1)
            settings.reminderTimesMinutes = [NotificationSchedule.morningMinutes]
        }
        let fake = FakeNotificationCenter()
        let service = makeService(context: context, fake: fake)

        await service.refresh()

        let request = try #require(
            fake.added.first { $0.identifier == "manoti.reminder.480" }
        )
        let trigger = try #require(request.trigger as? UNCalendarNotificationTrigger)
        let fireDate = try #require(Calendar.current.date(from: trigger.dateComponents))
        #expect(Calendar.current.component(.weekday, from: fireDate) == otherDay)
    }
}
