//
//  NotificationPreferences.swift
//  AppServices
//

import AppModels
import Foundation

/// Everything the planner needs to decide whether a notification should exist.
///
/// These are scalars copied from `AppSettings` at refresh time, so planning stays pure and
/// does not touch the store.
nonisolated public struct NotificationPreferences: Sendable, Equatable {
    public var masterEnabled: Bool
    public var dailyReminderEnabled: Bool
    public var inboxReminderEnabled: Bool
    public var weeklySummaryEnabled: Bool
    public var budgetAlertsEnabled: Bool
    public var largeTransactionAlertsEnabled: Bool
    public var transactionReviewAlertsEnabled: Bool
    /// How much merchant and amount detail notification text may include.
    public var privacyLevel: NotificationPrivacyLevel
    /// How ordinary captured transactions are delivered.
    public var transactionDeliveryMode: TransactionAlertDeliveryMode
    /// Maximum individual transaction alerts per local day.
    public var transactionAlertDailyCap: Int
    public var displayCurrency: Currency
    public var largeTransactionThresholdMinor: Int64
    /// Selected routine check times in minutes after local midnight.
    public var reminderTimesMinutes: [Int] = NotificationSchedule.defaultReminderTimes
    /// Foundation weekday bitmask for routine reminders.
    public var activeWeekdaysMask: Int = NotificationWeekdays.everyDay.rawValue
    /// Maximum number of routine checks scheduled per day.
    public var routineReminderDailyCap: Int = 1
    public var quietHoursEnabled: Bool = false
    public var quietHoursStartMinutes: Int = NotificationSchedule.defaultQuietHoursStartMinutes
    public var quietHoursEndMinutes: Int = NotificationSchedule.defaultQuietHoursEndMinutes

    public init(
        masterEnabled: Bool = true,
        dailyReminderEnabled: Bool = true,
        inboxReminderEnabled: Bool = true,
        weeklySummaryEnabled: Bool = true,
        budgetAlertsEnabled: Bool = true,
        largeTransactionAlertsEnabled: Bool = true,
        transactionReviewAlertsEnabled: Bool = false,
        privacyLevel: NotificationPrivacyLevel = .private,
        transactionDeliveryMode: TransactionAlertDeliveryMode = .off,
        transactionAlertDailyCap: Int = TransactionAlertDeliveryMode.defaultDailyCap,
        displayCurrency: Currency = CurrencyCatalog.defaultCurrency,
        largeTransactionThresholdMinor: Int64 = 0,
        reminderTimesMinutes: [Int] = NotificationSchedule.defaultReminderTimes,
        activeWeekdaysMask: Int = NotificationWeekdays.everyDay.rawValue,
        routineReminderDailyCap: Int = 1,
        quietHoursEnabled: Bool = false,
        quietHoursStartMinutes: Int = NotificationSchedule.defaultQuietHoursStartMinutes,
        quietHoursEndMinutes: Int = NotificationSchedule.defaultQuietHoursEndMinutes
    ) {
        self.masterEnabled = masterEnabled
        self.dailyReminderEnabled = dailyReminderEnabled
        self.inboxReminderEnabled = inboxReminderEnabled
        self.weeklySummaryEnabled = weeklySummaryEnabled
        self.budgetAlertsEnabled = budgetAlertsEnabled
        self.largeTransactionAlertsEnabled = largeTransactionAlertsEnabled
        self.transactionReviewAlertsEnabled = transactionReviewAlertsEnabled
        self.privacyLevel = privacyLevel
        self.transactionDeliveryMode = transactionDeliveryMode
        self.transactionAlertDailyCap = transactionAlertDailyCap
        self.displayCurrency = displayCurrency
        self.largeTransactionThresholdMinor = largeTransactionThresholdMinor
        self.reminderTimesMinutes = reminderTimesMinutes
        self.activeWeekdaysMask = activeWeekdaysMask
        self.routineReminderDailyCap = routineReminderDailyCap
        self.quietHoursEnabled = quietHoursEnabled
        self.quietHoursStartMinutes = quietHoursStartMinutes
        self.quietHoursEndMinutes = quietHoursEndMinutes
    }
}
