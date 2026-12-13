//
//  MessagePairSuggestion.swift
//  AppServices
//

import AppModels
import Foundation

nonisolated public enum MessagePairReason: Equatable, Sendable {
    case sharedReference(String)
    case amountAndTime
    case amountAndTimeAmbiguous

    public var explanation: String {
        switch self {
            case .sharedReference(let reference):
                return "Both messages name the same reference: \(reference)."
            case .amountAndTime:
                return "No shared reference. The amount and time agree, so confirm only if these are the same movement."
            case .amountAndTimeAmbiguous:
                return "Several confirmations match this amount and time. Choose the one that belongs with this movement."
        }
    }
}

nonisolated public struct MessagePairSuggestion: Identifiable, Sendable, Equatable {
    public let id: String
    public let transaction: MessageAnalysisTemplate
    public let confirmation: MessageAnalysisTemplate
    public let reason: MessagePairReason

    public init(
        id: String,
        transaction: MessageAnalysisTemplate,
        confirmation: MessageAnalysisTemplate,
        reason: MessagePairReason
    ) {
        self.id = id
        self.transaction = transaction
        self.confirmation = confirmation
        self.reason = reason
    }
}

/// Finds candidate transaction/confirmation pairs using the same reference-first rule as ingest.
///
/// This does not link anything itself. The review action retries both messages through normal
/// ingest, so the existing correlator and Review policy still decide what happens.
nonisolated public enum MessagePairSuggestionService {
    private static let confirmationWindow: TimeInterval = 10 * 60

    public static func suggestions(
        for templates: [MessageAnalysisTemplate]
    ) -> [MessagePairSuggestion] {
        let transactions = templates.filter { $0.messageRole == .transaction }
        let confirmations = templates.filter { $0.messageRole == .confirmation }
        guard !transactions.isEmpty, !confirmations.isEmpty else {
            return []
        }

        var suggestions: [MessagePairSuggestion] = []
        var usedConfirmations = Set<String>()

        for transaction in transactions {
            let transactionReferences = referenceKeys(of: transaction)
            let referenceMatches = confirmations.filter { confirmation in
                guard !usedConfirmations.contains(confirmation.id) else {
                    return false
                }

                return !transactionReferences.isDisjoint(with: referenceKeys(of: confirmation))
            }

            if !referenceMatches.isEmpty {
                for confirmation in referenceMatches {
                    let shared =
                        transactionReferences
                        .intersection(referenceKeys(of: confirmation))
                        .sorted()
                        .first ?? ""
                    suggestions.append(
                        MessagePairSuggestion(
                            id: "\(transaction.id)|\(confirmation.id)",
                            transaction: transaction,
                            confirmation: confirmation,
                            reason: .sharedReference(shared)
                        )
                    )
                    usedConfirmations.insert(confirmation.id)
                }
                continue
            }

            let matches = amountAndTimeMatches(
                transaction: transaction,
                confirmations: confirmations,
                used: usedConfirmations
            )

            let reason: MessagePairReason = matches.count > 1 ? .amountAndTimeAmbiguous : .amountAndTime
            for match in matches {
                suggestions.append(
                    MessagePairSuggestion(
                        id: "\(transaction.id)|\(match.id)",
                        transaction: transaction,
                        confirmation: match,
                        reason: reason
                    )
                )
                usedConfirmations.insert(match.id)
            }
        }

        return suggestions.sorted { lhs, rhs in
            rank(lhs.reason) < rank(rhs.reason)
        }
    }

    private static func amountAndTimeMatches(
        transaction: MessageAnalysisTemplate,
        confirmations: [MessageAnalysisTemplate],
        used: Set<String>
    ) -> [MessageAnalysisTemplate] {
        guard let transactionAmount = amount(of: transaction),
            let transactionDate = date(of: transaction)
        else {
            return []
        }

        return confirmations.filter { confirmation in
            guard !used.contains(confirmation.id),
                let confirmationAmount = amount(of: confirmation),
                confirmationAmount == transactionAmount,
                let confirmationDate = date(of: confirmation)
            else {
                return false
            }

            return abs(confirmationDate.timeIntervalSince(transactionDate)) <= confirmationWindow
        }
    }

    private static func referenceKeys(of template: MessageAnalysisTemplate) -> Set<String> {
        var keys = Set<String>()

        for id in ["reference", "counterpart"] {
            guard
                let value = template.fields.first(where: {
                    $0.id == id && !$0.isUncertain
                })?.value
            else {
                continue
            }

            let key = value.uppercased().filter { $0.isLetter || $0.isNumber }
            if !key.isEmpty {
                keys.insert(key)
            }
        }

        if let counterpart = template.counterpartReference {
            let key = counterpart.uppercased().filter { $0.isLetter || $0.isNumber }
            if !key.isEmpty {
                keys.insert(key)
            }
        }

        return keys
    }

    private static func amount(of template: MessageAnalysisTemplate) -> Int64? {
        guard
            let value = template.fields.first(where: {
                $0.id == "amount" && !$0.isUncertain
            })?.value
        else {
            return nil
        }

        return MoneyParser.parse(value)?.money.minorUnits
    }

    private static func date(of template: MessageAnalysisTemplate) -> Date? {
        guard
            let value = template.fields.first(where: {
                $0.id == "dateTime" && !$0.isUncertain
            })?.value
        else {
            return nil
        }

        let result = DateExtractor.extract(date: value, time: nil, ampm: nil, fallback: Date())
        return result.fromMessage ? result.date : nil
    }

    private static func rank(_ reason: MessagePairReason) -> Int {
        switch reason {
            case .sharedReference:
                return 0
            case .amountAndTime:
                return 1
            case .amountAndTimeAmbiguous:
                return 2
        }
    }
}
