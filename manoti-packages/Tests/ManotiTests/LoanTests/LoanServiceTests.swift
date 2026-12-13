//
//  LoanServiceTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("LoanService")
struct LoanServiceTests {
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

    @Test("Lending moves cash out and tracks a receivable")
    func lend() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        #expect(account.balance.minorUnits == 400_000)
        #expect(loan.outstandingMinor == 100_000)
        #expect(loan.entries?.count == 1)
        #expect(loan.entries?.first?.kind == .loanOut)
        #expect(loan.entries?.first?.amountMinor == 100_000)
        #expect(loan.entries?.first?.payee == "Brenda")
        #expect(loan.entries?.first?.account?.id == account.id)
        #expect(loan.currency.code == "KES")
    }

    @Test("Borrowing moves cash in and tracks a payable")
    func borrow() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)

        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        #expect(account.balance.minorUnits == 150_000)
        #expect(loan.outstandingMinor == 100_000)
        #expect(loan.entries?.count == 1)
        #expect(loan.entries?.first?.kind == .loanIn)
    }

    @Test("A partial repayment of a borrowed loan reduces cash and outstanding")
    func repayBorrowed() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let repayment = try services.loans.addRepayment(to: loan, amountMinor: 40_000, account: account)

        #expect(account.balance.minorUnits == 110_000)
        #expect(loan.outstandingMinor == 60_000)
        #expect(repayment.kind == .loanRepaymentOut)
        #expect(repayment.loan?.id == loan.id)
        #expect(loan.status == .open)
    }

    @Test("A partial repayment of a lent loan increases cash and reduces the receivable")
    func repayLent() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let repayment = try services.loans.addRepayment(to: loan, amountMinor: 40_000, account: account)

        #expect(account.balance.minorUnits == 440_000)
        #expect(loan.outstandingMinor == 60_000)
        #expect(repayment.kind == .loanRepaymentIn)
        #expect(loan.status == .open)
    }

    @Test("A full repayment settles the loan")
    func fullRepaymentSettles() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        try services.loans.addRepayment(to: loan, amountMinor: 100_000, account: account)

        #expect(loan.outstandingMinor == 0)
        #expect(loan.status == .settled)
        #expect(loan.entries?.count == 2)
        #expect(account.balance.minorUnits == 50_000)
    }

    @Test("Settled loans can be excluded from the list")
    func fetchLoansFiltersSettled() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        let settled = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)
        try services.loans.addRepayment(to: settled, amountMinor: 100_000, account: account)

        try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 50_000, account: account)

        let all = try services.loans.fetchLoans()
        let open = try services.loans.fetchLoans(includeSettled: false)

        #expect(all.count == 2)
        #expect(open.count == 1)
        #expect(open.first?.counterparty == "Brenda")
    }

    @Test("An overpayment is rejected and stores nothing")
    func overpaymentRejected() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        #expect(throws: LoanError.overpayment) {
            try services.loans.addRepayment(to: loan, amountMinor: 100_001, account: account)
        }

        #expect(loan.outstandingMinor == 100_000)
        #expect(loan.entries?.count == 1)
        #expect(account.balance.minorUnits == 150_000)
    }

    @Test("Zero and negative amounts are rejected")
    func invalidAmounts() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        #expect(throws: LoanError.invalidAmount) {
            try services.loans.create(
                direction: .lent, counterparty: "Brenda", principalMinor: 0, account: account)
        }
        #expect(throws: LoanError.invalidAmount) {
            try services.loans.create(
                direction: .lent, counterparty: "Brenda", principalMinor: -5, account: account)
        }

        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        #expect(throws: LoanError.invalidAmount) {
            try services.loans.addRepayment(to: loan, amountMinor: 0, account: account)
        }
        #expect(throws: LoanError.invalidAmount) {
            try services.loans.addRepayment(to: loan, amountMinor: -5, account: account)
        }

        #expect(try services.loans.fetchLoans().count == 1)
    }

    @Test("An empty counterparty is rejected")
    func invalidCounterparty() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        #expect(throws: LoanError.invalidCounterparty) {
            try services.loans.create(
                direction: .lent, counterparty: "", principalMinor: 100_000, account: account)
        }
        #expect(throws: LoanError.invalidCounterparty) {
            try services.loans.create(
                direction: .lent, counterparty: "   ", principalMinor: 100_000, account: account)
        }

        #expect(try services.loans.fetchLoans().isEmpty)
    }

    @Test("Archived accounts cannot lend, borrow or repay")
    func archivedAccountRejected() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        try services.accounts.archive(account)

        #expect(throws: LoanError.archivedAccount) {
            try services.loans.create(
                direction: .lent, counterparty: "Brian", principalMinor: 50_000, account: account)
        }
        #expect(throws: LoanError.archivedAccount) {
            try services.loans.addRepayment(to: loan, amountMinor: 10_000, account: account)
        }
    }

    @Test("A repayment account must use the loan currency")
    func currencyMismatchRejected() throws {
        let services = try makeServices()
        let kes = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let usd = try services.accounts.create(
            name: "USD Bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 100_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: kes)

        #expect(throws: LoanError.currencyMismatch) {
            try services.loans.addRepayment(to: loan, amountMinor: 10_000, account: usd)
        }

        #expect(loan.entries?.count == 1)
        #expect(loan.outstandingMinor == 100_000)
    }

    @Test("Deleting a loan soft-deletes it and its entries")
    func deleteSoftDeletesLoanAndEntries() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        try services.loans.addRepayment(to: loan, amountMinor: 40_000, account: account)

        #expect(account.balance.minorUnits == 440_000)

        try services.loans.delete(loan)

        #expect(loan.isSoftDeleted)
        #expect((loan.entries ?? []).allSatisfy { $0.isSoftDeleted })
        #expect(account.balance.minorUnits == 500_000)
        #expect(try services.loans.fetchLoans().isEmpty)
        #expect(try services.loans.fetchLoans(includeSettled: false).isEmpty)
    }

    @Test("The summary reports receivables and payables separately")
    func summarySeparatesDirections() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 50_000, account: account)

        let summary = try services.loans.summary(displayCurrency: .kes)

        #expect(summary.receivable.minorUnits == 100_000)
        #expect(summary.payable.minorUnits == 50_000)
        #expect(summary.missingRates.isEmpty)
    }

    @Test("The summary excludes settled loans")
    func summarySkipsSettled() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)
        try services.loans.addRepayment(to: loan, amountMinor: 100_000, account: account)

        let summary = try services.loans.summary(displayCurrency: .kes)

        #expect(summary.receivable.isZero)
        #expect(summary.payable.isZero)
    }

    @Test("The summary ignores future-dated rates")
    func summaryIgnoresFutureRates() throws {
        let services = try makeServices()
        let usd = try services.accounts.create(
            name: "USD Bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 0)
        try services.loans.create(
            direction: .lent, counterparty: "Alex", principalMinor: 10_000, account: usd)

        let today = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today) ?? today
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today) ?? today
        services.context.insert(
            ExchangeRateRecord(
                baseCode: "USD", quoteCode: "KES", rateScaled: 130_000_000, asOf: yesterday)
        )
        services.context.insert(
            ExchangeRateRecord(
                baseCode: "USD", quoteCode: "KES", rateScaled: 200_000_000, asOf: tomorrow)
        )
        try services.context.save()

        let summary = try services.loans.summary(displayCurrency: .kes)

        #expect(summary.receivable.minorUnits == 1_300_000)
    }

    @Test("A missing rate is reported and converted at major-unit 1:1")
    func summaryMissingRate() throws {
        let services = try makeServices()
        let usd = try services.accounts.create(
            name: "USD Bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 0)
        try services.loans.create(
            direction: .lent, counterparty: "Alex", principalMinor: 10_000, account: usd)

        let summary = try services.loans.summary(displayCurrency: .kes)

        #expect(summary.receivable.currency.code == "KES")
        // USD 100.00 has no rate, so it becomes KES 100.00 (10,000 minor units).
        #expect(summary.receivable.minorUnits == 10_000)
        #expect(summary.missingRates == ["USD"])
    }

    @Test("The balance is funded principal minus repayments")
    func derivedBalance() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        #expect(loan.fundedMinor == 100_000)
        #expect(loan.repaidMinor == 0)
        #expect(loan.outstandingMinor == 100_000)

        try services.loans.addRepayment(to: loan, amountMinor: 40_000, account: account)

        #expect(loan.fundedMinor == 100_000)
        #expect(loan.repaidMinor == 40_000)
        #expect(loan.outstandingMinor == 60_000)
    }

    @Test("Extra principal increases the balance without replacing the original")
    func addPrincipalIncreasesOutstanding() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let topUp = try services.loans.addPrincipal(
            to: loan, amountMinor: 25_000, account: account)

        #expect(topUp.kind == .loanOut)
        #expect(topUp.amountMinor == 25_000)
        #expect(topUp.loan?.id == loan.id)
        #expect(topUp.account?.id == account.id)
        #expect(loan.principalMinor == 100_000)
        #expect(loan.fundedMinor == 125_000)
        #expect(loan.repaidMinor == 0)
        #expect(loan.outstandingMinor == 125_000)
        #expect(loan.entries?.count == 2)
        #expect(account.balance.minorUnits == 375_000)
    }

    @Test("Extra principal on a borrowed loan is money received")
    func addPrincipalBorrowed() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let topUp = try services.loans.addPrincipal(
            to: loan, amountMinor: 25_000, account: account)

        #expect(topUp.kind == .loanIn)
        #expect(loan.principalMinor == 100_000)
        #expect(loan.fundedMinor == 125_000)
        #expect(loan.outstandingMinor == 125_000)
        #expect(account.balance.minorUnits == 175_000)
    }

    @Test("Repayments still reduce outstanding after principal is added")
    func repaymentAfterPrincipalIncrease() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        try services.loans.addPrincipal(to: loan, amountMinor: 50_000, account: account)
        try services.loans.addRepayment(to: loan, amountMinor: 30_000, account: account)

        #expect(loan.fundedMinor == 150_000)
        #expect(loan.repaidMinor == 30_000)
        #expect(loan.outstandingMinor == 120_000)
        #expect(loan.status == .open)
        // Borrowed 150,000 in, repaid 30,000 out, on top of the 50,000 opening balance.
        #expect(account.balance.minorUnits == 170_000)
    }

    @Test("A loan without principal entries falls back to its stored principal")
    func legacyLoanFallsBackToStoredPrincipal() throws {
        let services = try makeServices()
        let loan = Loan(direction: .lent, counterparty: "Legacy", principalMinor: 80_000)
        services.context.insert(loan)
        try services.context.save()

        #expect(loan.entries?.isEmpty ?? true)
        #expect(loan.fundedMinor == 80_000)
        #expect(loan.repaidMinor == 0)
        #expect(loan.outstandingMinor == 80_000)
    }

    @Test("Adding principal reopens a settled loan")
    func addPrincipalReopensSettledLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)
        try services.loans.addRepayment(to: loan, amountMinor: 100_000, account: account)

        #expect(loan.status == .settled)
        #expect(loan.outstandingMinor == 0)

        let topUp = try services.loans.addPrincipal(
            to: loan, amountMinor: 50_000, account: account)

        #expect(topUp.kind == .loanIn)
        #expect(loan.status == .open)
        #expect(loan.fundedMinor == 150_000)
        #expect(loan.repaidMinor == 100_000)
        #expect(loan.outstandingMinor == 50_000)
        #expect(try services.loans.fetchLoans(includeSettled: false).map(\.id) == [loan.id])
    }

    @Test("Adding principal validates the amount, account and currency before inserting")
    func addPrincipalValidation() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let usd = try services.accounts.create(
            name: "USD Bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 100_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        #expect(throws: LoanError.invalidAmount) {
            try services.loans.addPrincipal(to: loan, amountMinor: 0, account: account)
        }
        #expect(throws: LoanError.invalidAmount) {
            try services.loans.addPrincipal(to: loan, amountMinor: -5, account: account)
        }
        #expect(throws: LoanError.currencyMismatch) {
            try services.loans.addPrincipal(to: loan, amountMinor: 10_000, account: usd)
        }

        #expect(loan.entries?.count == 1)
        #expect(loan.fundedMinor == 100_000)
        #expect(loan.outstandingMinor == 100_000)

        try services.accounts.archive(account)

        #expect(throws: LoanError.archivedAccount) {
            try services.loans.addPrincipal(to: loan, amountMinor: 10_000, account: account)
        }
        #expect(loan.entries?.count == 1)
    }

    @Test("A legacy loan keeps its original principal across repeated increases")
    func addPrincipalOnLegacyLoanKeepsOriginalPrincipal() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        let legacy = Loan(direction: .lent, counterparty: "Legacy", principalMinor: 80_000)
        services.context.insert(legacy)
        try services.context.save()

        let topUp = try services.loans.addPrincipal(
            to: legacy, amountMinor: 25_000, account: account)

        #expect(topUp.kind == .loanOut)
        #expect(legacy.principalMinor == 80_000)
        #expect(legacy.fundedMinor == 105_000)
        #expect(legacy.outstandingMinor == 105_000)
        #expect(account.balance.minorUnits == 475_000)

        try services.loans.addPrincipal(to: legacy, amountMinor: 10_000, account: account)

        #expect(legacy.principalMinor == 80_000)
        #expect(legacy.fundedMinor == 115_000)
        #expect(legacy.outstandingMinor == 115_000)
        #expect(account.balance.minorUnits == 465_000)

        let normal = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        try services.loans.addPrincipal(to: normal, amountMinor: 25_000, account: account)

        #expect(normal.principalMinor == 100_000)
        #expect(normal.fundedMinor == 125_000)
        #expect(normal.outstandingMinor == 125_000)
    }

    @Test("A legacy top-up equal to the original still counts")
    func legacyTopUpEqualToOriginalCounts() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        let startedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let legacy = Loan(
            direction: .lent, counterparty: "Legacy", principalMinor: 80_000, startedAt: startedAt)
        services.context.insert(legacy)
        try services.context.save()

        let topUp = try services.loans.addPrincipal(
            to: legacy,
            amountMinor: 80_000,
            account: account,
            occurredAt: startedAt.addingTimeInterval(86_400)
        )

        #expect(topUp.amountMinor == 80_000)
        #expect(legacy.principalMinor == 80_000)
        #expect(legacy.fundedMinor == 160_000)
        #expect(legacy.outstandingMinor == 160_000)
        #expect(account.balance.minorUnits == 420_000)
    }

    @Test("A normal top-up equal to the original adds on top of the creation entry")
    func normalTopUpEqualToOriginalAddsOnTop() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 80_000, account: account)

        try services.loans.addPrincipal(
            to: loan,
            amountMinor: 80_000,
            account: account,
            occurredAt: loan.startedAt.addingTimeInterval(86_400)
        )

        #expect(loan.principalMinor == 80_000)
        #expect(loan.fundedMinor == 160_000)
        #expect(loan.outstandingMinor == 160_000)
        #expect(account.balance.minorUnits == 340_000)
    }

    @Test("Principal entries order by occurredAt, then createdAt, and exclude repayments")
    func principalEntriesOrderChronologically() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = Loan(direction: .lent, counterparty: "Legacy", principalMinor: 100_000)
        services.context.insert(loan)

        let occurredAt = Date(timeIntervalSince1970: 1_700_000_000)

        let later = LedgerEntry(kind: .loanOut, amountMinor: 20_000, occurredAt: occurredAt)
        later.createdAt = occurredAt.addingTimeInterval(60)
        later.account = account
        later.loan = loan
        services.context.insert(later)

        let earlier = LedgerEntry(kind: .loanOut, amountMinor: 10_000, occurredAt: occurredAt)
        earlier.createdAt = occurredAt.addingTimeInterval(30)
        earlier.account = account
        earlier.loan = loan
        services.context.insert(earlier)

        let repayment = LedgerEntry(kind: .loanRepaymentIn, amountMinor: 5_000, occurredAt: occurredAt)
        repayment.createdAt = occurredAt.addingTimeInterval(10)
        repayment.account = account
        repayment.loan = loan
        services.context.insert(repayment)

        try services.context.save()

        #expect(loan.principalEntries.map(\.id) == [earlier.id, later.id])
        #expect(loan.firstPrincipalEntry?.id == earlier.id)
        #expect(loan.fundedMinor == 130_000)
    }

    @Test("Soft-deleted entries do not count towards funded or repaid")
    func softDeletedEntriesIgnored() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let topUp = try services.loans.addPrincipal(
            to: loan, amountMinor: 50_000, account: account)
        let repayment = try services.loans.addRepayment(
            to: loan, amountMinor: 30_000, account: account)

        #expect(loan.fundedMinor == 150_000)
        #expect(loan.repaidMinor == 30_000)

        topUp.isSoftDeleted = true
        repayment.isSoftDeleted = true
        try services.context.save()

        #expect(loan.fundedMinor == 100_000)
        #expect(loan.repaidMinor == 0)
        #expect(loan.outstandingMinor == 100_000)
    }

    @Test("Adding principal to a deleted loan is rejected")
    func addPrincipalRejectsDeletedLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        try services.loans.delete(loan)

        #expect(throws: LoanError.deletedLoan) {
            try services.loans.addPrincipal(to: loan, amountMinor: 10_000, account: account)
        }
        #expect(loan.entries?.count == 1)
        #expect(loan.status == .open)
    }
}
