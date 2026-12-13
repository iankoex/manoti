//
//  LoanBalance.swift
//  AppModels
//

import Foundation

/// Funded is the principal the loan carries, repaid is what has come back, and outstanding is
/// the difference between them.
///
/// Principal and repayments both come from linked entries, so extra principal can be added to a
/// loan without splitting its history. `principalMinor` always holds the original amount: when a
/// principal entry already represents it, only the other entries are added; otherwise the stored
/// amount has no entry (a legacy loan) and every entry is added on top of it. The original entry
/// is identified by amount and by occurring at `startedAt` (with a sub-second tolerance for date
/// storage), so a top-up of the same amount on another date still counts. A fee on a repayment is
/// a cost of moving the money, not principal, so only `amountMinor` reduces the balance.
nonisolated public enum LoanBalance {
    /// Money put into the loan: the stored original plus any principal entries that are not
    /// already represented by it.
    public static func fundedMinor(for loan: Loan) -> Int64 {
        let entries = loan.principalEntries

        guard !entries.isEmpty else {
            return loan.principalMinor
        }

        let originalEntryID = entries.first {
            $0.amountMinor == loan.principalMinor
                && abs($0.occurredAt.timeIntervalSince(loan.startedAt)) < 1
        }?.id
        let entriesMinor = entries
            .filter { $0.id != originalEntryID }
            .reduce(into: Int64(0)) { total, entry in
                total += entry.amountMinor
            }

        return loan.principalMinor + entriesMinor
    }

    /// Money repaid so far, from the posted repayment entries.
    public static func repaidMinor(for loan: Loan) -> Int64 {
        let repaymentKind: LedgerEntryKind = loan.direction == .lent ? .loanRepaymentIn : .loanRepaymentOut

        return (loan.entries ?? [])
            .filter { $0.kind == repaymentKind && !$0.isSoftDeleted }
            .reduce(into: Int64(0)) { total, entry in
                total += entry.amountMinor
            }
    }

    public static func outstandingMinor(for loan: Loan) -> Int64 {
        max(0, fundedMinor(for: loan) - repaidMinor(for: loan))
    }
}
