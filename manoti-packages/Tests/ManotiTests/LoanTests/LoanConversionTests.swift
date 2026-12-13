//
//  LoanConversionTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Loan conversion")
struct LoanConversionTests {
    private struct Services {
        let accounts: AccountService
        let loans: LoanService
        let inbox: InboxService
        let context: ModelContext
    }

    private func makeServices() throws -> Services {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        return Services(
            accounts: AccountService(context: context),
            loans: LoanService(context: context),
            inbox: InboxService(context: context),
            context: context
        )
    }

    /// A message-derived entry in Review, with one category line, that a conversion may reuse.
    private func pendingEntry(
        kind: LedgerEntryKind,
        amountMinor: Int64,
        account: Account,
        payee: String = "Brenda",
        in context: ModelContext
    ) -> LedgerEntry {
        let entry = LedgerEntry(
            kind: kind,
            amountMinor: amountMinor,
            currencyCode: account.currencyCode,
            occurredAt: Date(timeIntervalSince1970: 1_790_000_000),
            payee: payee,
            source: .message
        )
        entry.account = account
        entry.externalRef = "REF-123"
        entry.counterpartRef = "CP-456"
        entry.rawMessage = "Original message"
        entry.dedupeHash = "hash-abc"
        entry.ingestFingerprint = "fingerprint-xyz"
        entry.status = .needsReview
        context.insert(entry)
        entry.attachSingleLine(category: nil, in: context)
        return entry
    }

    private func category(in context: ModelContext) throws -> SpendingCategory {
        let category = SpendingCategory(
            name: "School fees", symbolName: "graduationcap", colorHex: "#123456")
        context.insert(category)
        return category
    }

    // MARK: - New loans

    @Test("A pending expense becomes a new lent loan and keeps its message identity")
    func expenseBecomesNewLentLoan() throws {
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
            counterparty: "  Brenda  ",
            amountMinor: 100_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: "  School fees  ",
            dueAt: Date(timeIntervalSince1970: 1_800_000_000)
        )

        #expect(entry.id == originalID)
        #expect(entry.rawMessage == "Original message")
        #expect(entry.externalRef == "REF-123")
        #expect(entry.counterpartRef == "CP-456")
        #expect(entry.dedupeHash == "hash-abc")
        #expect(entry.ingestFingerprint == "fingerprint-xyz")
        #expect(entry.kind == .loanOut)
        #expect(entry.loan?.id == loan.id)
        #expect(entry.account?.id == account.id)
        #expect(entry.amountMinor == 100_000)
        #expect(entry.feeMinor == 0)
        #expect(entry.currencyCode == "KES")
        #expect(entry.payee == "Brenda")
        #expect(entry.note == "School fees")
        #expect(entry.orderedLines.isEmpty)
        #expect(entry.status == .needsReview)

        #expect(loan.direction == .lent)
        #expect(loan.counterparty == "Brenda")
        #expect(loan.principalMinor == 100_000)
        #expect(loan.currencyCode == "KES")
        #expect(loan.startedAt == entry.occurredAt)
        #expect(loan.dueAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(loan.note == "School fees")
        #expect(loan.entries?.map(\.id) == [entry.id])
        #expect(account.balance.minorUnits == 400_000)
    }

    @Test("A pending income becomes a new borrowed loan")
    func incomeBecomesNewBorrowedLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let entry = pendingEntry(
            kind: .income, amountMinor: 100_000, account: account, payee: "Brian",
            in: services.context)
        try services.context.save()

        let loan = try services.loans.convert(
            entry: entry,
            action: .lendOrBorrow,
            loan: nil,
            direction: .borrowed,
            counterparty: "Brian",
            amountMinor: 100_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: ""
        )

        #expect(entry.kind == .loanIn)
        #expect(entry.loan?.id == loan.id)
        #expect(entry.payee == "Brian")
        #expect(entry.orderedLines.isEmpty)
        #expect(loan.direction == .borrowed)
        #expect(loan.counterparty == "Brian")
        #expect(loan.principalMinor == 100_000)
        #expect(loan.currencyCode == "KES")
        #expect(account.balance.minorUnits == 150_000)
    }

    // MARK: - Increases

    @Test("Converting an expense into extra principal reuses the loan")
    func expenseIncreasesLentLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        let entry = pendingEntry(kind: .expense, amountMinor: 25_000, account: account, in: services.context)
        try services.context.save()

        let result = try services.loans.convert(
            entry: entry,
            action: .lendOrBorrow,
            loan: loan,
            direction: .borrowed,  // ignored: the loan already has a direction
            counterparty: "Someone else",  // ignored
            amountMinor: 25_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: "Top up",
            dueAt: Date(timeIntervalSince1970: 1_900_000_000)  // ignored
        )

        #expect(result.id == loan.id)
        #expect(entry.kind == .loanOut)
        #expect(entry.loan?.id == loan.id)
        #expect(entry.payee == "Brenda")
        #expect(entry.orderedLines.isEmpty)
        #expect(loan.direction == .lent)
        #expect(loan.counterparty == "Brenda")
        #expect(loan.principalMinor == 100_000)
        #expect(loan.fundedMinor == 125_000)
        #expect(loan.outstandingMinor == 125_000)
        #expect(loan.status == .open)
        #expect(account.balance.minorUnits == 375_000)
    }

    @Test("Converting an income into extra principal reuses a borrowed loan")
    func incomeIncreasesBorrowedLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)
        let entry = pendingEntry(
            kind: .income, amountMinor: 25_000, account: account, payee: "Brian",
            in: services.context)
        try services.context.save()

        _ = try services.loans.convert(
            entry: entry,
            action: .lendOrBorrow,
            loan: loan,
            direction: .lent,
            counterparty: "Ignored",
            amountMinor: 25_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: ""
        )

        #expect(entry.kind == .loanIn)
        #expect(entry.loan?.id == loan.id)
        #expect(loan.principalMinor == 100_000)
        #expect(loan.fundedMinor == 125_000)
        #expect(loan.outstandingMinor == 125_000)
        #expect(account.balance.minorUnits == 175_000)
    }

    @Test("An increase reopens a settled loan")
    func increaseReopensSettledLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        try services.loans.addRepayment(to: loan, amountMinor: 100_000, account: account)
        #expect(loan.status == .settled)
        #expect(loan.outstandingMinor == 0)

        let entry = pendingEntry(kind: .expense, amountMinor: 25_000, account: account, in: services.context)
        try services.context.save()

        _ = try services.loans.convert(
            entry: entry,
            action: .lendOrBorrow,
            loan: loan,
            direction: .lent,
            counterparty: "Brenda",
            amountMinor: 25_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: ""
        )

        #expect(loan.status == .open)
        #expect(loan.fundedMinor == 125_000)
        #expect(loan.repaidMinor == 100_000)
        #expect(loan.outstandingMinor == 25_000)
        #expect(try services.loans.fetchLoans(includeSettled: false).map(\.id) == [loan.id])
    }

    @Test("An increase on a legacy loan keeps its original stored principal")
    func increaseLegacyLoanKeepsStoredPrincipal() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = Loan(direction: .lent, counterparty: "Legacy", principalMinor: 80_000)
        services.context.insert(loan)
        try services.context.save()

        let entry = pendingEntry(kind: .expense, amountMinor: 20_000, account: account, in: services.context)
        try services.context.save()

        _ = try services.loans.convert(
            entry: entry,
            action: .lendOrBorrow,
            loan: loan,
            direction: .lent,
            counterparty: "Ignored",
            amountMinor: 20_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: ""
        )

        #expect(loan.principalMinor == 80_000)
        #expect(loan.fundedMinor == 100_000)
        #expect(loan.outstandingMinor == 100_000)
    }

    // MARK: - Repayments

    @Test("An expense can repay a lent loan")
    func expenseRepaysLentLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        let entry = pendingEntry(kind: .expense, amountMinor: 40_000, account: account, in: services.context)
        try services.context.save()

        _ = try services.loans.convert(
            entry: entry,
            action: .repayment,
            loan: loan,
            direction: .borrowed,  // ignored
            counterparty: "Ignored",
            amountMinor: 40_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: "Repayment"
        )

        #expect(entry.kind == .loanRepaymentIn)
        #expect(entry.loan?.id == loan.id)
        #expect(entry.payee == "Brenda")
        #expect(entry.orderedLines.isEmpty)
        #expect(loan.repaidMinor == 40_000)
        #expect(loan.outstandingMinor == 60_000)
        #expect(loan.status == .open)
        #expect(account.balance.minorUnits == 440_000)
    }

    @Test("An income can repay a borrowed loan")
    func incomeRepaysBorrowedLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)
        let entry = pendingEntry(
            kind: .income, amountMinor: 40_000, account: account, payee: "Brian",
            in: services.context)
        try services.context.save()

        _ = try services.loans.convert(
            entry: entry,
            action: .repayment,
            loan: loan,
            direction: .lent,
            counterparty: "Ignored",
            amountMinor: 40_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: ""
        )

        #expect(entry.kind == .loanRepaymentOut)
        #expect(entry.loan?.id == loan.id)
        #expect(loan.repaidMinor == 40_000)
        #expect(loan.outstandingMinor == 60_000)
        #expect(account.balance.minorUnits == 110_000)
    }

    @Test("A repayment that clears the balance settles the loan")
    func fullRepaymentSettlesLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        let entry = pendingEntry(kind: .income, amountMinor: 100_000, account: account, in: services.context)
        try services.context.save()

        _ = try services.loans.convert(
            entry: entry,
            action: .repayment,
            loan: loan,
            direction: .lent,
            counterparty: "Brenda",
            amountMinor: 100_000,
            account: account,
            occurredAt: entry.occurredAt,
            note: ""
        )

        #expect(entry.kind == .loanRepaymentIn)
        #expect(loan.outstandingMinor == 0)
        #expect(loan.status == .settled)
    }

    @Test("A repayment over the outstanding balance is rejected before anything changes")
    func overpaymentRejected() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        let entry = pendingEntry(kind: .income, amountMinor: 100_001, account: account, in: services.context)
        try services.context.save()

        #expect(throws: LoanError.overpayment) {
            try services.loans.convert(
                entry: entry,
                action: .repayment,
                loan: loan,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 100_001,
                account: account,
                occurredAt: entry.occurredAt,
                note: ""
            )
        }

        #expect(entry.kind == .income)
        #expect(entry.loan == nil)
        #expect(entry.orderedLines.count == 1)
        #expect(loan.outstandingMinor == 100_000)
        #expect(loan.status == .open)
    }

    @Test("A repayment needs an existing loan")
    func repaymentNeedsLoan() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let entry = pendingEntry(kind: .expense, amountMinor: 10_000, account: account, in: services.context)
        try services.context.save()

        #expect(throws: LoanError.missingLoan) {
            try services.loans.convert(
                entry: entry,
                action: .repayment,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: account,
                occurredAt: entry.occurredAt,
                note: ""
            )
        }

        #expect(entry.kind == .expense)
        #expect(entry.orderedLines.count == 1)
    }

    // MARK: - Rejections

    @Test("An already-linked entry cannot become a loan")
    func alreadyLinkedEntriesRejected() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let loanEntry = try #require(loan.entries?.first)
        #expect(throws: LoanError.alreadyLinked) {
            try services.loans.convert(
                entry: loanEntry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: account,
                occurredAt: loanEntry.occurredAt,
                note: ""
            )
        }

        let transferEntry = pendingEntry(kind: .expense, amountMinor: 10_000, account: account, in: services.context)
        let transfer = Transfer()
        services.context.insert(transfer)
        transferEntry.transfer = transfer
        try services.context.save()

        #expect(throws: LoanError.alreadyLinked) {
            try services.loans.convert(
                entry: transferEntry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: account,
                occurredAt: transferEntry.occurredAt,
                note: ""
            )
        }

        let cashFlowEntry = pendingEntry(kind: .expense, amountMinor: 10_000, account: account, in: services.context)
        let cashFlow = InvestmentCashFlow(kind: .purchase)
        services.context.insert(cashFlow)
        cashFlowEntry.investmentCashFlow = cashFlow
        try services.context.save()

        #expect(throws: LoanError.alreadyLinked) {
            try services.loans.convert(
                entry: cashFlowEntry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: account,
                occurredAt: cashFlowEntry.occurredAt,
                note: ""
            )
        }
    }

    @Test("Only an expense or income can become a loan")
    func unsupportedKindsRejected() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let entry = LedgerEntry(kind: .adjustment, amountMinor: 10_000, currencyCode: "KES")
        entry.account = account
        services.context.insert(entry)
        try services.context.save()

        #expect(throws: LoanError.unsupportedEntry) {
            try services.loans.convert(
                entry: entry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: account,
                occurredAt: entry.occurredAt,
                note: ""
            )
        }

        let deleted = pendingEntry(kind: .expense, amountMinor: 10_000, account: account, in: services.context)
        deleted.isSoftDeleted = true
        try services.context.save()

        #expect(throws: LoanError.unsupportedEntry) {
            try services.loans.convert(
                entry: deleted,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: account,
                occurredAt: deleted.occurredAt,
                note: ""
            )
        }
    }

    @Test("An archived account, an empty counterparty and a bad amount are rejected")
    func inputValidation() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let entry = pendingEntry(kind: .expense, amountMinor: 10_000, account: account, in: services.context)
        try services.context.save()

        #expect(throws: LoanError.invalidAmount) {
            try services.loans.convert(
                entry: entry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 0,
                account: account,
                occurredAt: entry.occurredAt,
                note: ""
            )
        }

        #expect(throws: LoanError.invalidCounterparty) {
            try services.loans.convert(
                entry: entry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "   ",
                amountMinor: 10_000,
                account: account,
                occurredAt: entry.occurredAt,
                note: ""
            )
        }

        try services.accounts.archive(account)

        #expect(throws: LoanError.archivedAccount) {
            try services.loans.convert(
                entry: entry,
                action: .lendOrBorrow,
                loan: nil,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: account,
                occurredAt: entry.occurredAt,
                note: ""
            )
        }

        #expect(entry.kind == .expense)
        #expect(entry.loan == nil)
        #expect(entry.orderedLines.count == 1)
        #expect(try services.loans.fetchLoans().isEmpty)
    }

    @Test("A loan in another currency is rejected")
    func currencyMismatchRejected() throws {
        let services = try makeServices()
        let kes = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let usd = try services.accounts.create(
            name: "USD Bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 100_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: kes)
        let entry = pendingEntry(kind: .expense, amountMinor: 10_000, account: usd, in: services.context)
        try services.context.save()

        #expect(throws: LoanError.currencyMismatch) {
            try services.loans.convert(
                entry: entry,
                action: .lendOrBorrow,
                loan: loan,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: usd,
                occurredAt: entry.occurredAt,
                note: ""
            )
        }

        #expect(entry.kind == .expense)
        #expect(entry.loan == nil)
        #expect(loan.outstandingMinor == 100_000)
    }

    @Test("A soft-deleted loan cannot receive an entry")
    func deletedLoanRejected() throws {
        let services = try makeServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        try services.loans.delete(loan)
        let entry = pendingEntry(kind: .expense, amountMinor: 10_000, account: account, in: services.context)
        try services.context.save()

        #expect(throws: LoanError.deletedLoan) {
            try services.loans.convert(
                entry: entry,
                action: .lendOrBorrow,
                loan: loan,
                direction: .lent,
                counterparty: "Brenda",
                amountMinor: 10_000,
                account: account,
                occurredAt: entry.occurredAt,
                note: ""
            )
        }

        #expect(entry.loan == nil)
        #expect(entry.kind == .expense)
    }

    // MARK: - Inbox confirmation

    @Test("Confirming a loan entry records the account without a category, memory or outcome")
    func confirmLoanEntrySkipsCategoryAndLearning() throws {
        let services = try makeServices()
        let convertedAccount = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let chosenAccount = try services.accounts.create(
            name: "Cash", kind: .cash, openingBalanceMinor: 0)
        let schoolFees = try category(in: services.context)
        let entry = pendingEntry(
            kind: .expense, amountMinor: 100_000, account: convertedAccount, in: services.context)
        entry.attachSingleLine(category: schoolFees, in: services.context)
        try services.context.save()

        _ = try services.loans.convert(
            entry: entry,
            action: .lendOrBorrow,
            loan: nil,
            direction: .lent,
            counterparty: "Brenda",
            amountMinor: 100_000,
            account: convertedAccount,
            occurredAt: entry.occurredAt,
            note: ""
        )

        try services.inbox.confirm(
            entry,
            account: chosenAccount,
            category: schoolFees,
            merchantLearning: .rememberMerchant
        )

        #expect(entry.status == .confirmed)
        #expect(entry.account?.id == chosenAccount.id)
        #expect(entry.orderedLines.isEmpty)
        #expect(try services.context.fetchCount(FetchDescriptor<MerchantMemory>()) == 0)
        #expect(try services.context.fetchCount(FetchDescriptor<SuggestionOutcome>()) == 0)
    }

    @Test("Confirming a loan entry still validates the account and currency")
    func confirmLoanEntryKeepsAccountChecks() throws {
        let services = try makeServices()
        let kes = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let usd = try services.accounts.create(
            name: "USD Bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 100_000)
        let entry = pendingEntry(kind: .expense, amountMinor: 100_000, account: kes, in: services.context)
        try services.context.save()

        _ = try services.loans.convert(
            entry: entry,
            action: .lendOrBorrow,
            loan: nil,
            direction: .lent,
            counterparty: "Brenda",
            amountMinor: 100_000,
            account: kes,
            occurredAt: entry.occurredAt,
            note: ""
        )

        #expect(throws: InboxError.currencyMismatch(expected: "USD", actual: "KES")) {
            try services.inbox.confirm(entry, account: usd, category: nil)
        }

        #expect(entry.status == .needsReview)
        #expect(entry.account?.id == kes.id)
    }
}
