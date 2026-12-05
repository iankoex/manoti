//
//  AppSettings.swift
//  AppModels
//

import Foundation
import SwiftData

@Model
public final class AppSettings {
    /// 12% gross reinvestment by default; projections net this by withholding tax.
    public static let defaultReinvestmentRateBasisPoints = 1200
    /// 10% withholding tax by default.
    public static let defaultWithholdingTaxBasisPoints = 1000

    public var id: UUID = UUID()
    public var displayCurrencyCode: String = CurrencyCatalog.defaultCurrency.code
    public var weekStartsOn: Int = 2
    public var lockEnabled: Bool = false
    public var lockAfterSeconds: Int = 60
    public var notificationsEnabled: Bool = false
    /// New installs choose each category explicitly; these are not enabled by default.
    public var dailyReminderEnabled: Bool = false
    public var inboxReminderEnabled: Bool = false
    public var weeklySummaryEnabled: Bool = false
    public var budgetAlertsEnabled: Bool = false
    public var largeTransactionAlertsEnabled: Bool = false
    /// Explicit opt-in: one Manoti alert for each newly captured transaction.
    public var everyTransactionAlertsEnabled: Bool = false
    /// Explicit opt-in: alert only when a captured transaction needs the user's attention.
    public var transactionReviewAlertsEnabled: Bool = false
    /// How ordinary captured transactions are delivered. Stored as a raw string so an unknown
    /// value from a newer build degrades to the safe "off" behaviour.
    public var transactionAlertDeliveryModeRaw: String =
        TransactionAlertDeliveryMode.defaultMode.rawValue
    /// Maximum individual transaction alerts per local day. Range 1...10.
    public var transactionAlertDailyCap: Int = TransactionAlertDeliveryMode.defaultDailyCap
    /// False on a row created before Phase 4, so the first load can migrate the old
    /// every-transaction flag exactly once.
    public var transactionDeliveryMigrated: Bool = false
    /// How much detail appears in notification text. Stored as a raw string for the same reason
    /// as the delivery mode.
    public var notificationPrivacyLevelRaw: String =
        NotificationPrivacyLevel.defaultLevel.rawValue
    /// Routine reminder times in minutes after local midnight, serialised as a sorted CSV list.
    /// A stored string keeps the SwiftData schema light and makes migrations explicit.
    public var reminderTimesMinutesCSV: String = ""
    /// Bitmask using Foundation weekday numbering: Sunday is bit 0, Saturday is bit 6.
    public var activeWeekdaysMask: Int = NotificationWeekdays.everyDay.rawValue
    /// Maximum number of routine check notifications per day: 1, 2, or 3.
    public var routineReminderDailyCap: Int = 1
    public var quietHoursEnabled: Bool = false
    public var quietHoursStartMinutes: Int = NotificationSchedule.defaultQuietHoursStartMinutes
    public var quietHoursEndMinutes: Int = NotificationSchedule.defaultQuietHoursEndMinutes
    /// False on a row created before Phase 3, so the first load can derive one evening time.
    public var routineScheduleMigrated: Bool = false
    public var privacyModeEnabled: Bool = false
    public var largeTransactionThresholdMinor: Int64 = 0
    /// Device-local baseline. Entries created before it are history, not new alerts.
    public var notificationBaselineAt: Date?
    public var lastNotificationScanAt: Date?
    public var keepRawMessages: Bool = true
    public var categoryKindsMigrated: Bool = false
    public var categoryKindsRepaired: Bool = false
    public var lastBackupAt: Date?
    /// Last time the post-write pipeline completed (outbox, settlement, notifications, widget).
    public var lastMaintenanceAt: Date?
    public var reinvestmentRateBasisPoints: Int = AppSettings.defaultReinvestmentRateBasisPoints
    public var withholdingTaxBasisPoints: Int = AppSettings.defaultWithholdingTaxBasisPoints

    public init() {
        self.id = UUID()
        // New installs start with an evening reminder time selected, but every category
        // remains off until the person opts in.
        self.reminderTimesMinutesCSV = NotificationSchedule.serializeReminderTimes(
            NotificationSchedule.defaultReminderTimes
        )
        self.routineScheduleMigrated = true
        self.transactionDeliveryMigrated = true
    }

    public var displayCurrency: Currency {
        CurrencyCatalog.currency(for: displayCurrencyCode)
    }

    /// Routine reminder times in minutes after local midnight.
    public var reminderTimesMinutes: [Int] {
        get { NotificationSchedule.parseReminderTimes(reminderTimesMinutesCSV) }
        set { reminderTimesMinutesCSV = NotificationSchedule.serializeReminderTimes(newValue) }
    }

    /// The active weekdays for routine reminders.
    public var activeWeekdays: NotificationWeekdays {
        get { NotificationWeekdays(rawValue: activeWeekdaysMask) }
        set { activeWeekdaysMask = newValue.rawValue & NotificationWeekdays.allBits }
    }

    public var routineReminderDailyCapClamped: Int {
        min(3, max(1, routineReminderDailyCap))
    }

    /// The configured ordinary-transaction delivery mode.
    public var transactionAlertDeliveryMode: TransactionAlertDeliveryMode {
        get { TransactionAlertDeliveryMode(rawValue: transactionAlertDeliveryModeRaw) ?? .off }
        set { transactionAlertDeliveryModeRaw = newValue.rawValue }
    }

    public var transactionAlertDailyCapClamped: Int {
        TransactionAlertDeliveryMode.clampedDailyCap(transactionAlertDailyCap)
    }

    /// The configured notification detail level. Privacy Mode still forces private text when
    /// it is enabled; the service applies that override when it builds notification content.
    public var notificationPrivacyLevel: NotificationPrivacyLevel {
        get { NotificationPrivacyLevel(rawValue: notificationPrivacyLevelRaw) ?? .private }
        set { notificationPrivacyLevelRaw = newValue.rawValue }
    }

    /// True when the old every-transaction flag maps to an individual-alert delivery mode.
    ///
    /// A row that predates Phase 4 starts with `transactionDeliveryMigrated == false`. New
    /// installs set it to true in `init`, so they are not affected by the legacy flag.
    @discardableResult
    public func migrateTransactionDeliveryIfNeeded() -> Bool {
        guard !transactionDeliveryMigrated else {
            return false
        }

        transactionAlertDeliveryMode = everyTransactionAlertsEnabled ? .individual : .off
        transactionDeliveryMigrated = true
        return true
    }

    /// Adds the Phase 3 defaults to a row that predates the configurable routine schedule.
    ///
    /// The old fixed times were 20:00 for the daily check-in and 19:00 for the Inbox
    /// reminder. Existing users keep one evening time rather than suddenly receiving an
    /// extra check. A row with both reminders enabled keeps the daily time.
    @discardableResult
    public func migrateRoutineScheduleIfNeeded() -> Bool {
        guard !routineScheduleMigrated else {
            return false
        }

        let migratedTimes: [Int]

        if dailyReminderEnabled {
            migratedTimes = [NotificationSchedule.eveningMinutes]
        } else if inboxReminderEnabled {
            migratedTimes = [NotificationSchedule.legacyInboxMinutes]
        } else {
            migratedTimes = NotificationSchedule.defaultReminderTimes
        }

        reminderTimesMinutes = migratedTimes
        routineScheduleMigrated = true
        return true
    }
}

/// The kinds of Manoti alert that have a durable delivery identity.
nonisolated public enum NotificationAlertKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case everyTransaction
    case transactionReview
    case largeTransaction
    case transactionDigest
    case budgetWarning
    case budgetOver

    public var id: String { rawValue }

    public var isTransactionAlert: Bool {
        self == .everyTransaction || self == .transactionReview || self == .largeTransaction
            || self == .transactionDigest
    }
}

/// The lifecycle of one alert identity. Scheduling is the durable "already alerted" signal;
/// delivered and cancelled are retained so a later refresh can explain what happened.
nonisolated public enum NotificationAlertState: String, CaseIterable, Codable, Sendable {
    case scheduled
    case delivered
    case cancelled
}

/// A device-local record of one logical Manoti alert.
///
/// Transaction identity is always a `LedgerEntry.id`. The record deliberately has no
/// relationship to the entry: deleting or restoring an entry must not silently replay an alert,
/// and a backup can carry the row without depending on SwiftData's internal object identity.
@Model
public final class NotificationAlertRecord {
    public var id: UUID = UUID()
    /// Stable logical key, for example `largeTransaction:<entry UUID>`.
    public var identityKey: String = ""
    public var kindRaw: String = NotificationAlertKind.everyTransaction.rawValue
    public var requestIdentifier: String = ""
    public var stateRaw: String = NotificationAlertState.scheduled.rawValue
    public var scheduledAt: Date = Date()
    public var entryID: UUID?
    public var envelopeID: UUID?

    public init(
        identityKey: String,
        kind: NotificationAlertKind,
        requestIdentifier: String,
        state: NotificationAlertState = .scheduled,
        scheduledAt: Date = Date(),
        entryID: UUID? = nil,
        envelopeID: UUID? = nil
    ) {
        self.id = UUID()
        self.identityKey = identityKey
        self.kindRaw = kind.rawValue
        self.requestIdentifier = requestIdentifier
        self.stateRaw = state.rawValue
        self.scheduledAt = scheduledAt
        self.entryID = entryID
        self.envelopeID = envelopeID
    }

    public var kind: NotificationAlertKind {
        get { NotificationAlertKind(rawValue: kindRaw) ?? .everyTransaction }
        set { kindRaw = newValue.rawValue }
    }

    public var state: NotificationAlertState {
        get { NotificationAlertState(rawValue: stateRaw) ?? .scheduled }
        set { stateRaw = newValue.rawValue }
    }
}
