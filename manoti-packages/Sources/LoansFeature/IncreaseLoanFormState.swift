//
//  IncreaseLoanFormState.swift
//  LoansFeature
//

import AppModels
import AppServices
import Foundation
import Observation

/// Editable state for adding principal to an existing loan.
///
/// Unlike a repayment there is no upper cap: adding more than the outstanding balance is
/// valid, and a settled loan can be increased (which reopens it). `LoanService` remains the
/// final authority if the loan changes while the sheet is open.
@MainActor
@Observable
public final class IncreaseLoanFormState {
    public let loan: Loan
    public var amountText = ""
    public var feeText = ""
    public var selectedAccountID: UUID?
    public var occurredAt = Date.now
    public var note = ""

    public var accounts: [Account] = []

    public init(loan: Loan) {
        self.loan = loan
    }

    public var activeAccounts: [Account] {
        accounts.filter { !$0.isArchived }
    }

    public var selectedAccount: Account? {
        guard let selectedAccountID else {
            return eligibleAccounts.first
        }

        return eligibleAccounts.first { $0.id == selectedAccountID }
    }

    public var eligibleAccounts: [Account] {
        activeAccounts.filter { $0.currency == loan.currency }
    }

    public var outstanding: Money {
        loan.outstanding
    }

    public var parsedAmount: Money? {
        guard let selectedAccount else {
            return nil
        }

        return MoneyParser.parse(amountText, defaultCurrency: selectedAccount.currency)?.money
    }

    /// The outstanding balance after the increase. There is no cap, so this only depends on
    /// the amount parsing above zero.
    public var newOutstandingPreview: Money? {
        guard let parsed = parsedAmount, parsed.minorUnits > 0 else {
            return nil
        }

        return Money(
            minorUnits: loan.outstandingMinor + parsed.minorUnits,
            currency: loan.currency
        )
    }

    /// The fee in the loan's currency. Empty text is no fee; unparseable or negative text
    /// stays visible so validation can block saving.
    public var feeMinor: Int64? {
        guard !feeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return 0
        }

        return MoneyParser.parse(feeText, defaultCurrency: loan.currency)?.money.minorUnits
    }

    public var canSave: Bool {
        guard let account = selectedAccount, account.currency == loan.currency else {
            return false
        }

        guard let parsed = MoneyParser.parse(amountText, defaultCurrency: account.currency),
            parsed.money.minorUnits > 0
        else {
            return false
        }

        guard let fee = feeMinor, fee >= 0 else {
            return false
        }

        // Money received (a borrowed increase) can't have a fee larger than the amount.
        return loan.direction == .lent || fee <= parsed.money.minorUnits
    }

    /// The first blocking problem, phrased for an inline red footer.
    public var validationMessage: String? {
        guard let account = selectedAccount else {
            return activeAccounts.isEmpty
                ? "Choose an account for the increase."
                : "Add a \(loan.currency.code) account for this loan."
        }

        guard account.currency == loan.currency else {
            return "Use a \(loan.currency.code) account for this loan."
        }

        guard let fee = feeMinor, fee >= 0 else {
            return LoanFormError.invalidFee.localizedDescription
        }

        guard !amountText.isEmpty else {
            return nil
        }

        guard let parsed = MoneyParser.parse(amountText, defaultCurrency: account.currency) else {
            return "Enter a valid amount."
        }

        guard parsed.money.minorUnits > 0 else {
            return "Enter an amount greater than zero."
        }

        if loan.direction == .borrowed, fee > parsed.money.minorUnits {
            return LoanFormError.feeExceedsAmount.localizedDescription
        }

        return nil
    }

    public func reload(accountService: AccountService) {
        accounts = (try? accountService.fetchAccounts(includeArchived: true)) ?? []
        selectDefaultAccount()
    }

    public func selectDefaultAccount() {
        if let selectedAccountID, eligibleAccounts.contains(where: { $0.id == selectedAccountID }) {
            return
        }

        selectedAccountID = eligibleAccounts.first?.id
    }

    @discardableResult
    public func save(loanService: LoanService) throws -> LedgerEntry {
        guard let account = selectedAccount else {
            throw LoanFormError.missingAccount
        }

        guard let parsed = MoneyParser.parse(amountText, defaultCurrency: account.currency),
            parsed.money.minorUnits > 0
        else {
            throw LoanFormError.invalidAmount
        }

        guard let fee = feeMinor, fee >= 0 else {
            throw LoanFormError.invalidFee
        }

        if loan.direction == .borrowed, fee > parsed.money.minorUnits {
            throw LoanFormError.feeExceedsAmount
        }

        return try loanService.addPrincipal(
            to: loan,
            amountMinor: parsed.money.minorUnits,
            account: account,
            occurredAt: occurredAt,
            note: note,
            feeMinor: fee
        )
    }
}
