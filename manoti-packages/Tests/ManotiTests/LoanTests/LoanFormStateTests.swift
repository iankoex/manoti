//
//  LoanFormStateTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices
@testable import LoansFeature

private struct LoanFormServices {
    let accounts: AccountService
    let loans: LoanService
    let context: ModelContext
}

@MainActor
private func makeLoanFormServices() throws -> LoanFormServices {
    let container = try ModelContainerFactory.make(inMemory: true)
    let context = ModelContext(container)
    return LoanFormServices(
        accounts: AccountService(context: context),
        loans: LoanService(context: context),
        context: context
    )
}

@MainActor
@Suite("Loan cash forms")
struct LoanCashFormTests {
    @Test("A repayment cannot exceed the outstanding balance")
    func repaymentRejectsOverpayment() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "1,000.01"

        #expect(state.canSave == false)
        #expect(state.validationMessage?.contains("cannot exceed") == true)

        #expect(throws: LoanError.overpayment) {
            try state.save(loanService: services.loans)
        }

        #expect(loan.outstandingMinor == 100_000)
        #expect(loan.entries?.count == 1)
    }

    @Test("A repayment previews the remaining balance")
    func repaymentPreviewsRemaining() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "400"

        #expect(state.canSave)
        #expect(state.remainingPreview?.minorUnits == 60_000)
        #expect(state.selectedAccount?.id == account.id)

        try state.save(loanService: services.loans)

        #expect(loan.outstandingMinor == 60_000)
        #expect(account.balance.minorUnits == 440_000)
    }

    @Test("An empty repayment fee is zero and can be saved")
    func repaymentEmptyFeeIsZero() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "400"

        #expect(state.feeMinor == 0)
        #expect(state.canSave)
        #expect(state.validationMessage == nil)

        let entry = try state.save(loanService: services.loans)
        #expect(entry.feeMinor == 0)
        #expect(loan.outstandingMinor == 60_000)
    }

    @Test("A repayment fee is saved without changing the outstanding")
    func repaymentSavesFee() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "400"
        state.feeText = "10"

        #expect(state.feeMinor == 1_000)
        #expect(state.canSave)

        let entry = try state.save(loanService: services.loans)
        #expect(entry.feeMinor == 1_000)
        #expect(loan.outstandingMinor == 60_000)
        #expect(account.balance.minorUnits == 439_000)
    }

    @Test("An invalid repayment fee blocks saving")
    func repaymentInvalidFeeBlocksSave() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "400"

        state.feeText = "not money"
        #expect(state.feeMinor == nil)
        #expect(state.canSave == false)
        #expect(state.validationMessage == "Enter a fee of zero or more.")

        state.feeText = "-5"
        #expect(state.feeMinor == -500)
        #expect(state.canSave == false)
        #expect(state.validationMessage == "Enter a fee of zero or more.")

        #expect(throws: LoanFormError.invalidFee) {
            try state.save(loanService: services.loans)
        }

        // The fee error stays visible even before an amount is typed.
        state.amountText = ""
        #expect(state.validationMessage == "Enter a fee of zero or more.")
        #expect(loan.entries?.count == 1)
    }

    @Test("A received repayment fee cannot exceed the amount")
    func repaymentIncomingFeeCap() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "400"
        state.feeText = "401"

        #expect(state.canSave == false)
        #expect(state.validationMessage == "The fee can't be more than the amount.")

        #expect(throws: LoanFormError.feeExceedsAmount) {
            try state.save(loanService: services.loans)
        }
    }

    @Test("A paid-out repayment fee may exceed the amount")
    func repaymentOutgoingFeeHasNoCap() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "400"
        state.feeText = "401"

        #expect(state.canSave)
        #expect(state.validationMessage == nil)
    }

    @Test("The remaining preview ignores the fee")
    func repaymentPreviewIgnoresFee() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "400"
        state.feeText = "10"

        #expect(state.remainingPreview?.minorUnits == 60_000)
    }

    @Test("A final repayment with a fee settles the loan")
    func repaymentWithFeeSettles() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let state = RepaymentFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "1,000"
        state.feeText = "5"

        #expect(state.canSave)

        let entry = try state.save(loanService: services.loans)
        #expect(entry.feeMinor == 500)
        #expect(loan.status == .settled)
        #expect(loan.outstandingMinor == 0)
        #expect(account.balance.minorUnits == 499_500)
    }
}

@MainActor
@Suite("Increase loan form")
struct IncreaseLoanFormStateTests {
    @Test("A zero or unparseable amount cannot be saved")
    func invalidAmountCannotSave() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)

        #expect(state.canSave == false)

        state.amountText = "0"
        #expect(state.canSave == false)

        state.amountText = "not money"
        #expect(state.canSave == false)
    }

    @Test("Archived accounts are excluded from the picker")
    func archivedAccountsAreExcluded() throws {
        let services = try makeLoanFormServices()
        let active = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let archived = try services.accounts.create(
            name: "Old Bank", kind: .bank, openingBalanceMinor: 100_000)
        try services.accounts.archive(archived)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: active)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"

        #expect(state.activeAccounts.map(\.id) == [active.id])
        #expect(state.eligibleAccounts.map(\.id) == [active.id])
        #expect(state.selectedAccount?.id == active.id)
        #expect(state.canSave)
    }

    @Test("Currency-mismatched accounts are excluded from the picker")
    func currencyMismatchedAccountsAreExcluded() throws {
        let services = try makeLoanFormServices()
        let kesAccount = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let usdAccount = try services.accounts.create(
            name: "US Wallet", kind: .bank, currencyCode: "USD", openingBalanceMinor: 10_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: kesAccount)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"

        #expect(state.activeAccounts.map(\.id) == [kesAccount.id, usdAccount.id])
        #expect(state.eligibleAccounts.map(\.id) == [kesAccount.id])
        #expect(state.selectedAccount?.id == kesAccount.id)
        #expect(state.canSave)
    }

    @Test("An increase with no eligible account cannot be saved")
    func missingEligibleAccountCannotSave() throws {
        let services = try makeLoanFormServices()
        _ = try services.accounts.create(
            name: "US Wallet", kind: .bank, currencyCode: "USD", openingBalanceMinor: 10_000)
        let kesAccount = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: kesAccount)
        try services.accounts.archive(kesAccount)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"

        #expect(state.eligibleAccounts.isEmpty)
        #expect(state.selectedAccount == nil)
        #expect(state.canSave == false)
        #expect(state.validationMessage?.contains("KES") == true)
    }

    @Test("A valid increase funds the loan and moves the account balance")
    func saveIncreaseMovesBalance() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let lent = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        let borrowed = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let lentState = IncreaseLoanFormState(loan: lent)
        lentState.reload(accountService: services.accounts)
        lentState.amountText = "500"

        #expect(lentState.canSave)
        let lentEntry = try lentState.save(loanService: services.loans)
        #expect(lentEntry.kind == .loanOut)

        #expect(lent.outstandingMinor == 150_000)
        #expect(lent.principalMinor == 100_000)
        #expect(account.balance.minorUnits == 450_000)

        let borrowedState = IncreaseLoanFormState(loan: borrowed)
        borrowedState.reload(accountService: services.accounts)
        borrowedState.amountText = "2,500"

        let borrowedEntry = try borrowedState.save(loanService: services.loans)
        #expect(borrowedEntry.kind == .loanIn)

        #expect(borrowed.outstandingMinor == 350_000)
        #expect(account.balance.minorUnits == 700_000)
    }

    @Test("A settled loan can be increased, reopens and shows the new outstanding")
    func settledLoanIncreaseReopens() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)
        try services.loans.addRepayment(to: loan, amountMinor: 100_000, account: account)

        #expect(loan.status == .settled)
        #expect(loan.outstandingMinor == 0)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"

        #expect(state.canSave)
        try state.save(loanService: services.loans)

        #expect(loan.status == .open)
        #expect(loan.outstandingMinor == 50_000)
        #expect(account.balance.minorUnits == 550_000)
    }

    @Test("An increase larger than the outstanding is accepted")
    func increaseHasNoCap() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 1_000_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "2,500"

        #expect(state.canSave)
        #expect(state.validationMessage == nil)

        try state.save(loanService: services.loans)

        #expect(loan.outstandingMinor == 350_000)
        #expect(account.balance.minorUnits == 650_000)
    }

    @Test("The preview is the outstanding plus the amount")
    func previewEqualsOutstandingPlusAmount() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        try services.loans.addRepayment(to: loan, amountMinor: 40_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "250"

        #expect(loan.outstandingMinor == 60_000)
        #expect(state.newOutstandingPreview?.minorUnits == 85_000)

        state.amountText = "0"
        #expect(state.newOutstandingPreview == nil)
    }

    @Test("An empty increase fee is zero and can be saved")
    func increaseEmptyFeeIsZero() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"

        #expect(state.feeMinor == 0)
        #expect(state.canSave)
        #expect(state.validationMessage == nil)

        let entry = try state.save(loanService: services.loans)
        #expect(entry.feeMinor == 0)
        #expect(loan.outstandingMinor == 150_000)
    }

    @Test("An increase fee is saved without changing the outstanding")
    func increaseSavesFee() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"
        state.feeText = "10"

        #expect(state.feeMinor == 1_000)
        #expect(state.canSave)

        let entry = try state.save(loanService: services.loans)
        #expect(entry.feeMinor == 1_000)
        #expect(loan.outstandingMinor == 150_000)
        #expect(account.balance.minorUnits == 349_000)
    }

    @Test("An invalid increase fee blocks saving")
    func increaseInvalidFeeBlocksSave() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"

        state.feeText = "not money"
        #expect(state.feeMinor == nil)
        #expect(state.canSave == false)
        #expect(state.validationMessage == "Enter a fee of zero or more.")

        state.feeText = "-5"
        #expect(state.feeMinor == -500)
        #expect(state.canSave == false)
        #expect(state.validationMessage == "Enter a fee of zero or more.")

        #expect(throws: LoanFormError.invalidFee) {
            try state.save(loanService: services.loans)
        }

        // The fee error stays visible even before an amount is typed.
        state.amountText = ""
        #expect(state.validationMessage == "Enter a fee of zero or more.")
        #expect(loan.entries?.count == 1)
    }

    @Test("A borrowed increase fee cannot exceed the amount")
    func increaseIncomingFeeCap() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .borrowed, counterparty: "Brian", principalMinor: 100_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"
        state.feeText = "501"

        #expect(state.canSave == false)
        #expect(state.validationMessage == "The fee can't be more than the amount.")

        #expect(throws: LoanFormError.feeExceedsAmount) {
            try state.save(loanService: services.loans)
        }
    }

    @Test("A lent increase fee may exceed the amount")
    func increaseOutgoingFeeHasNoCap() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "500"
        state.feeText = "501"

        #expect(state.canSave)
        #expect(state.validationMessage == nil)
    }

    @Test("The new outstanding preview ignores the fee")
    func increasePreviewIgnoresFee() throws {
        let services = try makeLoanFormServices()
        let account = try services.accounts.create(
            name: "M-Pesa", kind: .mobileMoney, openingBalanceMinor: 500_000)
        let loan = try services.loans.create(
            direction: .lent, counterparty: "Brenda", principalMinor: 100_000, account: account)
        try services.loans.addRepayment(to: loan, amountMinor: 40_000, account: account)

        let state = IncreaseLoanFormState(loan: loan)
        state.reload(accountService: services.accounts)
        state.amountText = "250"
        state.feeText = "10"

        #expect(state.newOutstandingPreview?.minorUnits == 85_000)
    }
}
