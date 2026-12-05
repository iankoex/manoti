//
//  SuggestionOutcomeService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData

/// Records and removes what happened to suggestions.
///
/// The ledger and merchant memory stay the source of truth. This service adds a small,
/// inspectable audit trail so later ranking work can tell an explicit choice from a value
/// that was filed automatically or never reviewed.
@Observable
nonisolated public final class SuggestionOutcomeService: Loggable {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    @discardableResult
    public func record(
        entry: LedgerEntry,
        outcome: SuggestionOutcomeKind,
        origin: SuggestionOutcomeOrigin,
        suggestedCategory: SpendingCategory? = nil,
        chosenCategory: SpendingCategory? = nil,
        suggestedAccount: Account? = nil,
        chosenAccount: Account? = nil,
        wasSplit: Bool = false,
        splitCategoryIDs: [UUID] = [],
        merchantLearning: MerchantLearningChoice = .justThisTime
    ) throws -> SuggestionOutcome {
        let key = MerchantKey.normalise(entry.payee)
        let record = SuggestionOutcome(
            merchantKey: key,
            merchantDisplayName: entry.payee,
            outcome: outcome,
            origin: origin,
            transactionKind: entry.kind,
            source: entry.source,
            currencyCode: entry.currencyCode,
            merchantLearning: merchantLearning
        )

        record.entryID = entry.id
        record.accountID = chosenAccount?.id ?? entry.account?.id
        record.amountMinor = entry.amountMinor
        record.payeeEdited = entry.payeeWasEdited
        record.categoryKindRaw = (chosenCategory?.kind ?? entry.kind.categoryKind).rawValue
        record.wasSplit = wasSplit
        record.suggestedCategoryID = suggestedCategory?.id
        record.chosenCategoryID = chosenCategory?.id
        record.suggestedAccountID = suggestedAccount?.id
        record.chosenAccountID = chosenAccount?.id ?? entry.account?.id
        record.splitCategoryIDs = splitCategoryIDs
        record.merchantMemoryID = try memoryID(for: key)

        context.insert(record)
        try context.save()
        ManotiNotifications.postDataChanged()
        return record
    }

    public func outcomes(limit: Int? = nil) throws -> [SuggestionOutcome] {
        var descriptor = FetchDescriptor<SuggestionOutcome>(
            sortBy: [SortDescriptor(\SuggestionOutcome.createdAt, order: .reverse)]
        )

        if let limit {
            descriptor.fetchLimit = limit
        }

        return try context.fetch(descriptor)
    }

    public func outcomes(forMerchantKey key: String) throws -> [SuggestionOutcome] {
        let rows = try context.fetch(
            FetchDescriptor<SuggestionOutcome>(
                sortBy: [SortDescriptor(\SuggestionOutcome.createdAt, order: .reverse)]
            )
        )
        return rows.filter { $0.merchantKey == key }
    }

    /// Removes one audit row. The ledger entry and merchant memory are untouched.
    public func remove(_ outcome: SuggestionOutcome) throws {
        context.delete(outcome)
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    @discardableResult
    public func removeOutcomes(forMerchantKey key: String) throws -> Int {
        let deleted = try deleteOutcomes(forMerchantKey: key)
        guard deleted > 0 else {
            return 0
        }

        try context.save()
        ManotiNotifications.postDataChanged()
        return deleted
    }

    @discardableResult
    public func deleteAll() throws -> Int {
        let rows = try context.fetch(FetchDescriptor<SuggestionOutcome>())
        guard !rows.isEmpty else {
            return 0
        }

        for row in rows {
            context.delete(row)
        }

        try context.save()
        ManotiNotifications.postDataChanged()
        return rows.count
    }

    /// Forgets a merchant's remembered category, account, aliases and outcome audit.
    ///
    /// Matches the exact normalised key or one of its stored aliases, so a mistaken merge is
    /// removed without touching an unrelated merchant.
    @discardableResult
    public func forgetMerchant(payee: String) throws -> Int {
        let key = MerchantKey.normalise(payee)
        guard !key.isEmpty else {
            return 0
        }

        var deleted = 0
        var keys: Set<String> = [key]
        var memoryIDs: Set<UUID> = []
        let memories = try context.fetch(FetchDescriptor<MerchantMemory>())

        for memory in memories {
            let aliasKeys = Set((memory.aliases ?? []).map(\.aliasKey))
            guard memory.merchantKey == key || aliasKeys.contains(key) else {
                continue
            }

            keys.insert(memory.merchantKey)
            keys.formUnion(aliasKeys)
            memoryIDs.insert(memory.id)

            for alias in memory.aliases ?? [] {
                context.delete(alias)
            }

            context.delete(memory)
            deleted += 1
        }

        deleted += try deleteOutcomes(keys: keys, memoryIDs: memoryIDs)

        if deleted > 0 {
            try context.save()
            ManotiNotifications.postDataChanged()
        }

        return deleted
    }

    private func deleteOutcomes(forMerchantKey key: String) throws -> Int {
        try deleteOutcomes(keys: [key], memoryIDs: [])
    }

    private func deleteOutcomes(keys: Set<String>, memoryIDs: Set<UUID>) throws -> Int {
        let rows = try context.fetch(FetchDescriptor<SuggestionOutcome>())
        let matching = rows.filter { row in
            keys.contains(row.merchantKey)
                || row.merchantMemoryID.map(memoryIDs.contains) == true
        }

        for row in matching {
            context.delete(row)
        }

        return matching.count
    }

    private func memoryID(for key: String) throws -> UUID? {
        guard !key.isEmpty else {
            return nil
        }

        let memories = try context.fetch(FetchDescriptor<MerchantMemory>())

        if let exact = memories.first(where: { $0.merchantKey == key }) {
            return exact.id
        }

        return memories.first {
            ($0.aliases ?? []).contains { $0.aliasKey == key }
        }?.id
    }
}
