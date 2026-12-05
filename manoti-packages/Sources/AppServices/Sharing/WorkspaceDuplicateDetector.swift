//
//  WorkspaceDuplicateDetector.swift
//  AppServices
//

import AppModels
import CryptoKit
import Foundation

/// The minimum information needed to compare two workspace expenses without loading a
/// SwiftData model. Keeping this value type pure makes the duplicate rules testable and
/// reusable by the future CloudKit transport.
nonisolated public struct WorkspaceExpenseFingerprint: Equatable, Sendable {
    public let expenseID: UUID
    public let amountMinor: Int64
    public let currencyCode: String
    public let occurredAt: Date
    public let payee: String
    public let referenceHash: String

    public init(
        expenseID: UUID,
        amountMinor: Int64,
        currencyCode: String,
        occurredAt: Date,
        payee: String,
        referenceHash: String
    ) {
        self.expenseID = expenseID
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode.uppercased()
        self.occurredAt = occurredAt
        self.payee = payee
        self.referenceHash = referenceHash
    }
}

nonisolated public enum WorkspaceDuplicateMatch: String, Equatable, Sendable {
    /// Both records supplied the same non-empty reference hash.
    case reference
    /// Amount, currency, payee and a close timestamp match.
    case fallback
}

nonisolated public enum WorkspaceDuplicateVerdict: Equatable, Sendable {
    case unique
    case duplicate(expenseID: UUID, match: WorkspaceDuplicateMatch)
    /// Similar enough that a person must review it. This is never merged automatically.
    case possibleDuplicate([UUID])
}

/// Stable duplicate and idempotency keys for workspace submissions.
///
/// Exact reference matches win. Without a reference, amount, currency, merchant and a
/// bounded time window are used. Anything weaker is surfaced as a possible duplicate for
/// review, never merged silently.
nonisolated public enum WorkspaceDuplicateDetector {
    public static let fallbackWindow: TimeInterval = 12 * 60 * 60
    public static let possibleWindow: TimeInterval = 24 * 60 * 60

    public static func check(
        _ candidate: WorkspaceExpenseFingerprint,
        against existing: [WorkspaceExpenseFingerprint]
    ) -> WorkspaceDuplicateVerdict {
        let ordered = existing.sorted { $0.expenseID.uuidString < $1.expenseID.uuidString }

        if !candidate.referenceHash.isEmpty {
            for other in ordered
            where !other.referenceHash.isEmpty
                && other.referenceHash.caseInsensitiveCompare(candidate.referenceHash) == .orderedSame
            {
                return .duplicate(expenseID: other.expenseID, match: .reference)
            }
        }

        let candidatePayee = normalisedPayee(candidate.payee)
        var possible: [UUID] = []

        for other in ordered where other.expenseID != candidate.expenseID {
            guard other.amountMinor == candidate.amountMinor,
                other.currencyCode == candidate.currencyCode
            else {
                continue
            }

            let delta = abs(other.occurredAt.timeIntervalSince(candidate.occurredAt))
            guard delta <= possibleWindow else {
                continue
            }

            let samePayee = normalisedPayee(other.payee) == candidatePayee
            if samePayee && delta <= fallbackWindow {
                return .duplicate(expenseID: other.expenseID, match: .fallback)
            }

            possible.append(other.expenseID)
        }

        if !possible.isEmpty {
            return .possibleDuplicate(possible.sorted { $0.uuidString < $1.uuidString })
        }

        return .unique
    }

    /// A deterministic key for a submitted expense. It uses a reference when supplied;
    /// otherwise it hashes the allowlisted fallback fields and a UTC day bucket.
    public static func dedupeKey(
        amountMinor: Int64,
        currencyCode: String,
        occurredAt: Date,
        payee: String,
        referenceHash: String
    ) -> String {
        if !referenceHash.isEmpty {
            return "ref:" + hash(referenceHash.lowercased())
        }

        let day = Int(occurredAt.timeIntervalSince1970 / 86_400)
        let payload = [
            currencyCode.uppercased(),
            String(amountMinor),
            String(day),
            normalisedPayee(payee),
        ].joined(separator: "|")

        return "fallback:" + hash(payload)
    }

    /// The outbox uses the same key for the same record and operation, so a retried write
    /// never creates a second queued entry.
    public static func idempotencyKey(
        workspaceID: UUID,
        recordID: UUID,
        operation: WorkspaceOutboxOperation
    ) -> String {
        hash([workspaceID.uuidString, recordID.uuidString, operation.rawValue].joined(separator: "|"))
    }

    static func normalisedPayee(_ payee: String) -> String {
        payee
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}
