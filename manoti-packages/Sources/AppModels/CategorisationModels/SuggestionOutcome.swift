//
//  SuggestionOutcome.swift
//  AppModels
//

import Foundation
import SwiftData

/// What happened to a suggestion when a transaction was reviewed.
nonisolated public enum SuggestionOutcomeKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case accepted
    case corrected
    case noCategory = "blank"
    case split
    case ignored
    case automaticallyFiled = "automatic"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .accepted: "Accepted"
            case .corrected: "Corrected"
            case .noCategory: "No category"
            case .split: "Split"
            case .ignored: "Ignored"
            case .automaticallyFiled: "Filed automatically"
        }
    }
}

/// What the person asked Manoti to learn from a reviewed suggestion.
///
/// The default is deliberately "just this time": reviewing a transaction must not teach a
/// merchant preference unless the person explicitly asks for it.
nonisolated public enum MerchantLearningChoice: String, CaseIterable, Codable, Sendable, Identifiable {
    case justThisTime = "justThisTime"
    case rememberMerchant = "rememberMerchant"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .justThisTime: "Just this time"
            case .rememberMerchant: "Remember this for this merchant"
        }
    }

    /// True only when the person explicitly asked to update merchant memory.
    public var teachesMerchantMemory: Bool {
        self == .rememberMerchant
    }
}

/// Whether the person made the choice, or Manoti made it without review.
nonisolated public enum SuggestionOutcomeOrigin: String, CaseIterable, Codable, Sendable {
    case explicit
    case automatic
    case unreviewed

    public var displayName: String {
        switch self {
            case .explicit: "Explicit"
            case .automatic: "Automatic"
            case .unreviewed: "Unreviewed"
        }
    }
}

/// One durable record of what happened to a suggestion.
///
/// This is an audit row, not a source of truth for the ledger. It stores references (IDs and
/// the normalised merchant key) rather than copying message text, so a learned choice can be
/// explained and reversed without retaining the original message.
@Model
public final class SuggestionOutcome {
    public var id: UUID = UUID()
    public var createdAt: Date = Date()

    /// The normalised merchant identity the outcome applies to.
    public var merchantKey: String = ""
    public var merchantDisplayName: String = ""
    /// Reference to the merchant memory this outcome taught, when one existed.
    public var merchantMemoryID: UUID?
    /// Reference to the reviewed ledger entry.
    public var entryID: UUID?

    public var outcomeRaw: String = SuggestionOutcomeKind.accepted.rawValue
    public var originRaw: String = SuggestionOutcomeOrigin.explicit.rawValue
    /// Whether the review taught the merchant memory or applied only to this entry.
    /// Defaults to "just this time" for rows written before the choice existed.
    public var merchantLearningChoiceRaw: String = MerchantLearningChoice.justThisTime.rawValue

    /// The reviewed transaction's kind. It can differ from the category kind (for example a
    /// transfer has no category lines at all).
    public var transactionKindRaw: String = LedgerEntryKind.expense.rawValue
    public var sourceRaw: String = LedgerEntrySource.manual.rawValue
    public var accountID: UUID?
    public var currencyCode: String = ""
    public var amountMinor: Int64 = 0
    /// True when the review changed the payee away from the message-provided name.
    public var payeeEdited: Bool = false
    /// The category kind in play: expense or income.
    public var categoryKindRaw: String = CategoryKind.expense.rawValue
    public var wasSplit: Bool = false

    /// The category the suggestion offered, if there was one.
    public var suggestedCategoryID: UUID?
    /// The category the user left the entry with, if any.
    public var chosenCategoryID: UUID?
    /// The account the suggestion offered, if there was one.
    public var suggestedAccountID: UUID?
    /// The account the user left the entry with, if any.
    public var chosenAccountID: UUID?
    /// Categories used by a split, JSON-encoded. Order follows the entry's lines.
    public var splitCategoryIDsJSON: String = ""

    public init(
        merchantKey: String,
        merchantDisplayName: String,
        outcome: SuggestionOutcomeKind,
        origin: SuggestionOutcomeOrigin,
        transactionKind: LedgerEntryKind,
        source: LedgerEntrySource,
        currencyCode: String,
        createdAt: Date = Date(),
        merchantLearning: MerchantLearningChoice = .justThisTime
    ) {
        self.id = UUID()
        self.createdAt = createdAt
        self.merchantKey = merchantKey
        self.merchantDisplayName = merchantDisplayName
        self.outcomeRaw = outcome.rawValue
        self.originRaw = origin.rawValue
        self.merchantLearningChoiceRaw = merchantLearning.rawValue
        self.transactionKindRaw = transactionKind.rawValue
        self.sourceRaw = source.rawValue
        self.currencyCode = currencyCode
    }

    public var outcome: SuggestionOutcomeKind {
        get { SuggestionOutcomeKind(rawValue: outcomeRaw) ?? .accepted }
        set { outcomeRaw = newValue.rawValue }
    }

    public var origin: SuggestionOutcomeOrigin {
        get { SuggestionOutcomeOrigin(rawValue: originRaw) ?? .explicit }
        set { originRaw = newValue.rawValue }
    }

    public var merchantLearning: MerchantLearningChoice {
        get { MerchantLearningChoice(rawValue: merchantLearningChoiceRaw) ?? .justThisTime }
        set { merchantLearningChoiceRaw = newValue.rawValue }
    }

    public var transactionKind: LedgerEntryKind {
        get { LedgerEntryKind(rawValue: transactionKindRaw) ?? .expense }
        set { transactionKindRaw = newValue.rawValue }
    }

    public var source: LedgerEntrySource {
        get { LedgerEntrySource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    public var categoryKind: CategoryKind {
        get { CategoryKind(rawValue: categoryKindRaw) ?? .expense }
        set { categoryKindRaw = newValue.rawValue }
    }

    public var splitCategoryIDs: [UUID] {
        get {
            guard let data = splitCategoryIDsJSON.data(using: .utf8),
                let ids = try? JSONDecoder().decode([String].self, from: data)
            else {
                return []
            }

            return ids.compactMap { UUID(uuidString: $0) }
        }
        set {
            let ids = newValue.map(\.uuidString)

            guard let data = try? JSONEncoder().encode(ids),
                let json = String(data: data, encoding: .utf8)
            else {
                splitCategoryIDsJSON = ""
                return
            }

            splitCategoryIDsJSON = json
        }
    }

    /// True only for a choice the person made. Automatic and unreviewed rows are evidence
    /// that something happened, not permission to treat the value as a user preference.
    public var isExplicitUserChoice: Bool {
        origin == .explicit
    }

    /// True only when an explicit choice left the entry with a category or a split. Ignored
    /// and blank outcomes are deliberate, but they are not category confirmations.
    public var countsAsCategoryConfirmation: Bool {
        guard isExplicitUserChoice else {
            return false
        }

        switch outcome {
            case .accepted, .corrected, .split:
                return true
            case .noCategory, .ignored, .automaticallyFiled:
                return false
        }
    }

    /// True when the person accepted the exact category a suggestion offered.
    public var acceptedSuggestion: Bool {
        guard isExplicitUserChoice, outcome == .accepted, let suggestedCategoryID else {
            return false
        }

        return suggestedCategoryID == chosenCategoryID
    }
}
