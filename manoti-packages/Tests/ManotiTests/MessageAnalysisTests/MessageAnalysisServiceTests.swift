//
//  MessageAnalysisServiceTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Message analysis service")
struct MessageAnalysisServiceTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.make(inMemory: true)
        return ModelContext(container)
    }

    private func insertMessage(
        _ text: String,
        sender: String = "BANK",
        into context: ModelContext
    ) {
        context.insert(
            UnparsedMessage(
                rawText: text,
                sender: sender,
                receivedAt: Date(timeIntervalSince1970: 1_800_000_000)
            )
        )
    }

    private func sampleTemplate(id: String) -> MessageAnalysisTemplate {
        MessageAnalysisTemplate(
            id: id,
            name: "Merchant payment",
            sender: "BANK",
            examples: ["Paid KES 1,200.00 to Cafe"],
            fields: [
                MessageAnalysisField(id: "amount", label: "Amount", value: "KES 1,200.00", isUncertain: false)
            ],
            issues: [],
            expectedResult: "Expense · KES 1,200.00 · Cafe"
        )
    }

    @Test("No unreadable messages is reported without calling the model")
    func noMessages() async throws {
        let context = try makeContext()
        let analyser = FakeMessageAnalyser()
        let service = MessageAnalysisService(
            inboxService: InboxService(context: context),
            analyser: analyser
        )

        do {
            _ = try await service.analyse()
            Issue.record("Expected noMessages")
        } catch let error as MessageAnalysisError {
            #expect(error == .noMessages)
        }
        #expect(analyser.receivedGroups.isEmpty)
    }

    @Test("Messages are grouped and passed to the analyser")
    func analysesGroupedMessages() async throws {
        let context = try makeContext()
        insertMessage("Paid KES 1,200.00 to Cafe", into: context)
        insertMessage("Paid KES 350.00 to Cafe", into: context)
        try context.save()

        let analyser = FakeMessageAnalyser()
        analyser.result = [sampleTemplate(id: "result")]
        let service = MessageAnalysisService(
            inboxService: InboxService(context: context),
            analyser: analyser
        )

        let result = try await service.analyse()

        #expect(analyser.receivedGroups.count == 1)
        #expect(analyser.receivedGroups.first?.messages.count == 2)
        #expect(result == analyser.result)
    }

    @Test("Availability is read from the analyser")
    func availability() throws {
        let context = try makeContext()
        let analyser = FakeMessageAnalyser()
        analyser.availability = .deviceNotEligible
        let service = MessageAnalysisService(
            inboxService: InboxService(context: context),
            analyser: analyser
        )

        #expect(service.availability == .deviceNotEligible)
    }

    @Test("A model failure is surfaced")
    func modelFailure() async throws {
        let context = try makeContext()
        insertMessage("Paid KES 1,200.00 to Cafe", into: context)
        try context.save()

        let analyser = FakeMessageAnalyser()
        analyser.error = MessageAnalysisError.modelFailure("boom")
        let service = MessageAnalysisService(
            inboxService: InboxService(context: context),
            analyser: analyser
        )

        do {
            _ = try await service.analyse()
            Issue.record("Expected modelFailure")
        } catch let error as MessageAnalysisError {
            #expect(error == .modelFailure("boom"))
        }
    }

    @Test("Cancellation is surfaced without side effects")
    func cancellation() async throws {
        let context = try makeContext()
        insertMessage("Paid KES 1,200.00 to Cafe", into: context)
        try context.save()

        let analyser = FakeMessageAnalyser()
        analyser.error = CancellationError()
        let service = MessageAnalysisService(
            inboxService: InboxService(context: context),
            analyser: analyser
        )

        do {
            _ = try await service.analyse()
            Issue.record("Expected cancellation")
        } catch let error as MessageAnalysisError {
            #expect(error == .cancelled)
        }
        #expect(try context.fetchCount(FetchDescriptor<UnparsedMessage>()) == 1)
    }
}

@MainActor
private final class FakeMessageAnalyser: MessageAnalysing {
    var availability: MessageAnalysisAvailability = .available
    var result: [MessageAnalysisTemplate] = []
    var error: Error?
    private(set) var receivedGroups: [MessageAnalysisGroup] = []

    func analyse(_ groups: [MessageAnalysisGroup]) async throws -> [MessageAnalysisTemplate] {
        receivedGroups = groups
        if let error {
            throw error
        }
        return result
    }
}
