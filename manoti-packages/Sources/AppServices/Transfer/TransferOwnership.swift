//
//  TransferOwnership.swift
//  AppServices
//

import AppModels
import Foundation

/// Decides whether a parsed message really describes an internal transfer.
///
/// The parser recognises transfer wording, but wording alone does not prove the money moved
/// between two of the person's accounts. A transfer leg is only kept when the message names an
/// account the person owns; anything else is spending or income.
nonisolated public struct TransferOwnership {
    /// The bundled withdrawal rule. A withdrawal is always a transfer leg: the till number in
    /// the message identifies the agent, and the money lands in the person's cash account, which
    /// the reconciliation step picks.
    ///
    /// `ParseRule` has no stable key, so the rule is recognised by name. The old provider-named
    /// name stays readable: a store that has not yet taken the renamed bundled rules must still
    /// treat a withdrawal as a transfer rather than spending.
    static let cashWithdrawalRuleNames: Set<String> = [
        "Cash withdrawal",
        "M-PESA cash withdrawal",
    ]

    static func isCashWithdrawal(_ ruleName: String) -> Bool {
        cashWithdrawalRuleNames.contains { $0.caseInsensitiveCompare(ruleName) == .orderedSame }
    }

    private let accountService: AccountService

    public init(accountService: AccountService) {
        self.accountService = accountService
    }

    public func resolvedKind(for message: ParsedMessage) -> LedgerEntryKind {
        switch message.messageType {
            case .transferOut:
                return namesOwnDestination(in: message) ? .transferOut : .expense
            case .transferIn:
                return accountService.account(matchingText: message.payee) == nil ? .income : .transferIn
            default:
                return message.messageType
        }
    }

    /// The message says "own account", or its destination is one of the person's accounts in
    /// the same currency.
    private func namesOwnDestination(in message: ParsedMessage) -> Bool {
        if Self.isCashWithdrawal(message.ruleName) {
            return true
        }

        if message.rawText.localizedCaseInsensitiveContains("own account") {
            return true
        }

        guard !message.accountHint.isEmpty,
            let account = accountService.account(forIdentifier: message.accountHint)
        else {
            return false
        }

        return account.currencyCode == message.currencyCode
    }
}
