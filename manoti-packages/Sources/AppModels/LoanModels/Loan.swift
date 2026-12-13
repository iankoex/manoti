//
//  Loan.swift
//  AppModels
//

import Foundation
import SwiftData

/// A loan the user gave or received.
///
/// Cash moves through ordinary `LedgerEntry` rows linked here; the outstanding balance is
/// always derived and never stored.
@Model
public final class Loan {
    public var id: UUID = UUID()
    public var directionRaw: String = LoanDirection.lent.rawValue
    public var counterparty: String = ""
    public var principalMinor: Int64 = 0
    public var currencyCode: String = CurrencyCatalog.defaultCurrency.code
    public var startedAt: Date = Date()
    public var dueAt: Date?
    public var note: String = ""
    public var statusRaw: String = LoanStatus.open.rawValue
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var isSoftDeleted: Bool = false

    @Relationship(deleteRule: .nullify, inverse: \LedgerEntry.loan)
    public var entries: [LedgerEntry]?

    public init(
        direction: LoanDirection,
        counterparty: String,
        principalMinor: Int64,
        currencyCode: String = CurrencyCatalog.defaultCurrency.code,
        startedAt: Date = Date(),
        dueAt: Date? = nil,
        note: String = ""
    ) {
        self.id = UUID()
        self.directionRaw = direction.rawValue
        self.counterparty = counterparty
        self.principalMinor = principalMinor
        self.currencyCode = currencyCode
        self.startedAt = startedAt
        self.dueAt = dueAt
        self.note = note
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    public var direction: LoanDirection {
        get { LoanDirection(rawValue: directionRaw) ?? .lent }
        set { directionRaw = newValue.rawValue }
    }

    public var status: LoanStatus {
        get { LoanStatus(rawValue: statusRaw) ?? .open }
        set { statusRaw = newValue.rawValue }
    }

    public var currency: Currency {
        CurrencyCatalog.currency(for: currencyCode)
    }

    /// Posted principal entries for this loan, in chronological order.
    ///
    /// Same timestamp entries fall back to `createdAt` and then the id so the order is stable.
    public var principalEntries: [LedgerEntry] {
        let principalKind: LedgerEntryKind = direction == .lent ? .loanOut : .loanIn

        return (entries ?? [])
            .filter { $0.kind == principalKind && !$0.isSoftDeleted }
            .sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt {
                    return lhs.occurredAt < rhs.occurredAt
                }

                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }

                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    /// The earliest posted principal entry, which carries the original "Loan" label.
    public var firstPrincipalEntry: LedgerEntry? {
        principalEntries.first
    }

    /// Money put into the loan, from its posted principal entries. Falls back to the stored
    /// `principalMinor` for a loan made before entries were linked.
    public var fundedMinor: Int64 {
        LoanBalance.fundedMinor(for: self)
    }

    /// Money repaid so far, from its posted repayment entries.
    public var repaidMinor: Int64 {
        LoanBalance.repaidMinor(for: self)
    }

    public var outstandingMinor: Int64 {
        LoanBalance.outstandingMinor(for: self)
    }

    public var outstanding: Money {
        Money(minorUnits: outstandingMinor, currency: currency)
    }

    /// Fees paid to move the loan's cash, from its posted entries. Fees are a cost of the
    /// movement, so they never enter funded, repaid or outstanding.
    public var feesMinor: Int64 {
        (entries ?? [])
            .filter { !$0.isSoftDeleted }
            .reduce(into: Int64(0)) { total, entry in
                total += entry.feeMinor
            }
    }

    public var fees: Money {
        Money(minorUnits: feesMinor, currency: currency)
    }
}
