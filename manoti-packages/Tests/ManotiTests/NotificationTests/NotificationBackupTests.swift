//
//  NotificationBackupTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Notification settings backup")
struct NotificationBackupTests {
    @Test("Notification flags round-trip, while device-local scan dates are preserved")
    func notificationSettingsRoundTrip() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let scanDate = Date(timeIntervalSince1970: 1_800_000_000)
        let settings = AppSettings()
        settings.notificationsEnabled = false
        settings.dailyReminderEnabled = false
        settings.inboxReminderEnabled = true
        settings.weeklySummaryEnabled = false
        settings.budgetAlertsEnabled = false
        settings.largeTransactionAlertsEnabled = true
        settings.largeTransactionThresholdMinor = 75_000
        settings.lastNotificationScanAt = scanDate
        source.insert(settings)
        try source.save()

        let data = try ExportService(context: source).backupData(exportedAt: scanDate)

        let targetContainer = try ModelContainerFactory.make(inMemory: true)
        let target = ModelContext(targetContainer)
        _ = try ExportService(context: target).restore(data: data)

        let restored = try #require(try target.fetch(FetchDescriptor<AppSettings>()).first)
        #expect(!restored.notificationsEnabled)
        #expect(!restored.dailyReminderEnabled)
        #expect(restored.inboxReminderEnabled)
        #expect(!restored.weeklySummaryEnabled)
        #expect(!restored.budgetAlertsEnabled)
        #expect(restored.largeTransactionAlertsEnabled)
        #expect(restored.largeTransactionThresholdMinor == 75_000)
        // A scan date belongs to the device doing the restore, not to the file.
        #expect(restored.lastNotificationScanAt == nil)
        // New capability flags are opt-in and travel only when the file contains them.
        #expect(!restored.everyTransactionAlertsEnabled)
        #expect(!restored.transactionReviewAlertsEnabled)
        #expect(restored.transactionAlertDeliveryMode == .off)
        #expect(restored.transactionAlertDailyCap == TransactionAlertDeliveryMode.defaultDailyCap)
        #expect(restored.notificationPrivacyLevel == .`private`)
    }

    @Test("Phase 4 delivery and privacy settings round-trip")
    func phaseFourSettingsRoundTrip() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let settings = AppSettings()
        settings.notificationsEnabled = true
        settings.transactionAlertDeliveryMode = .digest
        settings.transactionAlertDailyCap = 7
        settings.notificationPrivacyLevel = .merchantOnly
        source.insert(settings)
        try source.save()

        let data = try ExportService(context: source).backupData()

        let targetContainer = try ModelContainerFactory.make(inMemory: true)
        let target = ModelContext(targetContainer)
        _ = try ExportService(context: target).restore(data: data)

        let restored = try #require(try target.fetch(FetchDescriptor<AppSettings>()).first)
        #expect(restored.transactionAlertDeliveryMode == .digest)
        #expect(restored.transactionAlertDailyCap == 7)
        #expect(restored.notificationPrivacyLevel == .merchantOnly)
        #expect(restored.transactionDeliveryMigrated)
    }

    @Test("New transaction capability flags round-trip")
    func transactionCapabilitySettingsRoundTrip() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let settings = AppSettings()
        settings.notificationsEnabled = true
        settings.everyTransactionAlertsEnabled = true
        settings.transactionReviewAlertsEnabled = true
        source.insert(settings)
        try source.save()

        let data = try ExportService(context: source).backupData()

        let targetContainer = try ModelContainerFactory.make(inMemory: true)
        let target = ModelContext(targetContainer)
        _ = try ExportService(context: target).restore(data: data)

        let restored = try #require(try target.fetch(FetchDescriptor<AppSettings>()).first)
        #expect(restored.everyTransactionAlertsEnabled)
        #expect(restored.transactionReviewAlertsEnabled)
    }

    @Test("Routine schedule settings round-trip")
    func routineScheduleRoundTrip() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let settings = AppSettings()
        settings.notificationsEnabled = true
        settings.reminderTimesMinutes = [
            NotificationSchedule.morningMinutes,
            NotificationSchedule.noonMinutes,
            NotificationSchedule.eveningMinutes,
        ]
        settings.activeWeekdaysMask = NotificationWeekdays.weekdays.rawValue
        settings.routineReminderDailyCap = 3
        settings.quietHoursEnabled = true
        settings.quietHoursStartMinutes = 21 * 60
        settings.quietHoursEndMinutes = 6 * 60
        source.insert(settings)
        try source.save()

        let data = try ExportService(context: source).backupData()

        let targetContainer = try ModelContainerFactory.make(inMemory: true)
        let target = ModelContext(targetContainer)
        _ = try ExportService(context: target).restore(data: data)

        let restored = try #require(try target.fetch(FetchDescriptor<AppSettings>()).first)
        #expect(
            restored.reminderTimesMinutes == [
                NotificationSchedule.morningMinutes,
                NotificationSchedule.noonMinutes,
                NotificationSchedule.eveningMinutes,
            ])
        #expect(restored.activeWeekdaysMask == NotificationWeekdays.weekdays.rawValue)
        #expect(restored.routineReminderDailyCap == 3)
        #expect(restored.quietHoursEnabled)
        #expect(restored.quietHoursStartMinutes == 21 * 60)
        #expect(restored.quietHoursEndMinutes == 6 * 60)
    }

    @Test("An older backup cannot re-enable a category the device has disabled")
    func legacyBackupPreservesDeviceChoices() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let sourceSettings = AppSettings()
        sourceSettings.notificationsEnabled = false
        sourceSettings.dailyReminderEnabled = false
        sourceSettings.inboxReminderEnabled = false
        sourceSettings.weeklySummaryEnabled = false
        sourceSettings.budgetAlertsEnabled = false
        sourceSettings.largeTransactionAlertsEnabled = false
        source.insert(sourceSettings)
        try source.save()

        let data = try ExportService(context: source).backupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var settingsObject = try #require(object["settings"] as? [String: Any])

        for key in [
            "notificationsEnabled",
            "dailyReminderEnabled",
            "inboxReminderEnabled",
            "weeklySummaryEnabled",
            "budgetAlertsEnabled",
            "largeTransactionAlertsEnabled",
            "everyTransactionAlertsEnabled",
            "transactionReviewAlertsEnabled",
            "transactionAlertDeliveryModeRaw",
            "transactionAlertDailyCap",
            "notificationPrivacyLevelRaw",
            "reminderTimesMinutesCSV",
            "activeWeekdaysMask",
            "routineReminderDailyCap",
            "quietHoursEnabled",
            "quietHoursStartMinutes",
            "quietHoursEndMinutes",
        ] {
            settingsObject.removeValue(forKey: key)
        }

        object["settings"] = settingsObject
        object.removeValue(forKey: "checksum")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let targetContainer = try ModelContainerFactory.make(inMemory: true)
        let target = ModelContext(targetContainer)
        let targetSettings = AppSettings()
        targetSettings.notificationsEnabled = false
        targetSettings.dailyReminderEnabled = false
        targetSettings.inboxReminderEnabled = false
        targetSettings.weeklySummaryEnabled = false
        targetSettings.budgetAlertsEnabled = false
        targetSettings.largeTransactionAlertsEnabled = false
        targetSettings.everyTransactionAlertsEnabled = false
        targetSettings.transactionReviewAlertsEnabled = false
        targetSettings.transactionAlertDeliveryMode = .individual
        targetSettings.transactionAlertDailyCap = 9
        targetSettings.notificationPrivacyLevel = .full
        targetSettings.reminderTimesMinutes = [NotificationSchedule.morningMinutes]
        targetSettings.activeWeekdaysMask = NotificationWeekdays.weekends.rawValue
        targetSettings.routineReminderDailyCap = 2
        targetSettings.quietHoursEnabled = true
        targetSettings.quietHoursStartMinutes = 20 * 60
        targetSettings.quietHoursEndMinutes = 8 * 60
        target.insert(targetSettings)
        try target.save()

        _ = try ExportService(context: target).restore(data: legacyData)

        let restored = try #require(try target.fetch(FetchDescriptor<AppSettings>()).first)
        #expect(!restored.notificationsEnabled)
        #expect(!restored.dailyReminderEnabled)
        #expect(!restored.inboxReminderEnabled)
        #expect(!restored.weeklySummaryEnabled)
        #expect(!restored.budgetAlertsEnabled)
        #expect(!restored.largeTransactionAlertsEnabled)
        #expect(!restored.everyTransactionAlertsEnabled)
        #expect(!restored.transactionReviewAlertsEnabled)
        // Phase 4 fields are absent from this old file, so the restoring device keeps its own.
        #expect(restored.transactionAlertDeliveryMode == .individual)
        #expect(restored.transactionAlertDailyCap == 9)
        #expect(restored.notificationPrivacyLevel == .full)
        // Phase 3 fields are absent from this old file, so the restoring device keeps its own.
        #expect(restored.reminderTimesMinutes == [NotificationSchedule.morningMinutes])
        #expect(restored.activeWeekdaysMask == NotificationWeekdays.weekends.rawValue)
        #expect(restored.routineReminderDailyCap == 2)
        #expect(restored.quietHoursEnabled)
        #expect(restored.quietHoursStartMinutes == 20 * 60)
        #expect(restored.quietHoursEndMinutes == 8 * 60)
    }

    @Test("Delivery identities round-trip with the backup")
    func deliveryRecordsRoundTrip() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let entryID = UUID()
        let record = NotificationAlertRecord(
            identityKey: NotificationDeliveryLedger.identityKey(
                kind: .largeTransaction,
                entryID: entryID
            ),
            kind: .largeTransaction,
            requestIdentifier: "manoti.large.\(entryID.uuidString)",
            scheduledAt: Date(timeIntervalSince1970: 1_800_000_000),
            entryID: entryID
        )
        source.insert(record)
        try source.save()

        let data = try ExportService(context: source).backupData()

        let targetContainer = try ModelContainerFactory.make(inMemory: true)
        let target = ModelContext(targetContainer)
        _ = try ExportService(context: target).restore(data: data)

        let restored = try #require(try target.fetch(FetchDescriptor<NotificationAlertRecord>()).first)
        #expect(restored.identityKey == record.identityKey)
        #expect(restored.entryID == entryID)
        #expect(restored.requestIdentifier == record.requestIdentifier)
    }
}
