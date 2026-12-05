//
//  AppServiceTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("AppService settings")
struct AppServiceTests {
    private func makeService() throws -> (AppService, ModelContext) {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        try SeedService(context: context).seedIfNeeded()
        return (AppService(context: context), context)
    }

    @Test("Changing the display currency persists")
    func displayCurrency() throws {
        let (service, context) = try makeService()

        try service.setDisplayCurrency("USD")

        #expect(service.displayCurrency.code == "USD")
        #expect(AppService(context: context).displayCurrency.code == "USD")
    }

    @Test("An unsupported display currency is rejected")
    func unsupportedCurrency() throws {
        let (service, _) = try makeService()

        #expect(throws: SettingsError.unsupportedCurrency) {
            try service.setDisplayCurrency("XYZ")
        }
        #expect(service.displayCurrency.code == "KES")
    }

    @Test("Notifications are opt-in and persist")
    func notificationsOptIn() throws {
        let (service, context) = try makeService()

        #expect(!service.notificationsEnabled)

        try service.setNotificationsEnabled(true)
        #expect(service.notificationsEnabled)
        #expect(AppService(context: context).notificationsEnabled)

        try service.setNotificationsEnabled(false)
        #expect(!AppService(context: context).notificationsEnabled)
    }

    @Test("Notifications and every category fall back to off without a row")
    func notificationFallbacks() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        let service = AppService(context: context)

        #expect(!service.notificationsEnabled)
        #expect(!service.dailyReminderEnabled)
        #expect(!service.inboxReminderEnabled)
        #expect(!service.weeklySummaryEnabled)
        #expect(!service.budgetAlertsEnabled)
        #expect(!service.largeTransactionAlertsEnabled)
        #expect(!service.everyTransactionAlertsEnabled)
        #expect(!service.transactionReviewAlertsEnabled)
        #expect(service.largeTransactionThresholdMinor == 0)
        #expect(service.reminderTimesMinutes == NotificationSchedule.defaultReminderTimes)
        #expect(service.activeWeekdaysMask == NotificationWeekdays.everyDay.rawValue)
        #expect(service.routineReminderDailyCap == 1)
        #expect(!service.quietHoursEnabled)
        #expect(
            service.quietHoursStartMinutes == NotificationSchedule.defaultQuietHoursStartMinutes
        )
        #expect(service.quietHoursEndMinutes == NotificationSchedule.defaultQuietHoursEndMinutes)
        #expect(service.transactionAlertDeliveryMode == .off)
        #expect(service.transactionAlertDailyCap == TransactionAlertDeliveryMode.defaultDailyCap)
        #expect(service.notificationPrivacyLevel == .`private`)
        #expect(service.effectiveNotificationPrivacyLevel == .`private`)
    }

    @Test("New settings start with every alert category off")
    func newSettingsNotificationDefaults() {
        let settings = AppSettings()

        #expect(!settings.notificationsEnabled)
        #expect(!settings.dailyReminderEnabled)
        #expect(!settings.inboxReminderEnabled)
        #expect(!settings.weeklySummaryEnabled)
        #expect(!settings.budgetAlertsEnabled)
        #expect(!settings.largeTransactionAlertsEnabled)
        #expect(!settings.everyTransactionAlertsEnabled)
        #expect(!settings.transactionReviewAlertsEnabled)
        #expect(settings.largeTransactionThresholdMinor == 0)
        #expect(settings.reminderTimesMinutes == [NotificationSchedule.eveningMinutes])
        #expect(settings.activeWeekdaysMask == NotificationWeekdays.everyDay.rawValue)
        #expect(settings.routineReminderDailyCap == 1)
        #expect(!settings.quietHoursEnabled)
        #expect(
            settings.quietHoursStartMinutes == NotificationSchedule.defaultQuietHoursStartMinutes
        )
        #expect(settings.quietHoursEndMinutes == NotificationSchedule.defaultQuietHoursEndMinutes)
        #expect(settings.routineScheduleMigrated)
        #expect(settings.transactionAlertDeliveryMode == .off)
        #expect(settings.transactionAlertDailyCap == TransactionAlertDeliveryMode.defaultDailyCap)
        #expect(settings.notificationPrivacyLevel == .`private`)
        #expect(settings.transactionDeliveryMigrated)
    }

    @Test("The new transaction flags are off by default and persist")
    func transactionAlertOptIns() throws {
        let (service, context) = try makeService()

        #expect(service.transactionAlertDeliveryMode == .off)
        #expect(!service.transactionReviewAlertsEnabled)

        try service.setTransactionAlertDeliveryMode(.individual)
        try service.setTransactionReviewAlertsEnabled(true)

        #expect(service.transactionAlertDeliveryMode == .individual)
        #expect(service.transactionReviewAlertsEnabled)
        #expect(AppService(context: context).transactionAlertDeliveryMode == .individual)
        #expect(AppService(context: context).transactionReviewAlertsEnabled)
    }

    @Test("Delivery mode, daily cap and privacy persist and validate")
    func phaseFourNotificationSettings() throws {
        let (service, context) = try makeService()

        try service.setTransactionAlertDeliveryMode(.digest)
        try service.setTransactionAlertDailyCap(7)
        try service.setNotificationPrivacyLevel(.merchantOnly)

        #expect(service.transactionAlertDeliveryMode == .digest)
        #expect(service.transactionAlertDailyCap == 7)
        #expect(service.notificationPrivacyLevel == .merchantOnly)

        let reloaded = AppService(context: context)
        #expect(reloaded.transactionAlertDeliveryMode == .digest)
        #expect(reloaded.transactionAlertDailyCap == 7)
        #expect(reloaded.notificationPrivacyLevel == .merchantOnly)

        #expect(throws: SettingsError.invalidTransactionDailyCap) {
            try service.setTransactionAlertDailyCap(11)
        }
    }

    @Test("Privacy Mode forces the effective notification level to private")
    func privacyModeForcesPrivate() throws {
        let (service, _) = try makeService()

        try service.setNotificationPrivacyLevel(.full)
        #expect(service.effectiveNotificationPrivacyLevel == .full)

        try service.setPrivacyModeEnabled(true)
        #expect(service.effectiveNotificationPrivacyLevel == .`private`)

        try service.setPrivacyModeEnabled(false)
        #expect(service.effectiveNotificationPrivacyLevel == .full)
    }

    @Test("A pre-Phase-4 every-transaction choice migrates once")
    func transactionDeliveryMigration() throws {
        let settings = AppSettings()
        settings.transactionDeliveryMigrated = false
        settings.everyTransactionAlertsEnabled = true

        #expect(settings.migrateTransactionDeliveryIfNeeded())
        #expect(settings.transactionAlertDeliveryMode == .individual)
        #expect(settings.transactionDeliveryMigrated)
        #expect(!settings.migrateTransactionDeliveryIfNeeded())

        let off = AppSettings()
        off.transactionDeliveryMigrated = false
        off.everyTransactionAlertsEnabled = false

        #expect(off.migrateTransactionDeliveryIfNeeded())
        #expect(off.transactionAlertDeliveryMode == .off)
    }

    @Test("The week start is persisted and validated")
    func weekStartsOn() throws {
        let (service, context) = try makeService()

        try service.setWeekStartsOn(1)

        #expect(service.weekStartsOn == 1)
        #expect(AppService(context: context).weekStartsOn == 1)
        #expect(throws: SettingsError.invalidWeekStart) {
            try service.setWeekStartsOn(9)
        }
    }

    @Test("The default reinvestment rate is editable and persisted")
    func reinvestmentRate() throws {
        let (service, context) = try makeService()

        #expect(service.reinvestmentRateBasisPoints == AppSettings.defaultReinvestmentRateBasisPoints)

        try service.setReinvestmentRateBasisPoints(1050)

        #expect(service.reinvestmentRateBasisPoints == 1050)
        #expect(AppService(context: context).reinvestmentRateBasisPoints == 1050)
        #expect(throws: SettingsError.invalidRate) {
            try service.setReinvestmentRateBasisPoints(6000)
        }
    }

    @Test("The default withholding tax is editable and persisted")
    func withholdingTax() throws {
        let (service, context) = try makeService()

        #expect(service.withholdingTaxBasisPoints == AppSettings.defaultWithholdingTaxBasisPoints)

        try service.setWithholdingTaxBasisPoints(1250)

        #expect(service.withholdingTaxBasisPoints == 1250)
        #expect(AppService(context: context).withholdingTaxBasisPoints == 1250)
        #expect(throws: SettingsError.invalidRate) {
            try service.setWithholdingTaxBasisPoints(10_001)
        }
    }

    @Test("Privacy mode is off by default and persists")
    func privacyMode() throws {
        let (service, context) = try makeService()

        #expect(!service.privacyModeEnabled)

        try service.setPrivacyModeEnabled(true)

        #expect(service.privacyModeEnabled)
        #expect(AppService(context: context).privacyModeEnabled)

        try service.setPrivacyModeEnabled(false)

        #expect(!service.privacyModeEnabled)
    }

    @Test("Routine schedule settings persist and validate")
    func routineScheduleSettings() throws {
        let (service, context) = try makeService()

        try service.setReminderTimesMinutes([
            NotificationSchedule.morningMinutes,
            NotificationSchedule.eveningMinutes,
        ])
        try service.setActiveWeekdaysMask(NotificationWeekdays.weekdays.rawValue)
        try service.setRoutineReminderDailyCap(3)
        try service.setQuietHoursEnabled(true)
        try service.setQuietHours(startMinutes: 21 * 60, endMinutes: 6 * 60)

        let reloaded = AppService(context: context)
        #expect(
            reloaded.reminderTimesMinutes == [
                NotificationSchedule.morningMinutes,
                NotificationSchedule.eveningMinutes,
            ])
        #expect(reloaded.activeWeekdays == .weekdays)
        #expect(reloaded.routineReminderDailyCap == 3)
        #expect(reloaded.quietHoursEnabled)
        #expect(reloaded.quietHoursStartMinutes == 21 * 60)
        #expect(reloaded.quietHoursEndMinutes == 6 * 60)

        #expect(throws: SettingsError.invalidReminderTime) {
            try service.setReminderTimesMinutes([1_440])
        }
        #expect(throws: SettingsError.invalidWeekdays) {
            try service.setActiveWeekdaysMask(128)
        }
        #expect(throws: SettingsError.invalidDailyCap) {
            try service.setRoutineReminderDailyCap(0)
        }
        #expect(throws: SettingsError.invalidQuietHours) {
            try service.setQuietHours(startMinutes: -1, endMinutes: 60)
        }
    }

    @Test("Legacy rows derive an evening reminder from enabled categories")
    func legacyRoutineMigration() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)

        let daily = AppSettings()
        daily.dailyReminderEnabled = true
        daily.inboxReminderEnabled = true
        daily.routineScheduleMigrated = false
        daily.reminderTimesMinutesCSV = ""
        context.insert(daily)
        try context.save()

        let service = AppService(context: context)
        #expect(service.reminderTimesMinutes == [NotificationSchedule.eveningMinutes])
        #expect(daily.routineScheduleMigrated)
    }

    @Test("An Inbox-only legacy row keeps its old 19:00 time")
    func legacyInboxRoutineMigration() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)

        let inbox = AppSettings()
        inbox.dailyReminderEnabled = false
        inbox.inboxReminderEnabled = true
        inbox.routineScheduleMigrated = false
        inbox.reminderTimesMinutesCSV = ""
        context.insert(inbox)
        try context.save()

        let service = AppService(context: context)
        #expect(service.reminderTimesMinutes == [NotificationSchedule.legacyInboxMinutes])
        #expect(inbox.routineScheduleMigrated)
    }

    @Test("A row with no enabled reminders still gets one safe evening default")
    func legacyNoReminderMigration() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)

        let settings = AppSettings()
        settings.routineScheduleMigrated = false
        settings.reminderTimesMinutesCSV = ""
        context.insert(settings)
        try context.save()

        let service = AppService(context: context)
        #expect(service.reminderTimesMinutes == [NotificationSchedule.eveningMinutes])
        #expect(settings.dailyReminderEnabled == false)
        #expect(settings.inboxReminderEnabled == false)
    }

    @Test("Raw message retention is on by default and persists")
    func keepRawMessages() throws {
        let (service, context) = try makeService()

        #expect(service.keepRawMessages)

        try service.setKeepRawMessages(false)

        #expect(!service.keepRawMessages)
        #expect(!AppService(context: context).keepRawMessages)

        try service.setKeepRawMessages(true)

        #expect(service.keepRawMessages)
        #expect(AppService(context: context).keepRawMessages)
    }
}
