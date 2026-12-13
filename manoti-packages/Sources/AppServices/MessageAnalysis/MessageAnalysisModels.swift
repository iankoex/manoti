//
//  MessageAnalysisModels.swift
//  AppServices
//

import AppModels
import Foundation

/// Whether the on-device system model can be offered right now.
nonisolated public enum MessageAnalysisAvailability: Equatable, Sendable {
    case available
    case appleIntelligenceNotEnabled
    case deviceNotEligible
    case modelNotReady
    case unknown

    public var canAnalyze: Bool {
        self == .available
    }

    public var title: String {
        switch self {
            case .available:
                return "Analyze patterns"
            case .appleIntelligenceNotEnabled:
                return "Apple Intelligence is off"
            case .deviceNotEligible:
                return "Not available on this device"
            case .modelNotReady:
                return "The on-device model is getting ready"
            case .unknown:
                return "Analysis is unavailable"
        }
    }

    public var message: String {
        switch self {
            case .available:
                return "Messages are analyzed on this device and are never sent to Manoti or another service."
            case .appleIntelligenceNotEnabled:
                return "Turn on Apple Intelligence in Settings to analyze message patterns on this device."
            case .deviceNotEligible:
                return "This device does not support Apple Intelligence. You can still retry, edit or dismiss these messages manually."
            case .modelNotReady:
                return "The on-device model is still getting ready. Try again later; the manual Inbox actions keep working."
            case .unknown:
                return "Message analysis is temporarily unavailable. You can still retry, edit or dismiss these messages manually."
        }
    }
}

nonisolated public enum MessageAnalysisError: Error, Equatable, LocalizedError {
    case unavailable(MessageAnalysisAvailability)
    case noMessages
    case cancelled
    case modelFailure(String)

    public var errorDescription: String? {
        switch self {
            case .unavailable(let availability):
                return availability.message
            case .noMessages:
                return "There are no unreadable messages to analyze."
            case .cancelled:
                return "Analysis was cancelled."
            case .modelFailure(let message):
                return message.isEmpty ? "The on-device analysis could not be completed." : message
        }
    }
}

/// One unreadable message, reduced to the metadata the analysis needs.
nonisolated public enum MessageAnalysisPurpose: String, Sendable, Equatable {
    case transaction
    case confirmation
    case transferLeg
    case nonTransaction
    case unknown
}

nonisolated public struct MessageAnalysisInput: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let sender: String
    public let rawText: String
    public let receivedAt: Date

    public init(id: UUID, sender: String, rawText: String, receivedAt: Date) {
        self.id = id
        self.sender = sender
        self.rawText = rawText
        self.receivedAt = receivedAt
    }
}

/// Messages that share a sender and a masked shape.
nonisolated public struct MessageAnalysisGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let sender: String
    public let messages: [MessageAnalysisInput]

    public init(id: String, sender: String, messages: [MessageAnalysisInput]) {
        self.id = id
        self.sender = sender
        self.messages = messages
    }

    public var representative: MessageAnalysisInput? {
        messages.first
    }

    /// The examples shown to the model and the review screen. Every message is retained for
    /// retry; only the prompt and the card are capped.
    public var examples: [MessageAnalysisInput] {
        Array(messages.prefix(3))
    }
}

/// One candidate field, marked uncertain when the model could not support it.
nonisolated public struct MessageAnalysisField: Identifiable, Sendable, Equatable {
    public let id: String
    public let label: String
    public let value: String
    public let isUncertain: Bool

    public init(id: String, label: String, value: String, isUncertain: Bool) {
        self.id = id
        self.label = label
        self.value = value
        self.isUncertain = isUncertain
    }
}

/// A transient review card. Nothing here is persisted.
nonisolated public struct MessageAnalysisTemplate: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let sender: String
    public let examples: [String]
    public let fields: [MessageAnalysisField]
    public let issues: [String]
    public let expectedResult: String?
    /// Original source texts for the rule compiler. Never displayed and never persisted.
    public let rawExamples: [String]
    /// Unreadable messages represented by this template, used by save-and-retry.
    public let messageIDs: [UUID]
    /// The reviewed entry kind. Nil means the template should not be offered as a rule.
    public let messageType: LedgerEntryKind?
    /// Whether the message records a movement or confirms one.
    public let messageRole: MessageRole?
    /// What the message appears to be, including non-transaction and transfer-leg shapes.
    public let messagePurpose: MessageAnalysisPurpose
    /// A second reference a message may name, such as the bank's counterpart reference.
    public let counterpartReference: String?
    /// True when the model saw a cash withdrawal. Those need an explicit account choice first.
    public let isCashWithdrawal: Bool

    public init(
        id: String,
        name: String,
        sender: String,
        examples: [String],
        fields: [MessageAnalysisField],
        issues: [String],
        expectedResult: String?,
        rawExamples: [String] = [],
        messageIDs: [UUID] = [],
        messageType: LedgerEntryKind? = nil,
        messageRole: MessageRole? = nil,
        messagePurpose: MessageAnalysisPurpose = .transaction,
        counterpartReference: String? = nil,
        isCashWithdrawal: Bool = false
    ) {
        self.id = id
        self.name = name
        self.sender = sender
        self.examples = examples
        self.fields = fields
        self.issues = issues
        self.expectedResult = expectedResult
        self.rawExamples = rawExamples
        self.messageIDs = messageIDs
        self.messageType = messageType
        self.messageRole = messageRole
        self.messagePurpose = messagePurpose
        self.counterpartReference = counterpartReference
        self.isCashWithdrawal = isCashWithdrawal
    }
}
