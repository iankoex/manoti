//
//  MessageAnalysisValidationTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Message analysis validation")
struct MessageAnalysisValidationTests {
    private func group(_ text: String) -> MessageAnalysisGroup {
        MessageAnalysisGroup(
            id: "group",
            sender: "BANK",
            messages: [
                MessageAnalysisInput(
                    id: UUID(),
                    sender: "BANK",
                    rawText: text,
                    receivedAt: Date()
                )
            ]
        )
    }

    private func generated(
        amount: String = "KES 1,200.00",
        dateTime: String = "01/12/26 10:00 AM",
        merchant: String = "Cafe",
        provider: String = "",
        reference: String = "REF123456",
        messagePurpose: String = "transaction",
        transactionKind: String = "expense",
        uncertainFields: [String] = []
    ) -> GeneratedMessageTemplate {
        GeneratedMessageTemplate(
            templateIndex: 0,
            templateName: "Merchant payment",
            messagePurpose: messagePurpose,
            transactionKind: transactionKind,
            messageRole: "recordsMovement",
            amount: amount,
            currency: "KES",
            dateTime: dateTime,
            merchant: merchant,
            provider: provider,
            reference: reference,
            counterpartReference: "",
            fee: "",
            balance: "",
            uncertainFields: uncertainFields,
            reason: ""
        )
    }

    @Test("Source-backed fields are accepted and produce an expected result")
    func validFields() {
        let template = MessageAnalysisValidation.template(
            from: generated(),
            group: group("Paid KES 1,200.00 to Cafe on 01/12/26 10:00 AM REF123456")
        )

        #expect(template.fields.first { $0.id == "amount" }?.isUncertain == false)
        #expect(template.fields.first { $0.id == "dateTime" }?.isUncertain == false)
        #expect(template.fields.first { $0.id == "merchant" }?.isUncertain == false)
        #expect(template.expectedResult == "Expense · KES 1,200.00 · Cafe")
    }

    @Test("A model date with 'at' and a single-digit day is accepted")
    func dateWithAtIsAccepted() {
        let template = MessageAnalysisValidation.template(
            from: generated(dateTime: "1/12/26 at 10:00 AM"),
            group: group("Paid KES 1,200.00 to Cafe on 1/12/26 at 10:00 AM")
        )

        #expect(template.fields.first { $0.id == "dateTime" }?.isUncertain == false)
    }

    @Test("A provider matching the sender is not marked uncertain")
    func providerMatchingSender() {
        let template = MessageAnalysisValidation.template(
            from: generated(provider: "BANK"),
            group: group("Paid KES 1,200.00 to Cafe")
        )

        #expect(template.fields.first { $0.id == "provider" }?.isUncertain == false)
    }

    @Test("An OTP stays non-transaction even if the model says transaction")
    func otpPurposeOverride() {
        let template = MessageAnalysisValidation.template(
            from: generated(
                amount: "",
                dateTime: "",
                merchant: "",
                reference: "",
                messagePurpose: "transaction"
            ),
            group: group("Your OTP is 482913. Do not share it with anyone.")
        )

        #expect(template.messagePurpose == .nonTransaction)
    }

    @Test("A debit alert is a transaction even if the model says non-transaction")
    func debitPurposeOverride() {
        let template = MessageAnalysisValidation.template(
            from: generated(
                amount: "KES 500.00",
                dateTime: "",
                merchant: "",
                reference: "",
                messagePurpose: "nonTransaction"
            ),
            group: group("Alert: KES 500.00 debited. Fee KES 25.00. Balance KES 9,500.00.")
        )

        #expect(template.messagePurpose == .transaction)
    }

    @Test("A “debit of” bank alert is a transaction even if the model says non-transaction")
    func debitOfPurposeOverride() {
        let template = MessageAnalysisValidation.template(
            from: generated(
                amount: "KES 2,450.50",
                dateTime: "05/12/2026 at 14:32",
                merchant: "NAIVAS SUPERMARKET",
                reference: "TXN998877",
                messagePurpose: "nonTransaction"
            ),
            group: group(
                "Dear JOHN, a debit of KES 2,450.50 was made on your account at NAIVAS SUPERMARKET on 05/12/2026 at 14:32. Ref: TXN998877."
            )
        )

        #expect(template.messagePurpose == .transaction)
    }

    @Test("An unknown kind on a debit message defaults to expense")
    func debitKindInference() {
        let template = MessageAnalysisValidation.template(
            from: generated(
                amount: "KES 2,450.50",
                dateTime: "05/12/2026 at 14:32",
                merchant: "NAIVAS SUPERMARKET",
                reference: "TXN998877",
                messagePurpose: "nonTransaction",
                transactionKind: "unknown"
            ),
            group: group("Dear JOHN, a debit of KES 2,450.50 was made at NAIVAS SUPERMARKET.")
        )

        #expect(template.messageType == .expense)
        #expect(template.messagePurpose == .transaction)
    }

    @Test("An amount that does not parse is marked uncertain")
    func invalidAmount() {
        let template = MessageAnalysisValidation.template(
            from: generated(amount: "not money"),
            group: group("Paid not money to Cafe")
        )

        #expect(template.fields.first { $0.id == "amount" }?.isUncertain == true)
        #expect(template.issues.contains { $0.contains("Amount") })
    }

    @Test("A date that does not parse is marked uncertain")
    func invalidDate() {
        let template = MessageAnalysisValidation.template(
            from: generated(dateTime: "99/99/99"),
            group: group("Paid KES 1,200.00 to Cafe on 99/99/99")
        )

        #expect(template.fields.first { $0.id == "dateTime" }?.isUncertain == true)
        #expect(template.issues.contains { $0.contains("Date") })
    }

    @Test("A value missing from the source is marked uncertain")
    func missingSourceValue() {
        let template = MessageAnalysisValidation.template(
            from: generated(merchant: "Somewhere Else"),
            group: group("Paid KES 1,200.00 to Cafe")
        )

        #expect(template.fields.first { $0.id == "merchant" }?.isUncertain == true)
    }

    @Test("The model can mark a field uncertain even when the text appears")
    func modelUncertaintyWins() {
        let template = MessageAnalysisValidation.template(
            from: generated(uncertainFields: ["merchant"]),
            group: group("Paid KES 1,200.00 to Cafe")
        )

        #expect(template.fields.first { $0.id == "merchant" }?.isUncertain == true)
    }

    @Test("Examples mask long references and account numbers but keep amounts")
    func examplesAreMasked() {
        let template = MessageAnalysisValidation.template(
            from: generated(reference: "REF123456"),
            group: group("Paid KES 1,200.00 to Cafe REF123456 account 0712345678")
        )

        #expect(template.examples.first?.contains("REF123456") == false)
        #expect(template.examples.first?.contains("0712345678") == false)
        #expect(template.examples.first?.contains("1,200.00") == true)
    }
}
