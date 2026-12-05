//
//  WorkspaceExpenseDraft.swift
//  SharingFeature
//

import AppModels
import Foundation

/// The editable fields of a shared expense. Parsing and validation live here so the
/// editor's save-state logic can be tested without rendering a view.
nonisolated public struct WorkspaceExpenseDraft: Equatable {
    public var amountText: String
    public var payee: String
    public var note: String
    public var occurredAt: Date
    public var tagID: UUID?
    public var status: WorkspaceExpenseStatus
    public let currency: Currency

    public init(
        amountText: String = "",
        payee: String = "",
        note: String = "",
        occurredAt: Date = Date(),
        tagID: UUID? = nil,
        status: WorkspaceExpenseStatus = .confirmed,
        currency: Currency
    ) {
        self.amountText = amountText
        self.payee = payee
        self.note = note
        self.occurredAt = occurredAt
        self.tagID = tagID
        self.status = status
        self.currency = currency
    }

    public init(expense: SharedExpense, currency: Currency) {
        let money = Money(minorUnits: expense.amountMinor, currency: currency)
        self.init(
            amountText: NSDecimalNumber(decimal: money.decimalValue).stringValue,
            payee: expense.payee,
            note: expense.note,
            occurredAt: expense.occurredAt,
            tagID: expense.tagID,
            status: expense.status,
            currency: currency
        )
    }

    /// A positive amount in the workspace currency, or nil when the field is not usable.
    public var amountMinor: Int64? {
        guard let parsed = MoneyParser.parse(amountText, defaultCurrency: currency)?.money,
            parsed.minorUnits > 0
        else {
            return nil
        }

        return parsed.minorUnits
    }

    public var trimmedPayee: String {
        payee.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var validationMessage: String? {
        guard !amountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        return amountMinor == nil ? "Enter an amount greater than zero." : nil
    }

    public var canSave: Bool {
        amountMinor != nil
    }
}
