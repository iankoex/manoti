//
//  ParseTemplateCompiler.swift
//  AppServices
//

import AppModels
import Foundation

nonisolated public enum ParseRuleBuildError: Error, Equatable, LocalizedError {
    case noExample
    case unsupportedKind
    case notATransaction
    case unknownPurpose
    case missingAmount
    case patternDoesNotMatch
    case invalidRule(String)

    public var errorDescription: String? {
        switch self {
            case .noExample:
                return "There is no source message to build a rule from."
            case .unsupportedKind:
                return "Only confirmed expense and income messages can become a rule."
            case .notATransaction:
                return "This message does not describe a money movement, so it cannot become a parser rule."
            case .unknownPurpose:
                return "The message purpose is unclear, so Manoti will not create a rule from it."
            case .missingAmount:
                return "The amount must be confirmed before a rule can be saved."
            case .patternDoesNotMatch:
                return "The proposed rule does not read every selected example."
            case .invalidRule(let message):
                return message
        }
    }
}

nonisolated public struct ParseRuleCandidate: Equatable, Sendable {
    public let name: String
    public let ruleSetName: String
    public let senderMatcher: String
    public let pattern: String
    public let fieldPatterns: [String: String]
    public let messageType: LedgerEntryKind
    public let role: MessageRole
    public let sampleText: String

    public init(
        name: String,
        ruleSetName: String,
        senderMatcher: String,
        pattern: String,
        fieldPatterns: [String: String],
        messageType: LedgerEntryKind,
        role: MessageRole,
        sampleText: String
    ) {
        self.name = name
        self.ruleSetName = ruleSetName
        self.senderMatcher = senderMatcher
        self.pattern = pattern
        self.fieldPatterns = fieldPatterns
        self.messageType = messageType
        self.role = role
        self.sampleText = sampleText
    }
}

/// Turns a reviewed analysis card into a deterministic parser rule.
///
/// The model never writes the regex. It identifies fields; this compiler escapes the stable
/// text and inserts Manoti's own named-group patterns, then replays every selected example.
nonisolated public enum ParseTemplateCompiler {
    public static func compile(
        _ template: MessageAnalysisTemplate,
        overrideMessageType: LedgerEntryKind? = nil
    ) throws -> ParseRuleCandidate {
        guard let raw = template.rawExamples.first, !raw.isEmpty else {
            throw ParseRuleBuildError.noExample
        }

        guard let amount = template.fields.first(where: { $0.id == "amount" }), !amount.isUncertain else {
            throw ParseRuleBuildError.missingAmount
        }

        let messageType = overrideMessageType ?? template.messageType
        guard let messageType else {
            throw ParseRuleBuildError.unsupportedKind
        }

        let role: MessageRole

        if overrideMessageType != nil {
            guard template.messagePurpose != .nonTransaction else {
                throw ParseRuleBuildError.notATransaction
            }

            role = template.messageRole == .confirmation ? .confirmation : .transaction
        } else {
            guard template.messagePurpose == .transaction || template.messagePurpose == .confirmation else {
                throw template.messagePurpose == .nonTransaction
                    ? ParseRuleBuildError.notATransaction
                    : ParseRuleBuildError.unknownPurpose
            }

            guard let templateRole = template.messageRole else {
                throw ParseRuleBuildError.unknownPurpose
            }
            role = templateRole
        }

        let spans = spans(for: template, in: raw)
        guard spans.contains(where: { $0.fieldID == "amount" }) else {
            throw ParseRuleBuildError.missingAmount
        }

        let pattern = buildPattern(raw: raw, spans: spans)
        let sender = template.sender.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = ParseRuleCandidate(
            name: template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "\(messageType.displayName) message"
                : template.name.trimmingCharacters(in: .whitespacesAndNewlines),
            ruleSetName: sender.isEmpty ? "Analyzed messages" : "Analyzed · \(sender)",
            senderMatcher: sender.isEmpty ? "*" : sender,
            pattern: pattern,
            fieldPatterns: [:],
            messageType: messageType,
            role: role,
            sampleText: redactedSample(raw, template: template)
        )

        try validate(candidate, template: template)
        return candidate
    }

    // MARK: - Spans

    private struct Span {
        let range: Range<String.Index>
        let pattern: String
        let fieldID: String
    }

    private static func spans(for template: MessageAnalysisTemplate, in raw: String) -> [Span] {
        var spans: [Span] = []

        func field(_ id: String) -> MessageAnalysisField? {
            template.fields.first { $0.id == id && !$0.isUncertain && !$0.value.isEmpty }
        }

        func add(_ range: Range<String.Index>?, pattern: String, id: String) {
            guard let range else {
                return
            }
            spans.append(Span(range: range, pattern: pattern, fieldID: id))
        }

        if let amount = field("amount") {
            let body = amountBody(for: amount.value)
            add(range(of: amount.value, in: raw), pattern: "(?<amount>\(body))", id: "amount")
        }

        if let dateTime = field("dateTime") {
            if let range = range(of: dateTime.value, in: raw) {
                add(range, pattern: dateTimePattern, id: "dateTime")
            } else {
                add(
                    firstRange(of: #"[0-9]{1,2}[-/.][0-9]{1,2}[-/.][0-9]{2,4}"#, in: raw),
                    pattern: #"(?<date>[0-9]{1,2}[-/.][0-9]{1,2}[-/.][0-9]{2,4})"#,
                    id: "dateTime"
                )
                add(
                    firstRange(of: #"[0-9]{1,2}:[0-9]{2}"#, in: raw),
                    pattern: #"(?<time>[0-9]{1,2}:[0-9]{2})"#,
                    id: "dateTime"
                )
                add(
                    firstRange(of: #"(?i)\b([AP]M)\b"#, in: raw),
                    pattern: #"(?<ampm>[AP]M)"#,
                    id: "dateTime"
                )
            }
        }

        if let reference = field("reference") {
            let value = referenceToken(reference.value) ?? reference.value
            add(
                range(of: value, in: raw),
                pattern: #"(?<ref>[A-Za-z0-9]+)"#,
                id: "reference"
            )
        }

        if let counterpart = field("counterpart") {
            let value = referenceToken(counterpart.value) ?? counterpart.value
            add(
                range(of: value, in: raw),
                pattern: #"(?<counterpart>[A-Za-z0-9]+)"#,
                id: "counterpart"
            )
        }

        if let fee = field("fee") {
            add(
                range(of: fee.value, in: raw),
                pattern: "(?<fee>\(amountBody(for: fee.value)))",
                id: "fee"
            )
        }

        if let balance = field("balance") {
            add(
                range(of: balance.value, in: raw),
                pattern: "(?<balance>\(amountBody(for: balance.value)))",
                id: "balance"
            )
        }

        if let merchant = field("merchant"), merchant.value.count >= 2 {
            add(
                range(of: merchant.value, in: raw),
                pattern: #"(?<payee>.+?)"#,
                id: "merchant"
            )
        }

        spans.sort { lhs, rhs in
            if lhs.range.lowerBound != rhs.range.lowerBound {
                return lhs.range.lowerBound < rhs.range.lowerBound
            }
            return lhs.range.upperBound > rhs.range.upperBound
        }

        var accepted: [Span] = []
        for span in spans {
            if let last = accepted.last, span.range.lowerBound < last.range.upperBound {
                continue
            }
            accepted.append(span)
        }

        return accepted
    }

    private static func buildPattern(raw: String, spans: [Span]) -> String {
        var result = "^"
        var cursor = raw.startIndex

        for span in spans {
            guard span.range.lowerBound >= cursor else {
                continue
            }

            result += escapedStable(String(raw[cursor..<span.range.lowerBound]))
            result += span.pattern
            cursor = span.range.upperBound
        }

        result += escapedStable(String(raw[cursor...]))
        return result + "$"
    }

    private static func escapedStable(_ text: String) -> String {
        NSRegularExpression.escapedPattern(for: text)
            .replacingOccurrences(of: " ", with: "\\s+")
    }

    // MARK: - Validation

    private static func validate(_ candidate: ParseRuleCandidate, template: MessageAnalysisTemplate) throws {
        let ruleSet = ParseRuleSet(
            name: candidate.ruleSetName,
            senderMatchers: candidate.senderMatcher,
            priority: 0
        )
        let rule = ParseRule(
            name: candidate.name,
            messageType: candidate.messageType,
            role: candidate.role,
            pattern: candidate.pattern,
            fieldPatterns: candidate.fieldPatterns,
            sampleText: candidate.sampleText
        )

        for (index, raw) in template.rawExamples.enumerated() {
            let normalised = Normaliser.normalise(raw)
            guard
                let parsed = ParserService.makeMessage(
                    rule: rule,
                    ruleSet: ruleSet,
                    normalised: normalised,
                    rawText: raw,
                    sender: template.sender,
                    receivedAt: Date()
                )
            else {
                throw ParseRuleBuildError.patternDoesNotMatch
            }

            guard parsed.amountMinor > 0 else {
                throw ParseRuleBuildError.patternDoesNotMatch
            }

            if index == 0,
                let amount = template.fields.first(where: { $0.id == "amount" && !$0.isUncertain }),
                let reviewed = MoneyParser.parse(amount.value)?.money.minorUnits,
                reviewed != parsed.amountMinor
            {
                throw ParseRuleBuildError.patternDoesNotMatch
            }
        }
    }

    // MARK: - Patterns

    private static let amountCurrencyBody =
        #"(?:KSH|KES|KSHS|USD|EUR|GBP|UGX|TZS|RWF|ZAR|AED|INR|JPY|CNY|CAD|AUD|CHF|KWD|BHD|OMR|TND|JOD|LYD|IQD|[$£€])\.?\s?[0-9][0-9,]*(?:\.[0-9]{1,2})?"#
    private static let amountBareBody = #"[0-9][0-9,]*(?:\.[0-9]{1,2})?"#

    private static func amountBody(for value: String) -> String {
        let hasCurrency = value.range(of: #"[A-Za-z$£€]"#, options: .regularExpression) != nil
        return hasCurrency ? amountCurrencyBody : amountBareBody
    }

    private static let dateTimePattern =
        #"(?<date>[0-9]{1,2}[-/.][0-9]{1,2}[-/.][0-9]{2,4})(?:\s+(?:at\s+)?(?<time>[0-9]{1,2}:[0-9]{2}))?(?:\s*(?<ampm>[AP]M))?"#

    /// Strips labels such as "Ref:" or "Transaction ID:" and returns the reference token.
    private static func referenceToken(_ value: String) -> String? {
        let tokens = value.split { !$0.isLetter && !$0.isNumber }
        let candidates = tokens.filter { $0.count >= 4 }
        guard let token = candidates.last else {
            return nil
        }

        return String(token)
    }

    private static func range(of value: String, in text: String) -> Range<String.Index>? {
        text.range(of: value, options: [.caseInsensitive, .diacriticInsensitive])
    }

    private static func firstRange(of pattern: String, in text: String) -> Range<String.Index>? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
            let result = Range(match.range, in: text)
        else {
            return nil
        }

        return result
    }

    /// A synthetic sample that still matches the rule, so collision checks remain useful
    /// without storing the real reference or account number.
    private static func redactedSample(_ raw: String, template: MessageAnalysisTemplate) -> String {
        var sample = raw

        if let reference = template.fields.first(where: { $0.id == "reference" && !$0.isUncertain })?.value,
            let range = range(of: reference, in: sample)
        {
            sample.replaceSubrange(range, with: "ABC123456")
        }

        if let regex = try? NSRegularExpression(pattern: #"\b\d{7,}\b"#) {
            let range = NSRange(sample.startIndex..<sample.endIndex, in: sample)
            sample = regex.stringByReplacingMatches(in: sample, range: range, withTemplate: "123456789")
        }

        return sample
    }
}
