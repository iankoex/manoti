//
//  MessageAnalysisRuleServiceTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Message analysis rule service")
struct MessageAnalysisRuleServiceTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        try SeedService(context: context).seedIfNeeded()
        return context
    }

    private func template(messageID: UUID) -> MessageAnalysisTemplate {
        let raw = "Paid KES 1,200.00 to Cafe on 01/12/26 10:00 AM REF123456"
        return MessageAnalysisTemplate(
            id: "template",
            name: "Merchant payment",
            sender: "BANK",
            examples: [raw],
            fields: [
                MessageAnalysisField(id: "amount", label: "Amount", value: "KES 1,200.00", isUncertain: false),
                MessageAnalysisField(id: "dateTime", label: "Date", value: "01/12/26 10:00 AM", isUncertain: false),
                MessageAnalysisField(id: "merchant", label: "Merchant", value: "Cafe", isUncertain: false),
                MessageAnalysisField(id: "reference", label: "Reference", value: "REF123456", isUncertain: false),
            ],
            issues: [],
            expectedResult: "Expense · KES 1,200.00 · Cafe",
            rawExamples: [raw],
            messageIDs: [messageID],
            messageType: .expense,
            messageRole: .transaction
        )
    }

    @Test("Saving a rule and retrying reads the selected messages")
    func saveAndRetry() throws {
        let context = try makeContext()
        let message = UnparsedMessage(
            rawText: "Paid KES 1,200.00 to Cafe on 01/12/26 10:00 AM REF123456",
            sender: "BANK",
            receivedAt: Date()
        )
        context.insert(message)
        try context.save()

        let inboxService = InboxService(context: context)
        let service = MessageAnalysisRuleService(
            context: context,
            ruleService: RuleService(context: context),
            inboxService: inboxService
        )

        let candidate = try service.candidate(for: template(messageID: message.id))
        let result = try service.save(
            candidate,
            selectedMessageIDs: [message.id],
            retrying: [message.id]
        )

        #expect(result.retriedCount == 1)
        #expect(result.remainingUnreadableCount == 0)
        #expect(try context.fetchCount(FetchDescriptor<UnparsedMessage>()) == 0)

        let rules = try context.fetch(FetchDescriptor<ParseRule>())
        #expect(rules.contains { $0.name == "Merchant payment" })
        #expect(try context.fetchCount(FetchDescriptor<LedgerEntry>()) == 1)
    }

    @Test("A rule that also reads other unreadable messages is blocked")
    func collisionBlocksSave() throws {
        let context = try makeContext()
        let selected = UnparsedMessage(
            rawText: "Paid KES 1,200.00 to Cafe on 01/12/26 10:00 AM REF123456",
            sender: "BANK",
            receivedAt: Date()
        )
        let other = UnparsedMessage(
            rawText: "Paid KES 350.00 to Cafe on 02/12/26 11:00 AM REF987654",
            sender: "BANK",
            receivedAt: Date()
        )
        context.insert(selected)
        context.insert(other)
        try context.save()

        let service = MessageAnalysisRuleService(
            context: context,
            ruleService: RuleService(context: context),
            inboxService: InboxService(context: context)
        )
        let candidate = try service.candidate(for: template(messageID: selected.id))

        do {
            _ = try service.save(candidate, selectedMessageIDs: [selected.id])
            Issue.record("Expected a collision")
        } catch let error as ParseRuleBuildError {
            #expect(error.localizedDescription.contains("other unreadable"))
        }
    }

    @Test("Saving without retry keeps the unreadable message")
    func saveWithoutRetry() throws {
        let context = try makeContext()
        let message = UnparsedMessage(
            rawText: "Paid KES 1,200.00 to Cafe on 01/12/26 10:00 AM REF123456",
            sender: "BANK",
            receivedAt: Date()
        )
        context.insert(message)
        try context.save()

        let service = MessageAnalysisRuleService(
            context: context,
            ruleService: RuleService(context: context),
            inboxService: InboxService(context: context)
        )

        let candidate = try service.candidate(for: template(messageID: message.id))
        let result = try service.save(candidate, selectedMessageIDs: [message.id])

        #expect(result.retriedCount == 0)
        #expect(result.remainingUnreadableCount == 1)
        #expect(try context.fetchCount(FetchDescriptor<UnparsedMessage>()) == 1)
    }
}
