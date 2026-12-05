//
//  NotificationLargeEntry.swift
//  AppServices
//

import AppModels
import Foundation

/// The newest posted expense discovered since the previous scheduling pass.
nonisolated public struct NotificationLargeEntry: Sendable, Equatable {
    public var entryID: UUID
    public var amountMinor: Int64
    public var currencyCode: String
    public var payee: String
    public var occurredAt: Date

    public init(entryID: UUID, amountMinor: Int64, currencyCode: String, payee: String, occurredAt: Date) {
        self.entryID = entryID
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.payee = payee
        self.occurredAt = occurredAt
    }
}

/// One newly captured transaction candidate. `entryID` is the only alert identity.
///
/// `amountMinor` and `currencyCode` are already converted into the user's display currency so
/// the planner can compare the large-transaction threshold without touching the store.
nonisolated public struct NotificationEntry: Sendable, Equatable, Identifiable {
    public var entryID: UUID
    public var kind: LedgerEntryKind
    public var status: LedgerEntryStatus
    public var amountMinor: Int64
    public var currencyCode: String
    public var payee: String
    public var occurredAt: Date
    /// Used to order the daily individual-alert quota deterministically.
    public var createdAt: Date
    /// Large alerts stay expenses-only and never cover a linked transfer, loan or investment.
    public var isLargeEligible: Bool

    public var id: UUID { entryID }

    public init(
        entryID: UUID,
        kind: LedgerEntryKind,
        status: LedgerEntryStatus,
        amountMinor: Int64,
        currencyCode: String,
        payee: String,
        occurredAt: Date,
        createdAt: Date? = nil,
        isLargeEligible: Bool
    ) {
        self.entryID = entryID
        self.kind = kind
        self.status = status
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.payee = payee
        self.occurredAt = occurredAt
        self.createdAt = createdAt ?? occurredAt
        self.isLargeEligible = isLargeEligible
    }
}
