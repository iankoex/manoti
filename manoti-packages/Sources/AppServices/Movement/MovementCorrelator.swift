//
//  MovementCorrelator.swift
//  AppServices
//

import AppModels
import Foundation
import SwiftData

/// Finds the entry a message belongs to.
///
/// Reference matches are preferred. A merchant receipt without a usable reference may use a
/// narrow amount-and-time match, but only when exactly one candidate is found.
nonisolated struct MovementCorrelator {
    static let confirmationTimeWindow: TimeInterval = 10 * 60
    enum Match {
        /// The same movement. Either a duplicate delivery or a receipt waiting for its
        /// transaction.
        case entry(LedgerEntry)
        /// The opposite leg of a transfer.
        case counterpart(LedgerEntry)
    }

    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func match(for message: ParsedMessage) throws -> Match? {
        let refs = MovementRules.references(for: message)
        guard !refs.isEmpty else {
            return try confirmationByAmountAndTime(message)
        }

        let candidates = try entries(for: refs)
        let matching = candidates.filter { entry in
            guard !entry.isSoftDeleted,
                message.currencyCode.isEmpty || entry.currencyCode == message.currencyCode,
                MovementRules.directionCompatible(entry: entry, message: message),
                MovementRules.amountsAgree(
                    minor: message.amountMinor,
                    feeMinor: message.feeMinor,
                    otherMinor: entry.amountMinor,
                    otherFeeMinor: entry.feeMinor
                )
            else {
                return false
            }

            // A reference is unique. Do not let time reject a delayed message: a bank
            // alert collected hours or days later must still find its M-PESA receipt.
            return true
        }

        guard !matching.isEmpty else {
            return try confirmationByAmountAndTime(message)
        }

        let primary = MovementRules.normaliseReference(message.reference)
        let sorted = matching.sorted { lhs, rhs in
            // The entry that owns this message's own reference beats one that only names it
            // as a counterpart. This keeps a repeated M-PESA receipt on its own in-leg
            // instead of re-pairing it with the transfer's out-leg.
            let lhsPrimary =
                !primary.isEmpty && MovementRules.normaliseReference(lhs.externalRef) == primary
            let rhsPrimary =
                !primary.isEmpty && MovementRules.normaliseReference(rhs.externalRef) == primary

            if lhsPrimary != rhsPrimary {
                return lhsPrimary
            }

            let lhsOpposite = MovementRules.isOppositeTransferLeg(lhs, messageType: message.messageType)
            let rhsOpposite = MovementRules.isOppositeTransferLeg(rhs, messageType: message.messageType)

            if lhsOpposite != rhsOpposite {
                return lhsOpposite
            }

            let lhsGap = abs(lhs.occurredAt.timeIntervalSince(message.occurredAt))
            let rhsGap = abs(rhs.occurredAt.timeIntervalSince(message.occurredAt))
            if lhsGap != rhsGap {
                return lhsGap < rhsGap
            }

            return lhs.id.uuidString < rhs.id.uuidString
        }

        let best = sorted[0]
        if MovementRules.isOppositeTransferLeg(best, messageType: message.messageType) {
            return .counterpart(best)
        }

        return .entry(best)
    }

    /// A receipt with no shared reference may enrich an M-PESA expense only when amount,
    /// currency and message timestamp agree and there is exactly one plausible row.
    private func confirmationByAmountAndTime(_ message: ParsedMessage) throws -> Match? {
        guard message.role == .confirmation,
            message.dateFromMessage,
            message.amountMinor > 0,
            !message.payee.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return nil
        }

        let start = message.occurredAt.addingTimeInterval(-Self.confirmationTimeWindow)
        let end = message.occurredAt.addingTimeInterval(Self.confirmationTimeWindow)
        let expenseRaw = LedgerEntryKind.expense.rawValue
        let currencyCode = message.currencyCode
        let descriptor = FetchDescriptor<LedgerEntry>(
            predicate: #Predicate<LedgerEntry> {
                $0.occurredAt >= start && $0.occurredAt <= end
                    && $0.kindRaw == expenseRaw && $0.currencyCode == currencyCode
                    && !$0.isSoftDeleted && $0.statusRaw != "ignored"
            }
        )
        let candidates = try context.fetch(descriptor).filter { entry in
            guard !entry.isSoftDeleted,
                entry.status != .ignored,
                entry.kind == .expense,
                entry.account?.kind == .mobileMoney,
                MovementRules.amountsAgree(
                    minor: message.amountMinor,
                    feeMinor: 0,
                    otherMinor: entry.amountMinor,
                    otherFeeMinor: 0
                )
            else {
                return false
            }

            return true
        }

        guard candidates.count == 1, let candidate = candidates.first else {
            return nil
        }
        return .entry(candidate)
    }

    /// Entries whose stored reference equals any reference the message names.
    ///
    /// Three small fetches per reference keep this safe with SwiftData's predicate macro,
    /// which cannot map over a key-path array.
    private func entries(for refs: [String]) throws -> [LedgerEntry] {
        var found: [UUID: LedgerEntry] = [:]

        for ref in refs {
            // Soft-deleted entries are included on purpose: a deleted movement should absorb
            // a late message instead of being resurrected as a new row. Callers decide.
            let byExternal = FetchDescriptor<LedgerEntry>(
                predicate: #Predicate<LedgerEntry> { $0.externalRef == ref }
            )
            let byCounterpart = FetchDescriptor<LedgerEntry>(
                predicate: #Predicate<LedgerEntry> { $0.counterpartRef == ref }
            )
            let byConfirmation = FetchDescriptor<LedgerEntry>(
                predicate: #Predicate<LedgerEntry> { $0.confirmationRef == ref }
            )

            let external = try context.fetch(byExternal)
            let counterpart = try context.fetch(byCounterpart)
            let confirmation = try context.fetch(byConfirmation)

            for entry in external + counterpart + confirmation {
                found[entry.id] = entry
            }
        }

        return Array(found.values)
    }
}
