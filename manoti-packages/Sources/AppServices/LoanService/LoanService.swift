//
//  LoanService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData

public enum LoanError: Error, Equatable {
    case invalidAmount
    case invalidCounterparty
    case archivedAccount
    case currencyMismatch
    case overpayment
    case deletedLoan
    case alreadyLinked
    case unsupportedEntry
    case missingLoan
    case invalidFee
    case feeExceedsAmount
}

extension LoanError: LocalizedError {
    public var errorDescription: String? {
        switch self {
            case .invalidAmount:
                return "Enter an amount greater than zero."
            case .invalidCounterparty:
                return "Enter who the loan is with."
            case .archivedAccount:
                return "That account is archived. Choose an active account."
            case .currencyMismatch:
                return "The account must use the loan's currency."
            case .overpayment:
                return "The repayment is more than the outstanding balance."
            case .deletedLoan:
                return "This loan was deleted."
            case .alreadyLinked:
                return "This entry is already part of a loan or another link."
            case .unsupportedEntry:
                return "This entry can't become a loan."
            case .missingLoan:
                return "Choose the loan this repayment belongs to."
            case .invalidFee:
                return "Enter a fee of zero or more."
            case .feeExceedsAmount:
                return "The fee can't be more than the amount received."
        }
    }
}

/// Creates loans, records repayments and soft-deletes mistakes.
///
/// Every cash movement is an ordinary `LedgerEntry`, so account balances stay the single
/// source of truth.
@Observable
public final class LoanService: Loggable {
    let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public func fetchLoans(includeSettled: Bool = true) throws -> [Loan] {
        var descriptor = FetchDescriptor<Loan>(
            sortBy: [
                SortDescriptor(\Loan.startedAt, order: .reverse),
                SortDescriptor(\Loan.createdAt, order: .reverse),
            ]
        )

        if includeSettled {
            descriptor.predicate = #Predicate<Loan> { !$0.isSoftDeleted }
        } else {
            descriptor.predicate = #Predicate<Loan> { !$0.isSoftDeleted && $0.statusRaw == "open" }
        }

        return try context.fetch(descriptor)
    }

    @discardableResult
    public func create(
        direction: LoanDirection,
        counterparty: String,
        principalMinor: Int64,
        account: Account,
        startedAt: Date = Date(),
        dueAt: Date? = nil,
        note: String = "",
        feeMinor: Int64 = 0
    ) throws -> Loan {
        guard principalMinor > 0 else {
            throw LoanError.invalidAmount
        }

        let kind: LedgerEntryKind = direction == .lent ? .loanOut : .loanIn
        try validateFee(feeMinor, amountMinor: principalMinor, kind: kind)

        let trimmedCounterparty = counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCounterparty.isEmpty else {
            throw LoanError.invalidCounterparty
        }

        guard !account.isArchived else {
            throw LoanError.archivedAccount
        }

        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let loan = Loan(
            direction: direction,
            counterparty: trimmedCounterparty,
            principalMinor: principalMinor,
            currencyCode: account.currencyCode,
            startedAt: startedAt,
            dueAt: dueAt,
            note: trimmedNote
        )
        context.insert(loan)

        let entry = LedgerEntry(
            kind: direction == .lent ? .loanOut : .loanIn,
            amountMinor: principalMinor,
            feeMinor: feeMinor,
            currencyCode: account.currencyCode,
            occurredAt: startedAt,
            payee: trimmedCounterparty,
            note: trimmedNote
        )
        entry.account = account
        entry.loan = loan
        context.insert(entry)

        try context.save()
        ManotiNotifications.postDataChanged()
        log("Created \(direction.rawValue) loan for \(trimmedCounterparty)", level: .info)
        return loan
    }

    @discardableResult
    public func addRepayment(
        to loan: Loan,
        amountMinor: Int64,
        account: Account,
        occurredAt: Date = Date(),
        note: String = "",
        feeMinor: Int64 = 0
    ) throws -> LedgerEntry {
        guard amountMinor > 0 else {
            throw LoanError.invalidAmount
        }

        let kind: LedgerEntryKind = loan.direction == .lent ? .loanRepaymentIn : .loanRepaymentOut
        try validateFee(feeMinor, amountMinor: amountMinor, kind: kind)

        guard !account.isArchived else {
            throw LoanError.archivedAccount
        }

        guard account.currency == loan.currency else {
            throw LoanError.currencyMismatch
        }

        let outstanding = loan.outstandingMinor
        guard amountMinor <= outstanding else {
            throw LoanError.overpayment
        }

        let remaining = outstanding - amountMinor
        let entry = LedgerEntry(
            kind: loan.direction == .lent ? .loanRepaymentIn : .loanRepaymentOut,
            amountMinor: amountMinor,
            feeMinor: feeMinor,
            currencyCode: account.currencyCode,
            occurredAt: occurredAt,
            payee: loan.counterparty,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        entry.account = account
        entry.loan = loan
        context.insert(entry)

        loan.updatedAt = Date()
        if remaining == 0 {
            loan.status = .settled
        }

        try context.save()
        ManotiNotifications.postDataChanged()
        log("Recorded repayment of \(amountMinor) \(loan.currencyCode) for \(loan.counterparty)", level: .info)
        return entry
    }

    /// Records extra principal against an existing loan, so lending or borrowing more later
    /// keeps one history. `principalMinor` keeps the original amount and the entries carry the
    /// increase, so a legacy loan stays readable and repeated increases all count. A settled
    /// loan reopens.
    @discardableResult
    public func addPrincipal(
        to loan: Loan,
        amountMinor: Int64,
        account: Account,
        occurredAt: Date = Date(),
        note: String = "",
        feeMinor: Int64 = 0
    ) throws -> LedgerEntry {
        guard !loan.isSoftDeleted else {
            throw LoanError.deletedLoan
        }

        guard amountMinor > 0 else {
            throw LoanError.invalidAmount
        }

        let principalKind: LedgerEntryKind = loan.direction == .lent ? .loanOut : .loanIn
        try validateFee(feeMinor, amountMinor: amountMinor, kind: principalKind)

        guard !account.isArchived else {
            throw LoanError.archivedAccount
        }

        guard account.currency == loan.currency else {
            throw LoanError.currencyMismatch
        }

        let entry = LedgerEntry(
            kind: principalKind,
            amountMinor: amountMinor,
            feeMinor: feeMinor,
            currencyCode: account.currencyCode,
            occurredAt: occurredAt,
            payee: loan.counterparty,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        entry.account = account
        entry.loan = loan
        context.insert(entry)

        applyPrincipalIncrease(to: loan)

        try context.save()
        ManotiNotifications.postDataChanged()
        log("Added principal of \(amountMinor) \(loan.currencyCode) for \(loan.counterparty)", level: .info)
        return entry
    }

    /// Turns an existing expense or income into loan principal or a repayment in place.
    ///
    /// The message-derived entry keeps its id, raw text, references and dedupe hash. Lines are
    /// removed because a loan has no categories or tags. `loan == nil` creates a new loan;
    /// otherwise the loan's own direction, counterparty and currency are used and the entry is
    /// either extra principal or a repayment.
    @discardableResult
    public func convert(
        entry: LedgerEntry,
        action: LoanLinkAction,
        loan: Loan?,
        direction: LoanDirection,
        counterparty: String,
        amountMinor: Int64,
        account: Account,
        occurredAt: Date,
        note: String,
        dueAt: Date? = nil,
        feeMinor: Int64 = 0
    ) throws -> Loan {
        guard !entry.isSoftDeleted else {
            throw LoanError.unsupportedEntry
        }

        guard entry.loan == nil, entry.transfer == nil, entry.investmentCashFlow == nil else {
            throw LoanError.alreadyLinked
        }

        guard entry.kind == .expense || entry.kind == .income else {
            throw LoanError.unsupportedEntry
        }

        guard amountMinor > 0 else {
            throw LoanError.invalidAmount
        }

        guard !account.isArchived else {
            throw LoanError.archivedAccount
        }

        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedLoan: Loan

        if let loan {
            guard !loan.isSoftDeleted else {
                throw LoanError.deletedLoan
            }

            guard account.currency == loan.currency else {
                throw LoanError.currencyMismatch
            }

            if action == .repayment, amountMinor > loan.outstandingMinor {
                throw LoanError.overpayment
            }

            resolvedLoan = loan
        } else {
            guard action != .repayment else {
                throw LoanError.missingLoan
            }

            let trimmedCounterparty = counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedCounterparty.isEmpty else {
                throw LoanError.invalidCounterparty
            }

            let created = Loan(
                direction: direction,
                counterparty: trimmedCounterparty,
                principalMinor: amountMinor,
                currencyCode: account.currencyCode,
                startedAt: occurredAt,
                dueAt: dueAt,
                note: trimmedNote
            )
            resolvedLoan = created
        }

        let kind: LedgerEntryKind

        switch (action, resolvedLoan.direction) {
            case (.repayment, .lent):
                kind = .loanRepaymentIn
            case (.repayment, .borrowed):
                kind = .loanRepaymentOut
            case (.lendOrBorrow, .lent):
                kind = .loanOut
            case (.lendOrBorrow, .borrowed):
                kind = .loanIn
        }

        // Validate before the new loan is inserted and before the entry loses its lines.
        try validateFee(feeMinor, amountMinor: amountMinor, kind: kind)

        if loan == nil {
            context.insert(resolvedLoan)
        }

        let movedAnchor =
            entry.account?.id != account.id
            || entry.amountMinor != amountMinor
            || entry.feeMinor != feeMinor
            || entry.currencyCode != account.currencyCode
            || entry.occurredAt != occurredAt

        for line in entry.lines ?? [] {
            context.delete(line)
        }

        entry.lines = []
        entry.kind = kind
        entry.amountMinor = amountMinor
        entry.feeMinor = feeMinor
        entry.currencyCode = account.currencyCode
        entry.account = account
        entry.occurredAt = occurredAt
        entry.payee = resolvedLoan.counterparty
        entry.note = trimmedNote
        entry.loan = resolvedLoan

        if movedAnchor {
            entry.balanceAfterMinor = nil
        }

        switch action {
            case .lendOrBorrow:
                // A brand-new loan took its principal in `init`; only an existing loan grows.
                if loan != nil {
                    applyPrincipalIncrease(to: resolvedLoan)
                }
            case .repayment:
                resolvedLoan.updatedAt = Date()
                if resolvedLoan.outstandingMinor == 0 {
                    resolvedLoan.status = .settled
                }
        }

        try context.save()
        ManotiNotifications.postDataChanged()
        log(
            "Converted entry into \(kind.displayName.lowercased()) of \(amountMinor) \(account.currencyCode) for \(resolvedLoan.counterparty)",
            level: .info
        )
        return resolvedLoan
    }

    /// Reopens the loan after an increase. `principalMinor` keeps the original amount; the new
    /// money lives in the principal entries, so repeated increases all count.
    private func applyPrincipalIncrease(to loan: Loan) {
        loan.status = .open
        loan.updatedAt = Date()
    }

    /// Incoming money is reduced by its fee, so the cash received can never go negative.
    private func validateFee(_ feeMinor: Int64, amountMinor: Int64, kind: LedgerEntryKind) throws {
        guard feeMinor >= 0 else {
            throw LoanError.invalidFee
        }

        switch kind {
            case .loanIn, .loanRepaymentIn:
                guard feeMinor <= amountMinor else {
                    throw LoanError.feeExceedsAmount
                }
            default:
                break
        }
    }

    /// Soft-deletes the loan and every linked entry, so the account balance reverses and the
    /// rows can still be recovered by a future undo.
    public func delete(_ loan: Loan) throws {
        guard !loan.isSoftDeleted else {
            return
        }

        loan.isSoftDeleted = true
        loan.updatedAt = Date()

        for entry in loan.entries ?? [] where !entry.isSoftDeleted {
            entry.isSoftDeleted = true
        }

        try context.save()
        ManotiNotifications.postDataChanged()
        log("Deleted loan for \(loan.counterparty)", level: .info)
    }
}
