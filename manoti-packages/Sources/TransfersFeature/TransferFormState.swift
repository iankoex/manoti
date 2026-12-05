//
//  TransferFormState.swift
//  TransfersFeature
//

import AppModels
import AppServices
import Foundation
import Observation

@MainActor
@Observable
public final class TransferFormState {
    private let editingTransfer: Transfer?
    private let initialOccurredAt: Date?
    public var fromID: UUID? {
        didSet {
            if oldValue != fromID {
                receivedText = ""
            }
        }
    }
    public var toID: UUID? {
        didSet {
            if oldValue != toID {
                receivedText = ""
            }
        }
    }
    public var amountText = ""
    public var receivedText = ""
    public var feeText = ""
    public var note = ""
    public var occurredAt = Date.now

    public var accounts: [Account] = []

    public init(initialFrom: UUID? = nil) {
        self.editingTransfer = nil
        self.initialOccurredAt = nil
        self.fromID = initialFrom
    }

    public init(transfer: Transfer, occurredAt: Date? = nil) {
        self.editingTransfer = transfer
        self.initialOccurredAt = occurredAt
        self.fromID = transfer.outTransaction?.account?.id
        self.toID = transfer.inTransaction?.account?.id
    }

    public var activeAccounts: [Account] {
        accounts.filter { !$0.isArchived }
    }

    public var fromAccount: Account? {
        activeAccounts.first { $0.id == fromID }
    }

    public var toAccount: Account? {
        activeAccounts.first { $0.id == toID }
    }

    public var availableTargets: [Account] {
        activeAccounts.filter { $0.id != fromID }
    }

    public var requiresConvertedAmount: Bool {
        guard let fromAccount, let toAccount else {
            return false
        }

        return fromAccount.currency != toAccount.currency
    }

    public var canSave: Bool {
        guard let fromAccount, let toAccount, fromAccount.id != toAccount.id else {
            return false
        }

        guard let sent = MoneyParser.parse(amountText, defaultCurrency: fromAccount.currency),
            sent.money.minorUnits > 0
        else {
            return false
        }

        if requiresConvertedAmount {
            guard let received = MoneyParser.parse(receivedText, defaultCurrency: toAccount.currency),
                received.money.minorUnits > 0
            else {
                return false
            }
        }

        let trimmedFee = feeText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedFee.isEmpty {
            guard let fee = MoneyParser.parse(trimmedFee, defaultCurrency: fromAccount.currency),
                fee.money.minorUnits >= 0
            else {
                return false
            }
        }

        return true
    }

    public var balancePreview: [(name: String, balance: Money)]? {
        guard let fromAccount, let toAccount,
            let sent = MoneyParser.parse(amountText, defaultCurrency: fromAccount.currency)
        else {
            return nil
        }

        let fee = MoneyParser.parse(feeText, defaultCurrency: fromAccount.currency)?.money.minorUnits ?? 0
        let received =
            requiresConvertedAmount
            ? MoneyParser.parse(receivedText, defaultCurrency: toAccount.currency)?.money.minorUnits ?? 0
            : sent.money.minorUnits

        return [
            (
                fromAccount.displayName,
                Money(
                    minorUnits: fromAccount.balance.minorUnits - sent.money.minorUnits - fee,
                    currency: fromAccount.currency
                )
            ),
            (
                toAccount.displayName,
                Money(minorUnits: toAccount.balance.minorUnits + received, currency: toAccount.currency)
            ),
        ]
    }

    public func reload(accountService: AccountService) {
        accounts = (try? accountService.fetchAccounts()) ?? []
        guard let editingTransfer,
            let outLeg = editingTransfer.outTransaction,
            let inLeg = editingTransfer.inTransaction,
            let from = outLeg.account,
            let to = inLeg.account
        else { return }

        fromID = from.id
        toID = to.id
        amountText = Self.inputText(outLeg.amountMinor, currency: from.currency)
        receivedText = Self.inputText(inLeg.amountMinor, currency: to.currency)
        feeText = outLeg.feeMinor == 0 ? "" : Self.inputText(outLeg.feeMinor, currency: from.currency)
        note = editingTransfer.note
        // The two legs can carry different dates (for example, a bank alert received later
        // than the M-PESA receipt it belongs to). Open the editor on the leg the user
        // tapped so the date matches the entry they were looking at.
        occurredAt = initialOccurredAt ?? editingTransfer.occurredAt
    }

    public func selectDefaults() {
        if fromAccount == nil {
            fromID = activeAccounts.first?.id
        }

        if toAccount == nil || toAccount?.id == fromID {
            toID = availableTargets.first?.id
        }
    }

    public func save(transferService: TransferService) throws {
        guard let fromAccount, let toAccount else {
            throw TransferError.sameAccount
        }

        let sent = MoneyParser.parse(amountText, defaultCurrency: fromAccount.currency)?.money.minorUnits ?? 0
        let received =
            requiresConvertedAmount
            ? MoneyParser.parse(receivedText, defaultCurrency: toAccount.currency)?.money.minorUnits
            : sent

        let trimmedFee = feeText.trimmingCharacters(in: .whitespacesAndNewlines)
        let fee: Int64
        if trimmedFee.isEmpty {
            fee = 0
        } else {
            guard let parsed = MoneyParser.parse(trimmedFee, defaultCurrency: fromAccount.currency),
                parsed.money.minorUnits >= 0
            else {
                throw TransferError.invalidAmount
            }
            fee = parsed.money.minorUnits
        }

        if let editingTransfer {
            try transferService.update(
                editingTransfer,
                from: fromAccount,
                to: toAccount,
                amountOutMinor: sent,
                amountInMinor: received,
                feeMinor: fee,
                occurredAt: occurredAt,
                note: note
            )
        } else {
            try transferService.transfer(
                from: fromAccount,
                to: toAccount,
                amountOutMinor: sent,
                amountInMinor: received,
                feeMinor: fee,
                occurredAt: occurredAt,
                note: note
            )
        }
    }

    /// Plain decimal text for the amount fields.
    ///
    /// The fields sanitise typed text and treat a comma as a decimal separator, so pre-filling
    /// "KES 2,000.00" would be read back as "2.00". Keep the currency and grouping out.
    private static func inputText(_ minorUnits: Int64, currency: Currency) -> String {
        let money = Money(minorUnits: minorUnits, currency: currency)
        return NSDecimalNumber(decimal: money.decimalValue).stringValue
    }
}
