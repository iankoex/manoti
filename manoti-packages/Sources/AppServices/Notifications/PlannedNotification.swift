//
//  PlannedNotification.swift
//  AppServices
//

import Foundation

/// A notification the planner wants scheduled. Stable identifiers let a refresh replace a
/// previous request rather than stack duplicates.
nonisolated public struct PlannedNotification: Sendable, Equatable, Identifiable {
    nonisolated public enum Kind: String, CaseIterable, Sendable, Equatable {
        case routineReminder
        case dailyReminder
        case inboxReminder
        case weeklySummary
        case budgetWarning
        case budgetOver
        case everyTransaction
        case transactionReview
        case largeTransaction
        case transactionDigest

        public var isTransactionAlert: Bool {
            self == .everyTransaction || self == .transactionReview || self == .largeTransaction
                || self == .transactionDigest
        }
    }

    public let identifier: String
    public let title: String
    public let body: String
    public let fireDate: Date
    public let kind: Kind
    /// Explicitly one-shot by default. Routine reminders must never repeat stale text.
    public let repeats: Bool
    /// Present on transaction alerts. This is always `LedgerEntry.id`, never a message identity.
    public let entryID: UUID?
    /// Present on a digest. Every ledger entry covered by the digest, used to record delivery.
    public let digestEntryIDs: [UUID]
    /// The in-app destination a tap should open.
    public let route: String?

    /// Present on budget alerts so the service can record the period that fired.
    public let budgetEnvelopeID: UUID?
    public let budgetThresholdPercent: Int?
    public let budgetPeriodStart: Date?

    public var id: String { identifier }

    public init(
        identifier: String,
        title: String,
        body: String,
        fireDate: Date,
        kind: Kind,
        repeats: Bool = false,
        entryID: UUID? = nil,
        digestEntryIDs: [UUID] = [],
        route: String? = nil,
        budgetEnvelopeID: UUID? = nil,
        budgetThresholdPercent: Int? = nil,
        budgetPeriodStart: Date? = nil
    ) {
        self.identifier = identifier
        self.title = title
        self.body = body
        self.fireDate = fireDate
        self.kind = kind
        self.repeats = repeats
        self.entryID = entryID
        self.digestEntryIDs = digestEntryIDs
        self.route = route
        self.budgetEnvelopeID = budgetEnvelopeID
        self.budgetThresholdPercent = budgetThresholdPercent
        self.budgetPeriodStart = budgetPeriodStart
    }
}
