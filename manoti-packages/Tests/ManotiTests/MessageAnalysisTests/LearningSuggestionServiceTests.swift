//
//  LearningSuggestionServiceTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Learning suggestions")
struct LearningSuggestionServiceTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        try SeedService(context: context).seedIfNeeded()
        return context
    }

    private func category(named name: String, in context: ModelContext) throws -> SpendingCategory {
        try #require(try context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.name == name })
    }

    @discardableResult
    private func outcome(
        merchant: String,
        category: SpendingCategory,
        learning: MerchantLearningChoice = .rememberMerchant,
        in context: ModelContext
    ) -> SuggestionOutcome {
        let row = SuggestionOutcome(
            merchantKey: MerchantKey.normalise(merchant),
            merchantDisplayName: merchant,
            outcome: .corrected,
            origin: .explicit,
            transactionKind: .expense,
            source: .message,
            currencyCode: "KES",
            merchantLearning: learning
        )
        row.chosenCategoryID = category.id
        context.insert(row)
        return row
    }

    @Test("Three explicit choices propose a rule")
    func proposesRule() throws {
        let context = try makeContext()
        let lunch = try category(named: "Lunch", in: context)

        for _ in 0..<3 {
            outcome(merchant: "Cafe", category: lunch, in: context)
        }
        try context.save()

        let suggestions = try LearningSuggestionService(context: context).suggestions()

        #expect(suggestions.count == 1)
        #expect(suggestions.first?.merchantName == "Cafe")
        #expect(suggestions.first?.categoryName == "Lunch")
        #expect(suggestions.first?.count == 3)
        #expect(suggestions.first?.conditions.payeeContains == ["Cafe"])
    }

    @Test("Just this time choices do not become a durable suggestion")
    func justThisTimeIsIgnored() throws {
        let context = try makeContext()
        let lunch = try category(named: "Lunch", in: context)

        for _ in 0..<5 {
            outcome(merchant: "Cafe", category: lunch, learning: .justThisTime, in: context)
        }
        try context.save()

        #expect(try LearningSuggestionService(context: context).suggestions().isEmpty)
    }

    @Test("Two choices are not enough")
    func twoChoicesAreNotEnough() throws {
        let context = try makeContext()
        let lunch = try category(named: "Lunch", in: context)

        for _ in 0..<2 {
            outcome(merchant: "Cafe", category: lunch, in: context)
        }
        try context.save()

        #expect(try LearningSuggestionService(context: context).suggestions().isEmpty)
    }

    @Test("Creating a suggestion adds a SmartRule targeting the category")
    func createsSmartRule() throws {
        let context = try makeContext()
        let lunch = try category(named: "Lunch", in: context)

        for _ in 0..<3 {
            outcome(merchant: "Cafe", category: lunch, in: context)
        }
        try context.save()

        let service = LearningSuggestionService(context: context)
        let suggestion = try #require(try service.suggestions().first)
        let before = try context.fetchCount(FetchDescriptor<SmartRule>())
        let rule = try service.createRule(from: suggestion)

        #expect(try context.fetchCount(FetchDescriptor<SmartRule>()) == before + 1)
        #expect(rule.targetCategory?.id == lunch.id)
        #expect(rule.conditions.payeeContains == ["Cafe"])
    }

    @Test("An existing rule suppresses the suggestion")
    func existingRuleSuppressesSuggestion() throws {
        let context = try makeContext()
        let lunch = try category(named: "Lunch", in: context)

        for _ in 0..<3 {
            outcome(merchant: "Cafe", category: lunch, in: context)
        }

        let rule = SmartRule(
            name: "Cafe",
            priority: 99,
            conditions: SmartRuleConditions(payeeContains: ["Cafe"])
        )
        rule.targetCategory = lunch
        context.insert(rule)
        try context.save()

        #expect(try LearningSuggestionService(context: context).suggestions().isEmpty)
    }
}
