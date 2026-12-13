//
//  LoanFeeTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Loan fees")
struct LoanFeeTests {
    private struct Services {
        let accounts: AccountService
        let loans: LoanService
        let context: ModelContext
    }

    private func makeServices() throws -> Services {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        return Services(
            accounts: AccountService(context: context),
            loans: LoanService(context: context),
            context: context
        )
    }

    private func pendingEntry(
        kind: LedgerEntryKind,
        amountMinor: Int64,
        account: Account,
        in context: ModelContext
    ) -> LedgerEntry {
        let entry = LedgerEntry(
            kind: kind,
            amountMinor: amountMinor,
            currencyCode: account.currencyCode,
            occurredAt: Date(timeIntervalSince1970: 1_790_000_000),
            payee: "Brenda",
            source: .message
        )
        entry.account = account
        entry.status = .needsReview
        context.insert(entry)
        entry.attachSingleLine(category: nil, in: context)
        return entry
    }

    @Test("Lending with a fee moves the fee out but only funds the principal")
    func lendWithFee() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        let loan = try services.loans.create(
            direction: .lent,
            counterparty: "Brenda",
            principalMinor: 100_000,
            account: account,
            feeMinor: 2_000
        )

        #expect(account.balance.minorUnits == 398_000)
        #expect(loan.entries?.first?.feeMinor == 2_000)
        #expect(loan.fundedMinor == 100_000)
        #expect(loan.repaidMinor == 0)
        #expect(loan.outstandingMinor == 100_000)
        #expect(loan.feesMinor == 2_000)
        #expect(loan.fees == Money(minorUnits: 2_000, currency: loan.currency))
    }

    @Test("Borrowing with a fee receives less cash but owes the principal")
    func borrowWithFee() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)

        let loan = try services.loans.create(
            direction: .borrowed,
            counterparty: "Brian",
            principalMinor: 100_000,
            account: account,
            feeMinor: 2_000
        )

        #expect(account.balance.minorUnits == 148_000)
        #expect(loan.entries?.first?.feeMinor == 2_000)
        #expect(loan.outstandingMinor == 100_000)
        #expect(loan.feesMinor == 2_000)
    }

    @Test("Extra principal with a fee adds only the amount to the loan")
    func increaseWithFee() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account,
            feeMinor: 2_000)

        let topUp = try services.loans.addPrincipal(
            to: loan, amountMinor: 25_000, account: account, feeMinor: 500)

        #expect(topUp.feeMinor == 500)
        #expect(account.balance.minorUnits == 372_500)
        #expect(loan.fundedMinor == 125_000)
        #expect(loan.outstandingMinor == 125_000)
        #expect(loan.feesMinor == 2_500)
    }

    @Test("A repayment fee costs cash without reducing the receivable")
    func repaymentWithFee() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let repayment = try services.loans.addRepayment(
            to: loan, amountMinor: 40_000, account: account, feeMinor: 500)

        #expect(repayment.feeMinor == 500)
        #expect(account.balance.minorUnits == 439_500)
        #expect(loan.repaidMinor == 40_000)
        #expect(loan.outstandingMinor == 60_000)
        #expect(loan.feesMinor == 500)
    }

    @Test("A fee on the final repayment does not prevent settlement")
    func finalRepaymentWithFeeSettles() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let repayment = try services.loans.addRepayment(
            to: loan, amountMinor: 100_000, account: account, feeMinor: 500)

        #expect(repayment.feeMinor == 500)
        #expect(loan.outstandingMinor == 0)
        #expect(loan.status == .settled)
        #expect(account.balance.minorUnits == 49_500)
        #expect(loan.feesMinor == 500)
    }

    @Test("A negative fee is rejected and stores nothing")
    func negativeFeeRejected() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        #expect(throws: LoanError.invalidFee) {
            try services.loans.create(
                direction: .lent,
                counterparty: "Brian",
                principalMinor: 50_000,
                account: account,
                feeMinor: -1
            )
        }
        #expect(throws: LoanError.invalidFee) {
            try services.loans.addPrincipal(
                to: loan, amountMinor: 10_000, account: account, feeMinor: -1)
        }
        #expect(throws: LoanError.invalidFee) {
            try services.loans.addRepayment(
                to: loan, amountMinor: 10_000, account: account, feeMinor: -1)
        }

        #expect(try services.loans.fetchLoans().count == 1)
        #expect(loan.entries?.count == 1)
        #expect(loan.fundedMinor == 100_000)
        #expect(loan.repaidMinor == 0)
        #expect(account.balance.minorUnits == 400_000)
    }

    @Test("An incoming fee above the amount is rejected but an outgoing one is accepted")
    func feeAboveAmountRules() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        #expect(throws: LoanError.feeExceedsAmount) {
            try services.loans.create(
                direction: .borrowed,
                counterparty: "Brian",
                principalMinor: 10_000,
                account: account,
                feeMinor: 10_001
            )
        }
        #expect(try services.loans.fetchLoans().isEmpty)

        // Outgoing money may cost more in fees than the principal itself.
        let lent = try services.loans.create(
            direction: .lent,
            counterparty: "Brenda",
            principalMinor: 10_000,
            account: account,
            feeMinor: 10_001
        )
        #expect(lent.entries?.first?.feeMinor == 10_001)
        #expect(account.balance.minorUnits == 479_999)

        let borrowing = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        #expect(throws: LoanError.feeExceedsAmount) {
            try services.loans.addRepayment(
                to: lent, amountMinor: 5_000, account: account, feeMinor: 5_001)
        }
        // .loanRepaymentOut is outgoing, so the same fee is accepted.
        let repayment = try services.loans.addRepayment(
            to: borrowing, amountMinor: 5_000, account: account, feeMinor: 5_001)
        #expect(repayment.feeMinor == 5_001)
    }

    @Test("Converting an entry with a fee keeps its identity and funds only the amount")
    func convertWithFee() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let entry = pendingEntry(kind: .expense, amountMinor: 100_000, account: account, in: services.context)
        let originalID = entry.id
        try services.context.save()

        let loan = try services.loans.convert(
            entry: entry,
            action: .lendOrBorrow,
            loan: nil,
            direction: .lent,
            counterparty: "Brenda",
            amountMinor: 100_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: "",
            feeMinor: 2_000
        )

        #expect(entry.id == originalID)
        #expect(entry.feeMinor == 2_000)
        #expect(entry.kind == .loanOut)
        #expect(loan.principalMinor == 100_000)
        #expect(loan.fundedMinor == 100_000)
        #expect(loan.outstandingMinor == 100_000)
        #expect(loan.feesMinor == 2_000)
        #expect(account.balance.minorUnits == 398_000)
    }

    @Test("A convert fee is validated before lines are removed")
    func convertFeeValidatedBeforeMutation() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let entry = pendingEntry(kind: .expense, amountMinor: 100_000, account: account, in: services.context)
        try services.context.save()

        #expect(throws: LoanError.invalidFee) {
            try services.loans.convert(
                entry: entry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 100_000,
                account: account,
                occurredAt: entry.occurredAt,
                note: "",
                feeMinor: -1
            )
        }

        #expect(entry.kind == .expense)
        #expect(entry.loan == nil)
        #expect(entry.feeMinor == 0)
        #expect(entry.orderedLines.count == 1)

        #expect(throws: LoanError.feeExceedsAmount) {
            try services.loans.convert(
                entry: entry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .borrowed,
                counterparty: "Brian",
                amountMinor: 100_000,
                account: account,
                occurredAt: entry.occurredAt,
                note: "",
                feeMinor: 100_001
            )
        }

        #expect(entry.kind == .expense)
        #expect(entry.loan == nil)
        #expect(entry.orderedLines.count == 1)
        #expect(try services.loans.fetchLoans().isEmpty)
    }

    @Test("Deleting a loan reverses the amount and the fee")
    func deleteReversesFee() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent,
            counterparty: "Brenda",
            principalMinor: 100_000,
            account: account,
            feeMinor: 2_000
        )

        #expect(account.balance.minorUnits == 398_000)

        try services.loans.delete(loan)

        #expect(account.balance.minorUnits == 500_000)
        #expect(loan.feesMinor == 0)
    }

    @Test("Fees sum only posted entries")
    func feesIgnoreSoftDeletedEntries() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent,
            counterparty: "Brenda",
            principalMinor: 100_000,
            account: account,
            feeMinor: 2_000
        )
        let topUp = try services.loans.addPrincipal(
            to: loan, amountMinor: 25_000, account: account, feeMinor: 500)

        #expect(loan.feesMinor == 2_500)

        topUp.isSoftDeleted = true
        try services.context.save()

        #expect(loan.feesMinor == 2_000)
        #expect(loan.fundedMinor == 100_000)
    }

    @Test("Every loan error has a user-facing description")
    func errorDescriptions() {
        #expect(LoanError.invalidFee.errorDescription?.isEmpty == false)
        #expect(LoanError.feeExceedsAmount.errorDescription?.isEmpty == false)

        let all: [LoanError] = [
            .invalidAmount, .invalidCounterparty, .archivedAccount, .currencyMismatch,
            .overpayment, .deletedLoan, .alreadyLinked, .unsupportedEntry, .missingLoan,
            .invalidFee, .feeExceedsAmount,
        ]
        for error in all {
            #expect(error.errorDescription?.isEmpty == false)
        }
    }
}
