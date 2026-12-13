//
//  LoanLinkTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Loan links")
struct LoanLinkTests {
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

    @Test("An entry linked to a loan classifies as a loan")
    func loanEntryClassifiesAsLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let entry = try #require(loan.entries?.first)

        #expect(entry.link == .loan)
    }

    @Test("A transfer leg classifies as a transfer")
    func transferEntryClassifiesAsTransfer() throws {
        let services = try makeServices()
        let entry = LedgerEntry(kind: .transferOut, amountMinor: 100_000)
        let transfer = Transfer()
        services.context.insert(entry)
        services.context.insert(transfer)
        entry.transfer = transfer

        #expect(entry.link == .transfer)
    }

    @Test("An investment cash flow classifies as an investment")
    func investmentEntryClassifiesAsInvestment() throws {
        let services = try makeServices()
        let entry = LedgerEntry(kind: .investmentIncome, amountMinor: 10_000)
        let cashFlow = InvestmentCashFlow(kind: .coupon, grossMinor: 10_000)
        services.context.insert(entry)
        services.context.insert(cashFlow)
        entry.investmentCashFlow = cashFlow

        #expect(entry.link == .investment)
    }

    @Test("A plain expense has no link")
    func plainExpenseHasNoLink() throws {
        let services = try makeServices()
        let entry = LedgerEntry(kind: .expense, amountMinor: 1_500)
        services.context.insert(entry)

        #expect(entry.link == .none)
    }

    @Test("A loan wins over the other links")
    func loanTakesPrecedence() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)
        let entry = try #require(loan.entries?.first)

        let transfer = Transfer()
        let cashFlow = InvestmentCashFlow(kind: .coupon)
        services.context.insert(transfer)
        services.context.insert(cashFlow)
        entry.transfer = transfer
        entry.investmentCashFlow = cashFlow

        #expect(entry.link == .loan)
    }

    @Test("The link enums expose their exact cases and raw values")
    func enumContract() {
        #expect(LedgerEntryLink.allCases.map(\.rawValue) == [
            "none", "transfer", "loan", "investment", "coupon",
        ])
        #expect(TransactionLink.allCases.map(\.rawValue) == ["none", "loan", "investment", "coupon"])
        #expect(LoanLinkAction.allCases.map(\.rawValue) == ["lendOrBorrow", "repayment"])
    }
}
