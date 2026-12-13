//
//  ParseTemplateCompilerTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Parse template compiler")
struct ParseTemplateCompilerTests {
    private func template(
        raw: String,
        amount: String = "KES 1,200.00",
        dateTime: String = "01/12/26 10:00 AM",
        merchant: String = "Cafe",
        reference: String = "REF123456",
        messageType: LedgerEntryKind? = .expense,
        messagePurpose: MessageAnalysisPurpose = .transaction,
        amountUncertain: Bool = false
    ) -> MessageAnalysisTemplate {
        var fields = [
            MessageAnalysisField(id: "amount", label: "Amount", value: amount, isUncertain: amountUncertain),
            MessageAnalysisField(id: "dateTime", label: "Date", value: dateTime, isUncertain: false),
            MessageAnalysisField(id: "merchant", label: "Merchant", value: merchant, isUncertain: false),
            MessageAnalysisField(id: "reference", label: "Reference", value: reference, isUncertain: false),
        ]
        fields.removeAll { $0.value.isEmpty }

        return MessageAnalysisTemplate(
            id: "template",
            name: "Merchant payment",
            sender: "BANK",
            examples: [raw],
            fields: fields,
            issues: [],
            expectedResult: "Expense · \(amount) · \(merchant)",
            rawExamples: [raw],
            messageIDs: [UUID()],
            messageType: messageType,
            messageRole: .transaction,
            messagePurpose: messagePurpose
        )
    }

    @Test("A reviewed template becomes a rule that reads a different amount and date")
    func compilesAndGeneralises() throws {
        let candidate = try ParseTemplateCompiler.compile(
            template(raw: "Paid KES 1,200.00 to Cafe on 01/12/26 10:00 AM REF123456")
        )

        #expect(candidate.pattern.contains("(?<amount>"))
        #expect(candidate.pattern.contains("(?<payee>"))
        #expect(candidate.pattern.contains("(?<ref>"))
        #expect(candidate.senderMatcher == "BANK")

        let rule = ParseRule(
            name: candidate.name,
            messageType: candidate.messageType,
            role: candidate.role,
            pattern: candidate.pattern,
            fieldPatterns: candidate.fieldPatterns
        )
        let ruleSet = ParseRuleSet(name: candidate.ruleSetName, senderMatchers: candidate.senderMatcher)

        let parsed = ParserService.makeMessage(
            rule: rule,
            ruleSet: ruleSet,
            normalised: Normaliser.normalise("Paid KES 350.50 to Cafe on 02/12/26 11:15 AM REF987654"),
            rawText: "Paid KES 350.50 to Cafe on 02/12/26 11:15 AM REF987654",
            sender: "BANK",
            receivedAt: Date()
        )

        #expect(parsed?.amountMinor == 35_050)
        #expect(parsed?.payee == "Cafe")
        #expect(parsed?.reference == "REF987654")
    }

    @Test("An unconfirmed amount cannot become a rule")
    func missingAmount() {
        #expect(throws: ParseRuleBuildError.missingAmount) {
            try ParseTemplateCompiler.compile(
                template(
                    raw: "Paid KES 1,200.00 to Cafe",
                    amountUncertain: true
                )
            )
        }
    }

    @Test("A labelled reference is compiled from its token")
    func labelledReference() throws {
        let candidate = try ParseTemplateCompiler.compile(
            template(
                raw: "Dear JOHN, a debit of KES 2,450.50 at NAIVAS. Ref: TXN998877.",
                amount: "KES 2,450.50",
                merchant: "NAIVAS",
                reference: "Ref: TXN998877"
            )
        )

        #expect(candidate.pattern.contains("(?<ref>[A-Za-z0-9]+)"))
    }

    @Test("A reviewed kind can turn a transfer-like message into an expense rule")
    func kindOverride() throws {
        let candidate = try ParseTemplateCompiler.compile(
            template(
                raw: "Paid KES 1,200.00 to Cafe",
                messageType: nil,
                messagePurpose: .transaction
            ),
            overrideMessageType: .expense
        )

        #expect(candidate.messageType == .expense)
    }

    @Test("A reviewed kind can override a transfer-leg classification")
    func transferLegOverride() throws {
        let candidate = try ParseTemplateCompiler.compile(
            template(
                raw: "Paid KES 1,200.00 to Cafe",
                messageType: nil,
                messagePurpose: .transferLeg
            ),
            overrideMessageType: .expense
        )

        #expect(candidate.messageType == .expense)
    }

    @Test("A non-transaction template is not offered as a parser rule")
    func nonTransactionIsRejected() {
        #expect(throws: ParseRuleBuildError.notATransaction) {
            try ParseTemplateCompiler.compile(
                template(
                    raw: "Paid KES 1,200.00 to Cafe",
                    messagePurpose: .nonTransaction
                )
            )
        }
    }

    @Test("A transfer template is not offered as a parser rule")
    func unsupportedKind() {
        #expect(throws: ParseRuleBuildError.unsupportedKind) {
            try ParseTemplateCompiler.compile(
                template(
                    raw: "Paid KES 1,200.00 to Cafe",
                    messageType: nil
                )
            )
        }
    }

    @Test("The sample text does not keep the real reference")
    func sampleIsRedacted() throws {
        let candidate = try ParseTemplateCompiler.compile(
            template(raw: "Paid KES 1,200.00 to Cafe on 01/12/26 10:00 AM REF123456")
        )

        #expect(candidate.sampleText.contains("REF123456") == false)
        #expect(candidate.sampleText.contains("ABC123456"))
    }
}
