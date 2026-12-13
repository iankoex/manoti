//
//  FoundationModelMessageAnalyser.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import FoundationModels

/// The on-device analyser. It never sends message text to a server.
@MainActor
public final class FoundationModelMessageAnalyser: MessageAnalysing, Loggable {
    private let model: SystemLanguageModel

    public init(model: SystemLanguageModel = .default) {
        self.model = model
    }

    public var availability: MessageAnalysisAvailability {
        switch model.availability {
            case .available:
                return .available
            case .unavailable(.deviceNotEligible):
                return .deviceNotEligible
            case .unavailable(.appleIntelligenceNotEnabled):
                return .appleIntelligenceNotEnabled
            case .unavailable(.modelNotReady):
                return .modelNotReady
            @unknown default:
                return .unknown
        }
    }

    public func analyse(_ groups: [MessageAnalysisGroup]) async throws -> [MessageAnalysisTemplate] {
        guard availability.canAnalyze else {
            throw MessageAnalysisError.unavailable(availability)
        }

        guard !groups.isEmpty else {
            throw MessageAnalysisError.noMessages
        }

        var remaining = groups
        var templates: [MessageAnalysisTemplate] = []

        while !remaining.isEmpty {
            let batch: [MessageAnalysisGroup]
            do {
                batch = try await fittingPrefix(remaining)
            } catch {
                if Task.isCancelled {
                    throw MessageAnalysisError.cancelled
                }
                log("Message analysis failed: \(error.localizedDescription)", level: .error)
                throw MessageAnalysisError.modelFailure(Self.failureMessage)
            }

            let prompt = Self.prompt(for: batch)
            let session = LanguageModelSession(model: model, instructions: Self.instructions)

            do {
                let response = try await session.respond(
                    to: prompt,
                    generating: GeneratedMessageAnalysis.self,
                    options: GenerationOptions(temperature: 0.2, maximumResponseTokens: 1_200)
                )

                templates.append(
                    contentsOf: batch.enumerated().map { index, group in
                        guard let generated = response.content.templates.first(where: { $0.templateIndex == index }) else {
                            return Self.fallbackTemplate(for: group)
                        }

                        return MessageAnalysisValidation.template(from: generated, group: group)
                    }
                )
            } catch {
                if Task.isCancelled {
                    throw MessageAnalysisError.cancelled
                }
                log("Message analysis failed: \(error.localizedDescription)", level: .error)
                throw MessageAnalysisError.modelFailure(Self.failureMessage)
            }

            remaining.removeFirst(batch.count)
        }

        return templates
    }

    private func fittingPrefix(_ groups: [MessageAnalysisGroup]) async throws -> [MessageAnalysisGroup] {
        let budget = max(1_200, model.contextSize - 1_200)
        var selected: [MessageAnalysisGroup] = []

        for group in groups {
            let candidate = selected + [group]
            let prompt = Self.prompt(for: candidate)
            let count = try await model.tokenCount(for: prompt)

            if count <= budget {
                selected = candidate
            } else {
                break
            }
        }

        return selected.isEmpty ? [groups[0]] : selected
    }

    private static func fallbackTemplate(for group: MessageAnalysisGroup) -> MessageAnalysisTemplate {
        MessageAnalysisTemplate(
            id: group.id,
            name: "Unreadable message",
            sender: group.sender,
            examples: group.examples.map { MessageAnalysisValidation.maskedExample($0.rawText) },
            fields: [],
            issues: ["The on-device model did not return a result for this pattern."],
            expectedResult: nil,
            rawExamples: group.messages.map(\.rawText),
            messageIDs: group.messages.map(\.id),
            messageType: nil,
            messageRole: nil,
            messagePurpose: .unknown
        )
    }

    private static func prompt(for groups: [MessageAnalysisGroup]) -> String {
        let templates = groups.enumerated().map { index, group in
            var lines = [
                "TEMPLATE \(index)",
                "sender: \(group.sender)",
            ]

            for (exampleIndex, message) in group.examples.enumerated() {
                let text =
                    message.rawText
                    .replacingOccurrences(of: "\n", with: " ")
                    .prefix(500)
                lines.append("example \(exampleIndex + 1): \(text)")
            }

            return lines.joined(separator: "\n")
        }

        return """
            Interpret the bank or mobile-money messages below. Return one template result for every TEMPLATE, using its zero-based templateIndex.
            Do not invent values. If a field is missing or unclear, leave it empty and list its name in uncertainFields.
            Use the exact amount, date, transaction reference, counterpart reference, fee and balance text when it appears in the message.
            Keep the merchant or payee as written.
            messagePurpose must be one of: transaction, confirmation, transferLeg, nonTransaction, unknown.
            transactionKind must be one of: expense, income, transfer, cashWithdrawal, unknown.
            Use expense for a payment to a merchant, biller, person or business.
            Use transfer only when money moves between the user's own accounts, or between their own bank account and mobile wallet.
            Use cashWithdrawal only for an ATM or agent cash withdrawal.
            messageRole must be one of: recordsMovement, confirmsOther, unknown.
            Keep the reason short and only use it when something is unclear.

            \(templates.joined(separator: "\n\n"))
            """
    }

    private static let failureMessage =
        "The on-device model could not complete the analysis. Check that Apple Intelligence is on and the model is ready, then try again."

    private static let instructions = """
        You are a careful message interpreter for a personal finance app. You analyze bank and mobile-money alerts. You do not take actions and you do not invent fields. The app validates every value against the source text.
        """
}

/// Guided output. Strings keep the generated schema simple and let the app validate each
/// value against the source message before showing it.
@Generable
struct GeneratedMessageAnalysis {
    @Guide(description: "One result for every input template, in the same order.")
    var templates: [GeneratedMessageTemplate]
}

@Generable
struct GeneratedMessageTemplate {
    @Guide(description: "The zero-based TEMPLATE index this result belongs to.")
    var templateIndex: Int
    @Guide(description: "A short plain-language name such as Merchant payment receipt.")
    var templateName: String
    @Guide(description: "transaction, confirmation, transferLeg, nonTransaction or unknown.")
    var messagePurpose: String
    @Guide(description: "expense, income, transfer, cashWithdrawal or unknown.")
    var transactionKind: String
    @Guide(description: "recordsMovement, confirmsOther or unknown.")
    var messageRole: String
    @Guide(description: "The exact amount text from the message, or an empty string.")
    var amount: String
    @Guide(description: "The currency token from the message, or an empty string.")
    var currency: String
    @Guide(description: "The exact date and time text from the message, or an empty string.")
    var dateTime: String
    @Guide(description: "The merchant or payee text from the message, or an empty string.")
    var merchant: String
    @Guide(description: "The sender, provider or channel text, or an empty string.")
    var provider: String
    @Guide(description: "The transaction reference text, or an empty string.")
    var reference: String
    @Guide(description: "A second or counterpart reference text, or an empty string.")
    var counterpartReference: String
    @Guide(description: "The fee text, or an empty string.")
    var fee: String
    @Guide(description: "The running balance text, or an empty string.")
    var balance: String
    @Guide(description: "Names of fields that are unclear or missing, for example amount or dateTime.")
    var uncertainFields: [String]
    @Guide(description: "A short explanation when something is unclear, or an empty string.")
    var reason: String
}

/// Converts generated strings into review cards and marks anything the source cannot support.
@MainActor
enum MessageAnalysisValidation {
    static func template(from generated: GeneratedMessageTemplate, group: MessageAnalysisGroup) -> MessageAnalysisTemplate {
        let sources = group.messages.map { normalise($0.rawText) }
        let uncertain = Set(generated.uncertainFields.map(normalise))
        var issues: [String] = []

        func supported(_ value: String) -> Bool {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let needle = normalise(trimmed)
            guard !needle.isEmpty else {
                return false
            }

            return sources.contains { $0.contains(needle) }
        }

        func makeField(
            _ id: String,
            _ label: String,
            _ value: String,
            isStructurallyValid: Bool = true,
            checkSource: Bool = true
        ) -> MessageAnalysisField? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return nil
            }

            let modelMarked = uncertain.contains(normalise(id)) || uncertain.contains(normalise(label))
            let sourceSupported = checkSource ? supported(trimmed) : true
            let valid = isStructurallyValid && sourceSupported && !modelMarked

            if !valid {
                issues.append("\(label) is unclear")
            }

            return MessageAnalysisField(
                id: id,
                label: label,
                value: trimmed,
                isUncertain: !valid
            )
        }

        var fields: [MessageAnalysisField] = []

        if let field = makeField(
            "amount",
            "Amount",
            generated.amount,
            isStructurallyValid: MoneyParser.parse(generated.amount) != nil
        ) {
            fields.append(field)
        }

        if let field = makeField("currency", "Currency", generated.currency) {
            fields.append(field)
        }

        if let field = makeField(
            "dateTime",
            "Date",
            generated.dateTime,
            isStructurallyValid: dateIsValid(generated.dateTime)
        ) {
            fields.append(field)
        }

        if let field = makeField("merchant", "Merchant", generated.merchant) {
            fields.append(field)
        }

        if let field = makeField(
            "provider",
            "Provider",
            generated.provider,
            isStructurallyValid: providerIsSupported(generated.provider, sender: group.sender),
            checkSource: group.sender.isEmpty
        ) {
            fields.append(field)
        }

        if let field = makeField("reference", "Reference", generated.reference) {
            fields.append(field)
        }

        if let field = makeField("counterpart", "Counterpart", generated.counterpartReference) {
            fields.append(field)
        }

        if let field = makeField(
            "fee",
            "Fee",
            generated.fee,
            isStructurallyValid: MoneyParser.parse(generated.fee) != nil
        ) {
            fields.append(field)
        }

        if let field = makeField(
            "balance",
            "Balance",
            generated.balance,
            isStructurallyValid: MoneyParser.parse(generated.balance) != nil
        ) {
            fields.append(field)
        }

        var seenIssues = Set<String>()
        let uniqueIssues = issues.filter { seenIssues.insert($0).inserted }
        let sourceText = group.messages.map(\.rawText).joined(separator: " ")
        let purpose = effectivePurpose(
            modelValue: generated.messagePurpose,
            sourceText: sourceText,
            hasAmount: fields.contains { $0.id == "amount" }
        )
        let effectiveKind =
            ledgerKind(generated.transactionKind)
            ?? inferredLedgerKind(sourceText: sourceText, purpose: purpose)
        let kind = displayKind(generated.transactionKind) ?? effectiveKind?.displayName
        let name = generated.templateName.trimmingCharacters(in: .whitespacesAndNewlines)

        return MessageAnalysisTemplate(
            id: group.id,
            name: name.isEmpty ? "\((kind ?? "Unreadable").capitalized) message" : name,
            sender: group.sender,
            examples: group.examples.map { maskForDisplay($0.rawText) },
            fields: fields,
            issues: uniqueIssues,
            expectedResult: expectedResult(kind: kind, fields: fields),
            rawExamples: group.messages.map(\.rawText),
            messageIDs: group.messages.map(\.id),
            messageType: effectiveKind,
            messageRole: messageRole(generated.messageRole),
            messagePurpose: purpose,
            counterpartReference: generated.counterpartReference.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? nil
                : generated.counterpartReference.trimmingCharacters(in: .whitespacesAndNewlines),
            isCashWithdrawal: normalise(generated.transactionKind) == "cashwithdrawal"
        )
    }

    private static func expectedResult(kind: String?, fields: [MessageAnalysisField]) -> String? {
        guard
            let kind,
            let amount = fields.first(where: { $0.id == "amount" && !$0.isUncertain })?.value
        else {
            return nil
        }

        var parts = [kind, amount]
        if let merchant = fields.first(where: { $0.id == "merchant" && !$0.isUncertain })?.value {
            parts.append(merchant)
        }

        return parts.joined(separator: " · ")
    }

    private static func ledgerKind(_ value: String) -> LedgerEntryKind? {
        switch normalise(value) {
            case "expense":
                return .expense
            case "income":
                return .income
            default:
                return nil
        }
    }

    private static func messageRole(_ value: String) -> MessageRole? {
        switch normalise(value) {
            case "confirmation", "confirmsother":
                return .confirmation
            case "recordsmovement", "transaction":
                return .transaction
            default:
                return nil
        }
    }

    private static func inferredLedgerKind(
        sourceText: String,
        purpose: MessageAnalysisPurpose
    ) -> LedgerEntryKind? {
        guard purpose == .transaction || purpose == .confirmation else {
            return nil
        }

        let lower = sourceText.lowercased()
        if ["received", "credited", "credit", "deposit", "refund"].contains(where: { lower.contains($0) }) {
            return .income
        }

        if ["debited", "debit", "paid", "payment", "purchase", "sent to"].contains(where: { lower.contains($0) }) {
            return .expense
        }

        return nil
    }

    private static func effectivePurpose(
        modelValue: String,
        sourceText: String,
        hasAmount: Bool
    ) -> MessageAnalysisPurpose {
        let lower = sourceText.lowercased()

        if lower.contains("otp")
            || lower.contains("one-time password")
            || lower.contains("one time password")
            || lower.contains("verification code")
        {
            return .nonTransaction
        }

        let modelPurpose = purpose(modelValue)
        let hasTransactionCue =
            [
                "debited", "debit", "credited", "credit", "paid", "payment",
                "purchase", "sent to", "received", "withdrawn", "transaction",
                "fee", "fees",
            ].contains { lower.contains($0) }

        if hasAmount, hasTransactionCue,
            modelPurpose == .nonTransaction || modelPurpose == .unknown
        {
            return .transaction
        }

        return modelPurpose
    }

    private static func purpose(_ value: String) -> MessageAnalysisPurpose {
        switch normalise(value) {
            case "transaction":
                return .transaction
            case "confirmation":
                return .confirmation
            case "transferleg":
                return .transferLeg
            case "nontransaction":
                return .nonTransaction
            default:
                return .unknown
        }
    }

    private static func displayKind(_ value: String) -> String? {
        switch normalise(value) {
            case "expense":
                return "Expense"
            case "income":
                return "Income"
            case "transfer":
                return "Transfer"
            case "cashwithdrawal":
                return "Cash withdrawal"
            default:
                return nil
        }
    }

    private static func dateIsValid(_ value: String) -> Bool {
        let cleaned =
            value
            .replacingOccurrences(of: " at ", with: " ", options: .caseInsensitive)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if DateExtractor.extract(date: cleaned, time: nil, ampm: nil, fallback: Date()).fromMessage {
            return true
        }

        let date = firstMatch(#"\d{1,2}[-/.]\d{1,2}[-/.]\d{2,4}"#, in: value)
        let time = firstMatch(#"\d{1,2}:\d{2}"#, in: value)
        let ampm = firstMatch(#"(?i)\b[AP]M\b"#, in: value)
        return DateExtractor.extract(date: date, time: time, ampm: ampm, fallback: Date()).fromMessage
    }

    private static func providerIsSupported(_ provider: String, sender: String) -> Bool {
        let providerKey = normalise(provider)
        let senderKey = normalise(sender)
        guard !providerKey.isEmpty else {
            return false
        }

        if senderKey.isEmpty {
            return true
        }

        return senderKey.contains(providerKey) || providerKey.contains(senderKey)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
            let swiftRange = Range(match.range, in: text)
        else {
            return nil
        }

        return String(text[swiftRange])
    }

    private static func normalise(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func maskedExample(_ text: String) -> String {
        maskForDisplay(text)
    }

    /// Masks long references and account numbers, while leaving amounts and dates readable.
    private static func maskForDisplay(_ text: String) -> String {
        var result = text

        for pattern in [
            "\\b(?=[A-Za-z0-9]{6,}\\b)(?=[A-Za-z0-9]*[0-9])(?=[A-Za-z0-9]*[A-Za-z])[A-Za-z0-9]{6,}\\b",
            "\\b\\d{7,}\\b",
        ] {
            guard let regex = try? NSRegularExpression(pattern: pattern) else {
                continue
            }

            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "•••")
        }

        return result
    }
}
