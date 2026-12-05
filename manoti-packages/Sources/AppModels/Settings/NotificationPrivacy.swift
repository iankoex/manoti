//
//  NotificationPrivacy.swift
//  AppModels
//

import Foundation

/// How much detail Manoti writes into a local notification.
///
/// This is a Manoti preference only. iOS "Show Previews" remains authoritative for what
/// appears on the Lock Screen, and Manoti cannot override it.
nonisolated public enum NotificationPrivacyLevel: String, CaseIterable, Codable, Sendable, Identifiable {
    /// No payee or merchant name, and no amount.
    case `private` = "private"
    /// Payee or merchant is visible, but amounts are hidden.
    case merchantOnly = "merchantOnly"
    /// Payee, merchant and amount are visible.
    case full = "full"

    public var id: String { rawValue }

    public static let defaultLevel: NotificationPrivacyLevel = .private

    public var displayName: String {
        switch self {
            case .`private`: "Private"
            case .merchantOnly: "Merchant only"
            case .full: "Full details"
        }
    }

    public var detail: String {
        switch self {
            case .`private`:
                "No merchant or amount. For example, \"A transaction needs review.\""
            case .merchantOnly:
                "Shows the merchant, but hides the amount."
            case .full:
                "Shows the merchant and the amount. This is Manoti's most detailed text."
        }
    }

    public var showsMerchant: Bool {
        self != .`private`
    }

    public var showsAmount: Bool {
        self == .full
    }
}

/// How Manoti delivers alerts for ordinary captured transactions.
///
/// Review alerts and large-transaction alerts are separate choices and are not affected by
/// this mode.
nonisolated public enum TransactionAlertDeliveryMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// No ordinary transaction alerts, and no transaction digest.
    case off
    /// One alert per ledger entry, up to a daily cap. Overflow becomes a digest.
    case individual
    /// New transactions are combined into one digest at the next reminder time.
    case digest

    public var id: String { rawValue }

    public static let defaultMode: TransactionAlertDeliveryMode = .off
    public static let defaultDailyCap = 3
    public static let dailyCapRange = 1...10

    public var displayName: String {
        switch self {
            case .off: "Off"
            case .individual: "One per transaction"
            case .digest: "Digest at reminder times"
        }
    }

    public var detail: String {
        switch self {
            case .off:
                "No per-transaction alerts. Review and large-transaction alerts can still be enabled."
            case .individual:
                "One Manoti alert per transaction up to your daily limit. Extra transactions wait for the next reminder digest."
            case .digest:
                "New transactions are combined into one summary at your next selected reminder time."
        }
    }

    public static func clampedDailyCap(_ value: Int) -> Int {
        min(dailyCapRange.upperBound, max(dailyCapRange.lowerBound, value))
    }
}
