//
//  LearningSuggestionService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData

nonisolated public struct LearningSuggestion: Identifiable, Sendable, Equatable {
    public let id: String
    public let merchantKey: String
    public let merchantName: String
    public let categoryID: UUID
    public let categoryName: String
    public let count: Int
    public let conditions: SmartRuleConditions

    public init(
        id: String,
        merchantKey: String,
        merchantName: String,
        categoryID: UUID,
        categoryName: String,
        count: Int,
        conditions: SmartRuleConditions
    ) {
        self.id = id
        self.merchantKey = merchantKey
        self.merchantName = merchantName
        self.categoryID = categoryID
        self.categoryName = categoryName
        self.count = count
        self.conditions = conditions
    }
}

/// Proposes category rules only from explicit, repeated review choices.
///
/// It never uses auto-filed, ignored or unreviewed outcomes as positive evidence. Creating a
/// rule is a separate explicit action in the UI.
@MainActor
@Observable
public final class LearningSuggestionService {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public func suggestions(minimumCount: Int = 3) throws -> [LearningSuggestion] {
        guard minimumCount > 0 else {
            return []
        }

        let outcomes = try context.fetch(
            FetchDescriptor<SuggestionOutcome>(
                sortBy: [SortDescriptor(\SuggestionOutcome.createdAt, order: .reverse)]
            )
        )
        let categories = try context.fetch(FetchDescriptor<SpendingCategory>())
        let existingRules = try context.fetch(FetchDescriptor<SmartRule>())
        let categoryByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })

        var buckets: [String: [SuggestionOutcome]] = [:]

        for outcome in outcomes {
            guard outcome.origin == .explicit,
                outcome.merchantLearning == .rememberMerchant,
                outcome.countsAsCategoryConfirmation,
                !outcome.wasSplit,
                !outcome.merchantKey.isEmpty,
                let categoryID = outcome.chosenCategoryID,
                categoryByID[categoryID]?.isArchived == false
            else {
                continue
            }

            let key = "\(outcome.merchantKey)|\(categoryID.uuidString)"
            buckets[key, default: []].append(outcome)
        }

        var suggestions: [LearningSuggestion] = []

        for (key, rows) in buckets {
            let accounts = Set(rows.compactMap(\.accountID))
            guard accounts.count <= 1 else {
                continue
            }

            guard rows.count >= minimumCount,
                let latest = rows.first,
                let categoryID = latest.chosenCategoryID,
                let category = categoryByID[categoryID]
            else {
                continue
            }

            let merchantName = latest.merchantDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = merchantName.isEmpty ? latest.merchantKey : merchantName

            guard !hasExistingRule(for: displayName, categoryID: categoryID, in: existingRules) else {
                continue
            }

            suggestions.append(
                LearningSuggestion(
                    id: key,
                    merchantKey: latest.merchantKey,
                    merchantName: displayName,
                    categoryID: categoryID,
                    categoryName: category.name,
                    count: rows.count,
                    conditions: SmartRuleConditions(payeeContains: [displayName])
                )
            )
        }

        return suggestions.sorted { lhs, rhs in
            if lhs.count != rhs.count {
                return lhs.count > rhs.count
            }

            return lhs.merchantName.localizedCaseInsensitiveCompare(rhs.merchantName) == .orderedAscending
        }
    }

    @discardableResult
    public func createRule(from suggestion: LearningSuggestion) throws -> SmartRule {
        let categories = try context.fetch(FetchDescriptor<SpendingCategory>())
        guard let category = categories.first(where: { $0.id == suggestion.categoryID }) else {
            throw LearningSuggestionError.categoryMissing
        }

        let rules = try context.fetch(FetchDescriptor<SmartRule>())
        let priority = (rules.map(\.priority).max() ?? -1) + 1
        let rule = SmartRule(
            name: "\(suggestion.merchantName) → \(suggestion.categoryName)",
            priority: priority,
            conditions: suggestion.conditions,
            confidenceBoost: 0
        )
        rule.targetCategory = category
        context.insert(rule)
        try context.save()
        ManotiNotifications.postDataChanged()
        return rule
    }

    private func hasExistingRule(
        for merchantName: String,
        categoryID: UUID,
        in rules: [SmartRule]
    ) -> Bool {
        rules.contains { rule in
            guard rule.targetCategory?.id == categoryID else {
                return false
            }

            if let payees = rule.conditions.payeeContains, !payees.isEmpty {
                if payees.contains(where: {
                    $0.localizedCaseInsensitiveCompare(merchantName) == .orderedSame
                }) {
                    return true
                }
            }

            if let contextMerchant = rule.conditions.contextMerchant {
                return contextMerchant.localizedCaseInsensitiveCompare(merchantName) == .orderedSame
            }

            return false
        }
    }
}

nonisolated public enum LearningSuggestionError: Error, Equatable, LocalizedError {
    case categoryMissing

    public var errorDescription: String? {
        switch self {
            case .categoryMissing:
                return "That category is no longer available."
        }
    }
}
