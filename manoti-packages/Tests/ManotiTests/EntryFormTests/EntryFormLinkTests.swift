//
//  EntryFormLinkTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices
@testable import EntryFormFeature

@MainActor
@Suite("Entry form loan links")
struct EntryFormLinkTests {
    private struct Fixtures {
        let accounts: AccountService
        let ledger: LedgerService
        let loans: LoanService
        let context: ModelContext
    }

    private func makeFixtures() throws -> Fixtures {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        return Fixtures(
            accounts: AccountService(context: context),
            ledger: LedgerService(context: context),
            loans: LoanService(context: context),
            context: context
        )
    }

    @discardableResult
    private func makeCategory(
        _ name: String,
        sortIndex: Int = 0,
        in context: ModelContext
    ) -> SpendingCategory {
        let group = CategoryGroup(name: "Test group", symbolName: "square.grid.2x2", colorHex: "#FF9500")
        context.insert(group)

        let category = SpendingCategory(
            name: name,
            symbolName: "circle",
            colorHex: "#FF9500",
            sortIndex: sortIndex
        )
        category.group = group
        context.insert(category)
        return category
    }

    private func makeLoanState(_ account: Account) -> EntryFormState {
        let state = EntryFormState(purpose: .create, accounts: [account])
        state.link = .loan
        state.selectedAccountID = account.id
        return state
    }

    // MARK: - Defaults and direction

    @Test("A fresh form is not linked and has no loan selection")
    func defaults() {
        let state = EntryFormState()

        #expect(state.link == .none)
        #expect(state.loanAction == .lendOrBorrow)
        #expect(state.selectedLoanID == nil)
        #expect(state.loans.isEmpty)
        #expect(state.loanDueAt == nil)
        #expect(!state.linkConversionWouldDiscardContent)
    }

    @Test("The action and kind decide the loan direction")
    func directionMatrix() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let state = EntryFormState(purpose: .create, accounts: [account])
        state.link = .loan

        #expect(state.loanDirection == .lent)
        state.loanAction = .repayment
        #expect(state.loanDirection == .borrowed)

        state.kind = .income
        #expect(state.loanDirection == .lent)
        state.loanAction = .lendOrBorrow
        #expect(state.loanDirection == .borrowed)

        state.kind = .adjustment
        #expect(state.loanDirection == nil)
    }

    // MARK: - Options

    @Test("Loan options filter by direction, currency, action and deletion, newest first")
    func selectableLoans() throws {
        let fixtures = try makeFixtures()
        let kes = try fixtures.accounts.create(
            name: "KES wallet", kind: .mobileMoney, openingBalanceMinor: 1_000_000)
        let usd = try fixtures.accounts.create(
            name: "USD bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 100_000)
        let t0 = Date(timeIntervalSince1970: 1_000)

        let lentOld = try fixtures.loans.create(
            direction: .lent, counterparty: "Old lend", principalMinor: 100_000,
            account: kes, startedAt: t0)
        let lentNew = try fixtures.loans.create(
            direction: .lent, counterparty: "New lend", principalMinor: 100_000,
            account: kes, startedAt: t0.addingTimeInterval(100))
        let settled = try fixtures.loans.create(
            direction: .lent, counterparty: "Settled lend", principalMinor: 100_000,
            account: kes, startedAt: t0.addingTimeInterval(200))
        try fixtures.loans.addRepayment(to: settled, amountMinor: 100_000, account: kes)
        let borrowed = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Borrowed", principalMinor: 100_000,
            account: kes, startedAt: t0.addingTimeInterval(300))
        let usdLent = try fixtures.loans.create(
            direction: .lent, counterparty: "USD lend", principalMinor: 100_000,
            account: usd, startedAt: t0.addingTimeInterval(400))
        let deleted = try fixtures.loans.create(
            direction: .lent, counterparty: "Deleted", principalMinor: 100_000,
            account: kes, startedAt: t0.addingTimeInterval(500))
        try fixtures.loans.delete(deleted)

        let state = EntryFormState(purpose: .create, accounts: [kes, usd])
        state.link = .loan
        state.selectedAccountID = kes.id
        state.reloadLoans(loanService: fixtures.loans)

        #expect(state.loans.count == 5)
        #expect(state.selectableLoans.map(\.id) == [settled.id, lentNew.id, lentOld.id])

        // A repayment of an expense repays a borrowed loan.
        state.loanAction = .repayment
        #expect(state.selectableLoans.map(\.id) == [borrowed.id])

        // An income repayment receives money back on a lent loan, open loans only.
        state.kind = .income
        #expect(state.selectableLoans.map(\.id) == [lentNew.id, lentOld.id])

        state.loanAction = .lendOrBorrow
        #expect(state.selectableLoans.map(\.id) == [borrowed.id])

        state.kind = .expense
        state.selectedAccountID = usd.id
        #expect(state.selectableLoans.map(\.id) == [usdLent.id])

        state.selectedAccountID = nil
        #expect(state.selectableLoans.isEmpty)
    }

    @Test("Loan mode hides categories and the split editor")
    func hidesCategoryAndSplit() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let category = makeCategory("Food", in: fixtures.context)
        let entry = try fixtures.ledger.record(
            kind: .expense, amountMinor: 10_000, account: account, category: category)

        let state = EntryFormState(
            purpose: .edit, entry: entry, accounts: [account], categories: [category])
        #expect(state.showsCategory)

        state.link = .loan
        #expect(!state.showsCategory)

        state.beginSplit()
        #expect(!state.isSplit)
    }

    // MARK: - Validation

    @Test("Loan validation names the missing account")
    func missingAccount() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let archived = try fixtures.accounts.create(name: "Old", kind: .bank)
        try fixtures.accounts.archive(archived)

        let state = EntryFormState(purpose: .create, accounts: [account])
        state.link = .loan
        state.amountText = "100"
        state.payee = "Brenda"

        #expect(state.validationMessage == "Choose an account.")
        #expect(!state.canSave)
        #expect(throws: EntryFormError.missingAccount) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        let archivedState = EntryFormState(purpose: .create, accounts: [archived])
        archivedState.link = .loan
        #expect(archivedState.validationMessage == "No active accounts available.")
        #expect(!archivedState.canSave)
    }

    @Test("A new loan needs a counterparty and a positive amount")
    func newLoanValidation() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let state = makeLoanState(account)

        state.payee = "Brenda"
        state.amountText = "0"
        #expect(state.validationMessage == "Enter an amount greater than zero.")
        #expect(throws: EntryFormError.invalidAmount) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        state.amountText = "100"
        state.payee = "   "
        #expect(state.validationMessage == "Enter who the loan is with.")
        #expect(throws: LoanError.invalidCounterparty) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        state.payee = "Brenda"
        #expect(state.canSave)
    }

    @Test("A repayment needs a matching open loan and cannot overpay")
    func repaymentValidation() throws {
        let fixtures = try makeFixtures()
        let kes = try fixtures.accounts.create(
            name: "KES wallet", kind: .mobileMoney, openingBalanceMinor: 1_000_000)
        let usd = try fixtures.accounts.create(
            name: "USD bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 100_000)

        let borrowed = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: kes)
        let settled = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Settled", principalMinor: 100_000, account: kes)
        try fixtures.loans.addRepayment(to: settled, amountMinor: 100_000, account: kes)
        let lent = try fixtures.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: kes)
        let usdBorrowed = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Alex", principalMinor: 100_000, account: usd)
        let deleted = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Deleted", principalMinor: 100_000, account: kes)
        try fixtures.loans.delete(deleted)

        let state = makeLoanState(kes)
        state.loanAction = .repayment
        state.amountText = "100"
        state.payee = "Brenda"
        state.reloadLoans(loanService: fixtures.loans)

        #expect(state.validationMessage == "Choose a loan to repay.")
        #expect(throws: LoanError.missingLoan) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        state.selectedLoanID = settled.id
        #expect(state.validationMessage == "Choose a matching loan.")

        state.selectedLoanID = lent.id
        #expect(state.validationMessage == "Choose a matching loan.")

        state.selectedLoanID = usdBorrowed.id
        #expect(state.validationMessage == "Choose a matching loan.")

        state.selectedLoanID = deleted.id
        #expect(state.validationMessage == "Choose a matching loan.")

        state.selectedLoanID = borrowed.id
        state.amountText = "1500"
        #expect(state.validationMessage == "The repayment is more than the outstanding balance.")
        #expect(throws: LoanError.overpayment) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        state.amountText = "1000"
        #expect(state.validationMessage == nil)
        #expect(state.canSave)
    }

    @Test("A fee is allowed on a loan and does not change the principal")
    func feeIsAllowedInLoanMode() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let state = makeLoanState(account)
        state.amountText = "100"
        state.payee = "Brenda"
        state.feeText = "5"

        #expect(state.canSave)

        let saved = try state.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(saved.feeMinor == 500)
        #expect(saved.amountMinor == 10_000)
        #expect(saved.loan?.outstandingMinor == 10_000)
        #expect(account.balance.minorUnits == 489_500)
    }

    @Test("A negative fee blocks a loan save")
    func negativeFeeRejected() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let state = makeLoanState(account)
        state.amountText = "100"
        state.payee = "Brenda"
        state.feeText = "-5"

        #expect(state.validationMessage == "Enter a fee of zero or more.")
        #expect(!state.canSave)
        #expect(throws: LoanError.invalidFee) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }
        #expect(try fixtures.loans.fetchLoans().isEmpty)
    }

    @Test("An incoming fee cannot exceed the amount, but an outgoing one can")
    func incomingFeeCap() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let state = makeLoanState(account)
        state.kind = .income
        state.amountText = "100"
        state.payee = "Brian"
        state.feeText = "150"

        // A new borrow brings money in, so the fee comes out of what is received.
        #expect(state.validationMessage == "The fee can't be more than the amount.")
        #expect(!state.canSave)
        #expect(throws: LoanError.feeExceedsAmount) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }
        #expect(try fixtures.loans.fetchLoans().isEmpty)

        // A new lend sends money out, so the same fee is fine.
        state.kind = .expense
        #expect(state.canSave)
    }

    @Test("A received repayment's fee cannot exceed the amount received")
    func receivedRepaymentFeeCap() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 0)
        let lent = try fixtures.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = makeLoanState(account)
        state.kind = .income
        state.loanAction = .repayment
        state.selectedLoanID = lent.id
        state.amountText = "400"
        state.feeText = "500"
        state.reloadLoans(loanService: fixtures.loans)

        #expect(state.validationMessage == "The fee can't be more than the amount.")
        #expect(throws: LoanError.feeExceedsAmount) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }
        #expect(lent.outstandingMinor == 100_000)
    }

    @Test("A mismatched loan selection fails validation and never creates a loan")
    func mismatchedSelectionNeverCreates() throws {
        let fixtures = try makeFixtures()
        let kes = try fixtures.accounts.create(
            name: "KES wallet", kind: .mobileMoney, openingBalanceMinor: 1_000_000)
        let usd = try fixtures.accounts.create(
            name: "USD bank", kind: .bank, currencyCode: "USD", openingBalanceMinor: 100_000)

        let borrowed = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: kes)
        let settledBorrowed = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Settled", principalMinor: 100_000, account: kes)
        try fixtures.loans.addRepayment(to: settledBorrowed, amountMinor: 100_000, account: kes)
        let lent = try fixtures.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: kes)
        let usdLent = try fixtures.loans.create(
            direction: .lent, counterparty: "Alex", principalMinor: 100_000, account: usd)
        let loanCount = try fixtures.loans.fetchLoans().count

        let state = makeLoanState(kes)
        state.amountText = "100"
        state.payee = "Brenda"
        state.reloadLoans(loanService: fixtures.loans)

        // Wrong direction for a lend.
        state.selectedLoanID = borrowed.id
        #expect(state.validationMessage == "Choose a matching loan.")
        #expect(throws: LoanError.missingLoan) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        // Wrong currency.
        state.selectedLoanID = usdLent.id
        #expect(state.validationMessage == "Choose a matching loan.")
        #expect(throws: LoanError.currencyMismatch) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        // A settled loan cannot take a repayment.
        state.loanAction = .repayment
        state.selectedLoanID = settledBorrowed.id
        #expect(state.validationMessage == "Choose a matching loan.")
        #expect(throws: LoanError.missingLoan) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        // Wrong direction for a repayment.
        state.selectedLoanID = lent.id
        #expect(state.validationMessage == "Choose a matching loan.")
        #expect(throws: LoanError.missingLoan) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }

        #expect(try fixtures.loans.fetchLoans().count == loanCount)
    }

    @Test("A loan never saves the form's tags or category")
    func loanDoesNotSaveTags() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let category = makeCategory("Food", in: fixtures.context)
        let tag = Tag(name: "Fees")
        fixtures.context.insert(tag)
        try fixtures.context.save()

        let state = makeLoanState(account)
        state.selectedCategoryID = category.id
        state.selectedTagIDs = [tag.id]
        state.amountText = "100"
        state.payee = "Brenda"

        let saved = try state.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(saved.kind == .loanOut)
        #expect(saved.lines?.isEmpty ?? true)
        #expect(saved.tagList.isEmpty)
        #expect(saved.primaryCategory == nil)
    }

    // MARK: - Saving a new entry

    @Test("Saving a new lend creates the loan and its principal entry")
    func saveNewLend() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let due = Date(timeIntervalSince1970: 90_000)

        let state = makeLoanState(account)
        state.kind = .expense
        state.amountText = "1,000"
        state.payee = "Brenda"
        state.note = "  School fees  "
        state.loanDueAt = due

        let saved = try state.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(saved.kind == .loanOut)
        #expect(saved.amountMinor == 100_000)
        #expect(saved.account?.id == account.id)
        #expect(saved.loan?.direction == .lent)
        #expect(saved.loan?.counterparty == "Brenda")
        #expect(saved.loan?.dueAt == due)
        #expect(saved.loan?.note == "School fees")
        #expect(saved.lines?.isEmpty ?? true)
        #expect(account.balance.minorUnits == 400_000)
    }

    @Test("Saving a new borrow creates the loan and its principal entry")
    func saveNewBorrow() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 50_000)

        let state = makeLoanState(account)
        state.kind = .income
        state.amountText = "500"
        state.payee = "Brian"

        let saved = try state.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(saved.kind == .loanIn)
        #expect(saved.amountMinor == 50_000)
        #expect(saved.loan?.direction == .borrowed)
        #expect(saved.loan?.counterparty == "Brian")
        #expect(account.balance.minorUnits == 100_000)
    }

    @Test("Saving against an existing loan adds principal or a repayment")
    func saveAgainstExistingLoan() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 1_000_000)

        let lent = try fixtures.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        let borrowed = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let principalState = makeLoanState(account)
        principalState.selectedLoanID = lent.id
        principalState.amountText = "250"
        principalState.reloadLoans(loanService: fixtures.loans)
        #expect(principalState.loanAction == .lendOrBorrow)

        let principal = try principalState.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(principal.kind == .loanOut)
        #expect(principal.loan?.id == lent.id)
        #expect(lent.fundedMinor == 125_000)
        #expect(lent.outstandingMinor == 125_000)

        let repaymentState = makeLoanState(account)
        repaymentState.loanAction = .repayment
        repaymentState.selectedLoanID = borrowed.id
        repaymentState.amountText = "400"
        repaymentState.reloadLoans(loanService: fixtures.loans)

        let repayment = try repaymentState.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(repayment.kind == .loanRepaymentOut)
        #expect(repayment.loan?.id == borrowed.id)
        #expect(borrowed.outstandingMinor == 60_000)
        // 1,000,000 - 100,000 lent + 100,000 borrowed - 25,000 more lent - 40,000 repaid.
        #expect(account.balance.minorUnits == 935_000)
    }

    @Test("An income repayment records money received on a lent loan")
    func saveReceivedRepayment() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 0)
        let lent = try fixtures.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = makeLoanState(account)
        state.kind = .income
        state.loanAction = .repayment
        state.selectedLoanID = lent.id
        state.amountText = "400"
        state.reloadLoans(loanService: fixtures.loans)

        let saved = try state.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(saved.kind == .loanRepaymentIn)
        #expect(saved.loan?.id == lent.id)
        #expect(lent.outstandingMinor == 60_000)
        #expect(account.balance.minorUnits == -60_000)
    }

    @Test("Saving with a fee keeps the loan amount and outstanding fee-free")
    func feeDoesNotChangeLoanAmounts() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 1_000_000)
        let lent = try fixtures.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        let borrowed = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        // An increase.
        let increaseState = makeLoanState(account)
        increaseState.selectedLoanID = lent.id
        increaseState.amountText = "250"
        increaseState.feeText = "10"
        increaseState.reloadLoans(loanService: fixtures.loans)

        let increase = try increaseState.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(increase.feeMinor == 1_000)
        #expect(increase.amountMinor == 25_000)
        #expect(lent.fundedMinor == 125_000)
        #expect(lent.outstandingMinor == 125_000)

        // A repayment.
        let repaymentState = makeLoanState(account)
        repaymentState.loanAction = .repayment
        repaymentState.selectedLoanID = borrowed.id
        repaymentState.amountText = "400"
        repaymentState.feeText = "10"
        repaymentState.reloadLoans(loanService: fixtures.loans)

        let repayment = try repaymentState.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(repayment.feeMinor == 1_000)
        #expect(repayment.amountMinor == 40_000)
        #expect(borrowed.outstandingMinor == 60_000)

        // A Review/Edit conversion.
        let entry = try fixtures.ledger.record(
            kind: .expense, amountMinor: 5_000, account: account, payee: "Old")
        let convertState = EntryFormState(purpose: .review, entry: entry, accounts: [account])
        convertState.link = .loan
        convertState.amountText = "1000"
        convertState.payee = "Brenda"
        convertState.feeText = "10"

        let converted = try convertState.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(converted.feeMinor == 1_000)
        #expect(converted.amountMinor == 100_000)
        #expect(converted.loan?.principalMinor == 100_000)
        #expect(converted.loan?.outstandingMinor == 100_000)
    }

    // MARK: - Converting an existing entry

    @Test("Review converts an existing entry into a new loan in place")
    func reviewConvertsToNewLoan() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let category = makeCategory("Food", in: fixtures.context)
        let entry = try fixtures.ledger.record(
            kind: .expense,
            amountMinor: 10_000,
            account: account,
            category: category,
            payee: "Old",
            occurredAt: Date(timeIntervalSince1970: 1_000)
        )
        entry.rawMessage = "PAYBILL 1234"
        entry.status = .needsReview
        try fixtures.context.save()
        let originalID = entry.id

        let state = EntryFormState(
            purpose: .review, entry: entry, accounts: [account], categories: [category])
        state.link = .loan
        state.amountText = "1000"
        state.payee = "Brenda"
        state.occurredAt = Date(timeIntervalSince1970: 8_000)

        let saved = try state.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(saved === entry)
        #expect(entry.id == originalID)
        #expect(entry.rawMessage == "PAYBILL 1234")
        #expect(entry.kind == .loanOut)
        #expect(entry.amountMinor == 100_000)
        #expect(entry.loan?.counterparty == "Brenda")
        #expect(entry.payee == "Brenda")
        #expect(entry.lines?.isEmpty ?? true)
        #expect(entry.occurredAt == Date(timeIntervalSince1970: 8_000))
        #expect(account.balance.minorUnits == 400_000)
    }

    @Test("Edit converts an existing entry into a repayment of a chosen loan")
    func editConvertsToRepayment() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try fixtures.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)
        let entry = try fixtures.ledger.record(
            kind: .expense, amountMinor: 10_000, account: account, payee: "Paid")
        let originalID = entry.id

        let state = EntryFormState(purpose: .edit, entry: entry, accounts: [account])
        state.link = .loan
        state.loanAction = .repayment
        state.selectedLoanID = loan.id
        state.amountText = "400"
        state.reloadLoans(loanService: fixtures.loans)

        let saved = try state.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(saved === entry)
        #expect(entry.id == originalID)
        #expect(entry.kind == .loanRepaymentOut)
        #expect(entry.amountMinor == 40_000)
        #expect(entry.loan?.id == loan.id)
        #expect(loan.outstandingMinor == 60_000)
        #expect(account.balance.minorUnits == 560_000)
    }

    // MARK: - Non-loan fallthrough

    @Test("The loan overload saves ordinary entries exactly like the plain save")
    func nonLoanSaveFallsThrough() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)

        let state = EntryFormState(purpose: .create, accounts: [account])
        state.selectedAccountID = account.id
        state.amountText = "250"
        state.payee = "Shop"

        let created = try state.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(created.kind == .expense)
        #expect(created.amountMinor == 25_000)
        #expect(created.payee == "Shop")
        #expect(created.loan == nil)
        #expect(try fixtures.loans.fetchLoans().isEmpty)

        let editState = EntryFormState(purpose: .edit, entry: created, accounts: [account])
        editState.amountText = "300"
        let updated = try editState.save(ledger: fixtures.ledger, loan: fixtures.loans)

        #expect(updated === created)
        #expect(created.amountMinor == 30_000)
        #expect(account.balance.minorUnits == 470_000)
    }

    @Test("The loan overload refuses an entry that is already linked")
    func linkedEntryRefused() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try fixtures.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        let entry = try #require(loan.entries?.first)

        let state = EntryFormState(purpose: .edit, entry: entry, accounts: [account])
        #expect(throws: EntryFormError.linkedEntry) {
            try state.save(ledger: fixtures.ledger, loan: fixtures.loans)
        }
    }

    // MARK: - Losing content

    @Test("Converting warns only when the existing entry has content to lose")
    func conversionWarning() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let category = makeCategory("Food", in: fixtures.context)
        let entry = try fixtures.ledger.record(
            kind: .expense, amountMinor: 10_000, account: account, category: category)

        let withCategory = EntryFormState(
            purpose: .edit, entry: entry, accounts: [account], categories: [category])
        withCategory.link = .loan
        #expect(withCategory.linkConversionWouldDiscardContent)

        let bare = LedgerEntry(kind: .expense, amountMinor: 5_000)
        bare.account = account
        fixtures.context.insert(bare)
        try fixtures.context.save()

        let bareState = EntryFormState(purpose: .edit, entry: bare, accounts: [account])
        bareState.link = .loan
        #expect(!bareState.linkConversionWouldDiscardContent)

        let tag = Tag(name: "Fees")
        fixtures.context.insert(tag)
        let line = LedgerEntryLine(amountMinor: 5_000, tags: [tag])
        fixtures.context.insert(line)
        line.entry = bare
        bare.lines = [line]
        try fixtures.context.save()

        let taggedState = EntryFormState(purpose: .edit, entry: bare, accounts: [account])
        taggedState.link = .loan
        #expect(taggedState.linkConversionWouldDiscardContent)

        let createState = EntryFormState(purpose: .create, accounts: [account])
        createState.link = .loan
        createState.selectedCategoryID = category.id
        #expect(!createState.linkConversionWouldDiscardContent)
    }

    // MARK: - Switching links

    @Test("Linking keeps the fee, and unlinking clears the loan draft")
    func linkSwitchKeepsFee() {
        let state = EntryFormState(purpose: .create)
        state.feeText = "50"

        state.setLink(.loan)
        #expect(state.link == .loan)
        #expect(state.feeText == "50")

        state.loanAction = .repayment
        state.selectedLoanID = UUID()
        state.loanDueAt = Date()

        state.setLink(.none)
        #expect(state.link == .none)
        #expect(state.feeText == "50")
        #expect(state.selectedLoanID == nil)
        #expect(state.loanDueAt == nil)
        #expect(state.loanAction == .lendOrBorrow)
    }

    @Test("Switching to Transfer clears a loan link")
    func transferClearsLoanLink() throws {
        let fixtures = try makeFixtures()
        let account = try fixtures.accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let entry = try fixtures.ledger.record(kind: .expense, amountMinor: 1_000, account: account)
        let state = EntryFormState(purpose: .edit, entry: entry, accounts: [account])
        state.setLink(.loan)
        state.loanAction = .repayment
        state.selectedLoanID = UUID()
        state.loanDueAt = Date()

        state.setType(.transfer)

        #expect(state.type == .transfer)
        #expect(state.link == .none)
        #expect(state.selectedLoanID == nil)
        #expect(state.loanDueAt == nil)
        #expect(state.loanAction == .lendOrBorrow)
    }
}
