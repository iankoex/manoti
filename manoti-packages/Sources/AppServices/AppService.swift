//
//  AppService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData

public enum SettingsError: Error, Equatable {
    case unsupportedCurrency
    case invalidWeekStart
    case invalidRate
    case invalidThreshold
    case invalidReminderTime
    case invalidWeekdays
    case invalidDailyCap
    case invalidTransactionDailyCap
    case invalidQuietHours
}

/// Cross-cutting app state: settings and the display currency.
@Observable
nonisolated public final class AppService: Loggable {
    private let context: ModelContext

    public private(set) var settings: AppSettings?
    public private(set) var startupError: String?

    public init(context: ModelContext) {
        self.context = context
        loadSettings()
    }

    public var displayCurrency: Currency {
        settings?.displayCurrency ?? CurrencyCatalog.defaultCurrency
    }

    public var weekStartsOn: Int {
        settings?.weekStartsOn ?? 2
    }

    /// The portfolio default reinvestment rate, expressed in basis points.
    public var reinvestmentRateBasisPoints: Int {
        settings?.reinvestmentRateBasisPoints ?? AppSettings.defaultReinvestmentRateBasisPoints
    }

    /// The default withholding tax on coupons and interest, expressed in basis points.
    public var withholdingTaxBasisPoints: Int {
        settings?.withholdingTaxBasisPoints ?? AppSettings.defaultWithholdingTaxBasisPoints
    }

    /// Whether Manoti should open with monetary figures masked.
    public var privacyModeEnabled: Bool {
        settings?.privacyModeEnabled ?? false
    }

    /// The master switch for all local notifications.
    ///
    /// This fallback must match `AppSettings`'s default. A missing settings row means a fresh
    /// install, where notifications are opt-in.
    public var notificationsEnabled: Bool {
        settings?.notificationsEnabled ?? false
    }

    public var dailyReminderEnabled: Bool {
        settings?.dailyReminderEnabled ?? false
    }

    public var inboxReminderEnabled: Bool {
        settings?.inboxReminderEnabled ?? false
    }

    public var weeklySummaryEnabled: Bool {
        settings?.weeklySummaryEnabled ?? false
    }

    public var budgetAlertsEnabled: Bool {
        settings?.budgetAlertsEnabled ?? false
    }

    public var largeTransactionAlertsEnabled: Bool {
        settings?.largeTransactionAlertsEnabled ?? false
    }

    /// Compatibility view of the old every-transaction flag. Behaviour now comes from
    /// `transactionAlertDeliveryMode`; this remains only for callers that still ask the
    /// legacy question.
    @available(*, deprecated, message: "Use transactionAlertDeliveryMode instead.")
    public var everyTransactionAlertsEnabled: Bool {
        transactionAlertDeliveryMode == .individual
    }

    /// Explicit opt-in, off for new and existing installs.
    public var transactionReviewAlertsEnabled: Bool {
        settings?.transactionReviewAlertsEnabled ?? false
    }

    /// Off by default. Individual and digest delivery are explicit choices.
    public var transactionAlertDeliveryMode: TransactionAlertDeliveryMode {
        settings?.transactionAlertDeliveryMode ?? .off
    }

    public var transactionAlertDailyCap: Int {
        settings?.transactionAlertDailyCapClamped ?? TransactionAlertDeliveryMode.defaultDailyCap
    }

    /// The configured privacy level, before Privacy Mode's forced-private override.
    public var notificationPrivacyLevel: NotificationPrivacyLevel {
        settings?.notificationPrivacyLevel ?? .private
    }

    /// The level notification text will actually use.
    public var effectiveNotificationPrivacyLevel: NotificationPrivacyLevel {
        privacyModeEnabled ? .private : notificationPrivacyLevel
    }

    /// Zero turns large-transaction alerts off even when the flag is on.
    public var largeTransactionThresholdMinor: Int64 {
        settings?.largeTransactionThresholdMinor ?? 0
    }

    /// Selected routine check times in minutes after local midnight.
    public var reminderTimesMinutes: [Int] {
        settings?.reminderTimesMinutes ?? NotificationSchedule.defaultReminderTimes
    }

    public var activeWeekdaysMask: Int {
        settings?.activeWeekdaysMask ?? NotificationWeekdays.everyDay.rawValue
    }

    public var activeWeekdays: NotificationWeekdays {
        NotificationWeekdays(rawValue: activeWeekdaysMask)
    }

    public var routineReminderDailyCap: Int {
        settings?.routineReminderDailyCapClamped ?? 1
    }

    public var quietHoursEnabled: Bool {
        settings?.quietHoursEnabled ?? false
    }

    public var quietHoursStartMinutes: Int {
        settings?.quietHoursStartMinutes ?? NotificationSchedule.defaultQuietHoursStartMinutes
    }

    public var quietHoursEndMinutes: Int {
        settings?.quietHoursEndMinutes ?? NotificationSchedule.defaultQuietHoursEndMinutes
    }

    /// Device-local boundary between history and newly captured transactions.
    public var notificationBaselineAt: Date? {
        settings?.notificationBaselineAt
    }

    public var lastNotificationScanAt: Date? {
        settings?.lastNotificationScanAt
    }

    /// Whether newly ingested messages keep their original body text.
    public var keepRawMessages: Bool {
        settings?.keepRawMessages ?? true
    }

    public func loadSettings() {
        var descriptor = FetchDescriptor<AppSettings>()
        descriptor.fetchLimit = 1

        do {
            settings = try context.fetch(descriptor).first

            if let settings {
                var changed = settings.migrateRoutineScheduleIfNeeded()
                changed = settings.migrateTransactionDeliveryIfNeeded() || changed

                if changed {
                    try context.save()
                }
            }
        } catch {
            startupError = error.localizedDescription
            log("Failed to load settings: \(error.localizedDescription)", level: .error)
        }
    }

    public func reload() {
        loadSettings()
    }

    /// Only currencies in the code-owned catalog are selectable, because changing an
    /// exponent would silently rescale every stored amount for that currency.
    public func setDisplayCurrency(_ code: String) throws {
        let normalised = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        guard let currency = CurrencyCatalog.supported.first(where: { $0.code == normalised }) else {
            throw SettingsError.unsupportedCurrency
        }

        let settings = try settingsRow()
        settings.displayCurrencyCode = currency.code
        try commit(settings)
    }

    /// `weekStartsOn` uses `Calendar`'s weekday numbers: 1 = Sunday, 2 = Monday.
    public func setWeekStartsOn(_ weekday: Int) throws {
        guard (1...7).contains(weekday) else {
            throw SettingsError.invalidWeekStart
        }

        let settings = try settingsRow()
        settings.weekStartsOn = weekday
        try commit(settings)
    }

    /// Accepts 0%–50% so a projection can be deliberately conservative or optimistic.
    public func setReinvestmentRateBasisPoints(_ basisPoints: Int) throws {
        guard (0...5000).contains(basisPoints) else {
            throw SettingsError.invalidRate
        }

        let settings = try settingsRow()
        settings.reinvestmentRateBasisPoints = basisPoints
        try commit(settings)
    }

    /// Withholding tax is editable between 0% and 100%.
    public func setWithholdingTaxBasisPoints(_ basisPoints: Int) throws {
        guard (0...10_000).contains(basisPoints) else {
            throw SettingsError.invalidRate
        }

        let settings = try settingsRow()
        settings.withholdingTaxBasisPoints = basisPoints
        try commit(settings)
    }

    /// Persists the in-app amount privacy preference. The live masking state lives in `PrivacyService`.
    public func setPrivacyModeEnabled(_ enabled: Bool) throws {
        let settings = try settingsRow()
        settings.privacyModeEnabled = enabled
        try commit(settings)
    }

    public func setNotificationsEnabled(_ enabled: Bool) throws {
        let settings = try settingsRow()
        settings.notificationsEnabled = enabled
        try commit(settings)
    }

    public func setDailyReminderEnabled(_ enabled: Bool) throws {
        try updateNotificationPreferences { $0.dailyReminderEnabled = enabled }
    }

    public func setInboxReminderEnabled(_ enabled: Bool) throws {
        try updateNotificationPreferences { $0.inboxReminderEnabled = enabled }
    }

    public func setWeeklySummaryEnabled(_ enabled: Bool) throws {
        try updateNotificationPreferences { $0.weeklySummaryEnabled = enabled }
    }

    public func setBudgetAlertsEnabled(_ enabled: Bool) throws {
        try updateNotificationPreferences { $0.budgetAlertsEnabled = enabled }
    }

    public func setLargeTransactionAlertsEnabled(_ enabled: Bool) throws {
        try updateNotificationPreferences { $0.largeTransactionAlertsEnabled = enabled }
    }

    @available(*, deprecated, message: "Use setTransactionAlertDeliveryMode instead.")
    public func setEveryTransactionAlertsEnabled(_ enabled: Bool) throws {
        try setTransactionAlertDeliveryMode(enabled ? .individual : .off)
    }

    public func setTransactionReviewAlertsEnabled(_ enabled: Bool) throws {
        try updateNotificationPreferences { $0.transactionReviewAlertsEnabled = enabled }
    }

    /// Changes ordinary transaction delivery. The legacy flag is mirrored only so backups
    /// written by an older build still describe a sensible choice.
    public func setTransactionAlertDeliveryMode(_ mode: TransactionAlertDeliveryMode) throws {
        try updateNotificationPreferences { settings in
            settings.transactionAlertDeliveryMode = mode
            settings.transactionDeliveryMigrated = true
            settings.everyTransactionAlertsEnabled = mode == .individual
        }
    }

    public func setTransactionAlertDailyCap(_ cap: Int) throws {
        guard TransactionAlertDeliveryMode.dailyCapRange.contains(cap) else {
            throw SettingsError.invalidTransactionDailyCap
        }

        try updateNotificationPreferences { $0.transactionAlertDailyCap = cap }
    }

    public func setNotificationPrivacyLevel(_ level: NotificationPrivacyLevel) throws {
        try updateNotificationPreferences { $0.notificationPrivacyLevel = level }
    }

    /// Replaces the selected routine check times. Invalid minute values are rejected rather
    /// than silently dropped, so a UI bug cannot erase a schedule.
    public func setReminderTimesMinutes(_ times: [Int]) throws {
        guard times.allSatisfy(NotificationSchedule.isValidMinute) else {
            throw SettingsError.invalidReminderTime
        }

        try updateNotificationPreferences { settings in
            settings.reminderTimesMinutes = times
            settings.routineScheduleMigrated = true
        }
    }

    public func setActiveWeekdaysMask(_ mask: Int) throws {
        guard (0...NotificationWeekdays.allBits).contains(mask) else {
            throw SettingsError.invalidWeekdays
        }

        try updateNotificationPreferences { settings in
            settings.activeWeekdaysMask = mask
            settings.routineScheduleMigrated = true
        }
    }

    public func setRoutineReminderDailyCap(_ cap: Int) throws {
        guard (1...3).contains(cap) else {
            throw SettingsError.invalidDailyCap
        }

        try updateNotificationPreferences { $0.routineReminderDailyCap = cap }
    }

    public func setQuietHoursEnabled(_ enabled: Bool) throws {
        try updateNotificationPreferences { $0.quietHoursEnabled = enabled }
    }

    public func setQuietHours(startMinutes: Int, endMinutes: Int) throws {
        guard NotificationSchedule.isValidMinute(startMinutes),
            NotificationSchedule.isValidMinute(endMinutes)
        else {
            throw SettingsError.invalidQuietHours
        }

        try updateNotificationPreferences { settings in
            settings.quietHoursStartMinutes = startMinutes
            settings.quietHoursEndMinutes = endMinutes
        }
    }

    /// The threshold shares the display currency's minor units. Zero disables the alert.
    public func setLargeTransactionThresholdMinor(_ minorUnits: Int64) throws {
        guard minorUnits >= 0 else {
            throw SettingsError.invalidThreshold
        }

        let settings = try settingsRow()
        settings.largeTransactionThresholdMinor = minorUnits
        try commit(settings)
    }

    /// Recorded by `NotificationService` after each scheduling pass.
    public func setLastNotificationScanAt(_ date: Date?) throws {
        let settings = try settingsRow()
        settings.lastNotificationScanAt = date
        try commit(settings)
    }

    /// Applies to messages ingested from now on.
    ///
    /// Existing entries keep whatever they stored.
    public func setKeepRawMessages(_ keep: Bool) throws {
        let settings = try settingsRow()
        settings.keepRawMessages = keep
        try commit(settings)
    }

    private func updateNotificationPreferences(_ update: (AppSettings) -> Void) throws {
        let settings = try settingsRow()
        update(settings)
        try commit(settings)
    }

    private func settingsRow() throws -> AppSettings {
        if let settings {
            return settings
        }

        var descriptor = FetchDescriptor<AppSettings>()
        descriptor.fetchLimit = 1

        if let existing = try context.fetch(descriptor).first {
            settings = existing
            return existing
        }

        let created = AppSettings()
        context.insert(created)
        return created
    }

    private func commit(_ settings: AppSettings) throws {
        try context.save()
        self.settings = settings
        ManotiNotifications.postDataChanged()
    }
}
