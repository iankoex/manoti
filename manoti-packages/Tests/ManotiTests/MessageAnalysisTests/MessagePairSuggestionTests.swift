//
//  MessagePairSuggestionTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Message pair suggestions")
struct MessagePairSuggestionTests {
    private func template(
        id: String,
        role: MessageRole,
        amount: String = "KES 1,200.00",
        dateTime: String = "01/12/26 10:00 AM",
        reference: String = "",
        counterpart: String = ""
    ) -> MessageAnalysisTemplate {
        var fields = [
            MessageAnalysisField(id: "amount", label: "Amount", value: amount, isUncertain: false),
            MessageAnalysisField(id: "dateTime", label: "Date", value: dateTime, isUncertain: false),
        ]

        if !reference.isEmpty {
            fields.append(
                MessageAnalysisField(id: "reference", label: "Reference", value: reference, isUncertain: false)
            )
        }

        if !counterpart.isEmpty {
            fields.append(
                MessageAnalysisField(id: "counterpart", label: "Counterpart", value: counterpart, isUncertain: false)
            )
        }

        return MessageAnalysisTemplate(
            id: id,
            name: id,
            sender: "BANK",
            examples: [],
            fields: fields,
            issues: [],
            expectedResult: nil,
            rawExamples: [],
            messageIDs: [UUID()],
            messageType: .expense,
            messageRole: role
        )
    }

    @Test("A shared reference is the strongest pair")
    func sharedReferencePair() {
        let pair = template(id: "transaction", role: .transaction, reference: "ABC123")
        let confirmation = template(id: "confirmation", role: .confirmation, reference: "abc 123")

        let suggestions = MessagePairSuggestionService.suggestions(for: [pair, confirmation])

        #expect(suggestions.count == 1)
        #expect(suggestions.first?.reason == .sharedReference("ABC123"))
    }

    @Test("Amount and time can surface a pair that needs confirmation")
    func amountAndTimePair() {
        let pair = template(id: "transaction", role: .transaction)
        let confirmation = template(id: "confirmation", role: .confirmation)

        let suggestions = MessagePairSuggestionService.suggestions(for: [pair, confirmation])

        #expect(suggestions.count == 1)
        #expect(suggestions.first?.reason == .amountAndTime)
    }

    @Test("Different amounts do not pair")
    func differentAmountsDoNotPair() {
        let pair = template(id: "transaction", role: .transaction)
        let confirmation = template(id: "confirmation", role: .confirmation, amount: "KES 900.00")

        let suggestions = MessagePairSuggestionService.suggestions(for: [pair, confirmation])

        #expect(suggestions.isEmpty)
    }

    @Test("A counterpart reference can pair the messages")
    func counterpartReferencePair() {
        let transaction = template(id: "transaction", role: .transaction, reference: "ABC123")
        let confirmation = template(id: "confirmation", role: .confirmation, counterpart: "ABC123")

        let suggestions = MessagePairSuggestionService.suggestions(for: [transaction, confirmation])

        #expect(suggestions.count == 1)
        #expect(suggestions.first?.reason == .sharedReference("ABC123"))
    }

    @Test("Several amount/time matches are surfaced as ambiguous choices")
    func ambiguousAmountAndTime() {
        let transaction = template(id: "transaction", role: .transaction)
        let first = template(id: "first confirmation", role: .confirmation)
        let second = template(id: "second confirmation", role: .confirmation)

        let suggestions = MessagePairSuggestionService.suggestions(for: [transaction, first, second])

        #expect(suggestions.count == 2)
        #expect(suggestions.allSatisfy { $0.reason == .amountAndTimeAmbiguous })
    }

    @Test("A reference pair is preferred over an amount/time pair")
    func referenceBeatsAmountAndTime() {
        let transaction = template(id: "transaction", role: .transaction, reference: "ABC123")
        let referenceConfirmation = template(id: "confirmation", role: .confirmation, reference: "ABC123")
        let amountConfirmation = template(id: "other confirmation", role: .confirmation)

        let suggestions = MessagePairSuggestionService.suggestions(
            for: [transaction, referenceConfirmation, amountConfirmation]
        )

        #expect(suggestions.count == 1)
        #expect(suggestions.first?.confirmation.id == "confirmation")
        #expect(suggestions.first?.reason == .sharedReference("ABC123"))
    }
}
