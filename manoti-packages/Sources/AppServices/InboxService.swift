//
//  InboxService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData

public enum InboxError: Error, Equatable {
    case originalMessageNotSaved
    case missingAccount
    case archivedAccount
    case archivedCategory
    case linkedTransfer
    case deletedEntry
    case currencyMismatch(expected: String, actual: String)
}

extension InboxError: LocalizedError {
    public var errorDescription: String? {
        switch self {
            case .originalMessageNotSaved:
                return "Manoti no longer has the original message text to retry."
            case .missingAccount:
                return "Choose an account for this entry."
            case .archivedAccount:
                return "That account is archived. Choose an active account."
            case .archivedCategory:
                return "That category is archived. Choose an active category."
            case .linkedTransfer:
                return "This entry belongs to a transfer. Review it from the Transfers screen."
            case .deletedEntry:
                return "This entry has already been deleted."
            case .currencyMismatch(let expected, let actual):
                return "This message is in \(actual). Choose a \(actual) account, not \(expected)."
        }
    }
}

@Observable
public final class InboxService: Loggable {
    private let context: ModelContext
    private let categoriser: CategoriserService
    private let outcomes: SuggestionOutcomeService

    public init(context: ModelContext) {
        self.context = context
        self.categoriser = CategoriserService(context: context)
        self.outcomes = SuggestionOutcomeService(context: context)
    }

    public func pending() throws -> [LedgerEntry] {
        try context.fetch(
            FetchDescriptor<LedgerEntry>(
                predicate: #Predicate<LedgerEntry> {
                    !$0.isSoftDeleted && $0.statusRaw == "needsReview" && $0.transfer == nil
                },
                sortBy: [SortDescriptor(\LedgerEntry.occurredAt, order: .reverse)]
            )
        )
    }

    /// Messages the parser could not read. Dismissed rows stay behind the scenes so the
    /// same shape is not new work next time.
    public func unparsed() throws -> [UnparsedMessage] {
        try context.fetch(
            FetchDescriptor<UnparsedMessage>(
                predicate: #Predicate<UnparsedMessage> { !$0.isDismissed },
                sortBy: [SortDescriptor(\UnparsedMessage.receivedAt, order: .reverse)]
            )
        )
    }

    public func dismiss(_ message: UnparsedMessage) throws {
        message.isDismissed = true
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    /// Tries a stored message again using the current parser rules. A message that parses
    /// successfully is removed from the unreadable list; it is then either recorded or
    /// absorbed into the matching ledger entry by `IngestService`.
    @discardableResult
    public func retry(_ message: UnparsedMessage) throws -> IngestOutcome {
        guard !message.rawText.isEmpty else {
            throw InboxError.originalMessageNotSaved
        }

        if message.dedupeHash.isEmpty {
            message.dedupeHash = IngestService.dedupeHash(
                sender: message.sender.isEmpty ? nil : message.sender,
                text: message.rawText
            )
        }

        let outcome = try IngestService(context: context).ingest(
            text: message.rawText,
            sender: message.sender.isEmpty ? nil : message.sender,
            receivedAt: message.receivedAt,
            allowPartialReceipt: true
        )
        if outcome.status != .unrecognised {
            context.delete(message)
        }
        try context.save()
        ManotiNotifications.postDataChanged()
        return outcome
    }

    /// Deletes every unreadable message, including ones dismissed earlier. Dismissing only
    /// hides a row; this removes the stored text too, so the rows do not accumulate forever.
    @discardableResult
    public func deleteAllUnparsed() throws -> Int {
        let messages = try context.fetch(FetchDescriptor<UnparsedMessage>())

        guard !messages.isEmpty else {
            return 0
        }

        for message in messages {
            context.delete(message)
        }

        try context.save()
        ManotiNotifications.postDataChanged()
        return messages.count
    }

    /// The account this merchant was last filed under, so Review can pre-fill it when
    /// routing did not identify one. Never crosses currencies or archived accounts.
    public func suggestedAccount(for entry: LedgerEntry) -> Account? {
        let key = MerchantKey.normalise(entry.payee)
        guard !key.isEmpty,
            let memories = try? context.fetch(FetchDescriptor<MerchantMemory>()),
            let account = memories.first(where: { $0.merchantKey == key })?.account,
            !account.isArchived,
            entry.currencyCode.isEmpty || account.currencyCode == entry.currencyCode
        else {
            return nil
        }

        return account
    }

    /// Whether this merchant has been explicitly trusted to file without review.
    public func autoApply(for payee: String) -> Bool {
        let key = MerchantKey.normalise(payee)
        guard !key.isEmpty,
            let memories = try? context.fetch(FetchDescriptor<MerchantMemory>())
        else {
            return false
        }

        return memories.first(where: { $0.merchantKey == key })?.autoApply ?? false
    }

    public func setAutoApply(
        _ enabled: Bool,
        for payee: String,
        category: SpendingCategory? = nil,
        account: Account? = nil
    ) throws {
        try categoriser.setAutoApply(enabled, for: payee, category: category, account: account)
    }

    public func suggestions(for entry: LedgerEntry) throws -> [CategorySuggestion] {
        let kind = entry.kind.categoryKind
        let suggestions = try categoriser.suggest(
            payee: entry.payee,
            amountMinor: entry.amountMinor + entry.feeMinor,
            date: entry.occurredAt,
            account: entry.account,
            kind: kind
        )

        guard suggestions.isEmpty, let fallback = try fallbackCategory(for: entry.kind) else {
            return suggestions
        }

        return [
            CategorySuggestion(
                category: fallback,
                confidence: 0.3,
                reason: entry.kind == .income ? "Income — choose the source" : "No match — pick a category"
            )
        ]
    }

    /// The starter "Uncategorised" or "Other income" row for one kind.
    ///
    /// A name repeated in another group is allowed now, so prefer the starter group and fall
    /// back to any same-named row when the starter group was renamed or deleted.
    nonisolated static func fallbackCategory(
        in categories: [SpendingCategory],
        for kind: LedgerEntryKind
    ) -> SpendingCategory? {
        let name = kind == .income ? "Other income" : "Uncategorised"
        let seedKey = kind == .income ? "income" : "other"
        let matches = categories.filter { $0.name == name && $0.kind == kind.categoryKind }

        return matches.first { $0.group?.seedKey == seedKey } ?? matches.first
    }

    private func fallbackCategory(for kind: LedgerEntryKind) throws -> SpendingCategory? {
        Self.fallbackCategory(in: try context.fetch(FetchDescriptor<SpendingCategory>()), for: kind)
    }

    /// The merchant's last manual split, if any, for the review form to offer.
    public func splitTemplate(for entry: LedgerEntry) throws -> SplitTemplate? {
        try CategoriserService(context: context).splitTemplate(for: entry.payee)
    }

    /// Confirms a reviewed entry and records what happened to the suggestion.
    ///
    /// `suggestedCategory` and `suggestedAccount` are the values the review screen offered
    /// before the user edited anything. They let an acceptance be told apart from a correction
    /// without treating the final value as a suggestion when there was none.
    public func confirm(
        _ entry: LedgerEntry,
        account: Account?,
        category: SpendingCategory?,
        suggestedCategory: SpendingCategory? = nil,
        suggestedAccount: Account? = nil,
        merchantLearning: MerchantLearningChoice = .justThisTime,
        aliasMerchantKey: String? = nil
    ) throws {
        guard !entry.isSoftDeleted else {
            throw InboxError.deletedEntry
        }

        guard entry.transfer == nil else {
            throw InboxError.linkedTransfer
        }

        guard let account else {
            throw InboxError.missingAccount
        }

        guard !account.isArchived else {
            throw InboxError.archivedAccount
        }

        guard entry.currencyCode.isEmpty || entry.currencyCode == account.currencyCode else {
            throw InboxError.currencyMismatch(expected: account.currencyCode, actual: entry.currencyCode)
        }

        if let category, category.isArchived {
            throw InboxError.archivedCategory
        }

        // A loan entry is already complete: it has no category, learns no merchant and has no
        // suggestion to score. Confirmation only files the account the person chose.
        if entry.loan != nil {
            do {
                entry.account = account
                entry.status = .confirmed

                try context.save()
            } catch {
                context.rollback()
                throw error
            }

            ManotiNotifications.postDataChanged()
            return
        }

        // Read the shape before changing the entry. A split was already written by the form's
        // save, so it stays split; a single line takes the chosen category here.
        let wasSplit = entry.orderedLines.count > 1
        let splitCategoryIDs = entry.orderedLines.compactMap { $0.category?.id }

        do {
            entry.account = account
            entry.status = .confirmed

            if let line = entry.orderedLines.first, entry.orderedLines.count == 1 {
                // A single-line review still takes the chosen category here. A split entry
                // was already written by the form's save and must not be flattened.
                line.category = category
                line.amountMinor = entry.amountMinor
            } else if entry.orderedLines.isEmpty, entry.kind == .expense || entry.kind == .income {
                let line = LedgerEntryLine(amountMinor: entry.amountMinor, category: category)
                context.insert(line)
                line.entry = entry
                entry.lines = [line]
            }

            // An alias is only written when the person explicitly confirms "Same merchant
            // as X?". It must land before learning so a remember choice updates that memory.
            if let aliasMerchantKey {
                try categoriser.confirmAlias(payee: entry.payee, merchantKey: aliasMerchantKey)
            }

            // Review learning is opt-in. The form saves with learning disabled and this is
            // the single place that teaches, so "just this time" cannot update memory.
            if merchantLearning.teachesMerchantMemory {
                try teachMerchantMemory(
                    for: entry,
                    account: account,
                    category: category,
                    wasSplit: wasSplit
                )
            }

            try context.save()

            try outcomes.record(
                entry: entry,
                outcome: outcomeKind(
                    for: category,
                    suggestedCategory: suggestedCategory,
                    account: account,
                    suggestedAccount: suggestedAccount,
                    wasSplit: wasSplit
                ),
                origin: .explicit,
                suggestedCategory: suggestedCategory,
                chosenCategory: category,
                suggestedAccount: suggestedAccount,
                chosenAccount: account,
                wasSplit: wasSplit,
                splitCategoryIDs: splitCategoryIDs,
                merchantLearning: merchantLearning
            )
        } catch {
            context.rollback()
            throw error
        }

        ManotiNotifications.postDataChanged()
    }

    /// Teaches the merchant memory for a review where the person chose "Remember this for
    /// this merchant". Accepted-unchanged suggestions learn too, because the choice is
    /// explicit rather than inferred from whether the category changed.
    private func teachMerchantMemory(
        for entry: LedgerEntry,
        account: Account?,
        category: SpendingCategory?,
        wasSplit: Bool
    ) throws {
        guard !entry.payee.isEmpty else {
            return
        }

        if wasSplit {
            let lines = entry.orderedLines.map {
                LedgerLineInput(amountMinor: $0.amountMinor, category: $0.category)
            }

            guard let template = SplitTemplate.from(lines: lines) else {
                return
            }

            try categoriser.recordSplitLearning(
                payee: entry.payee,
                template: template,
                account: account
            )
        } else if let category {
            try categoriser.recordLearning(
                payee: entry.payee,
                category: category,
                account: account
            )
        }
    }

    private func outcomeKind(
        for category: SpendingCategory?,
        suggestedCategory: SpendingCategory?,
        account: Account?,
        suggestedAccount: Account?,
        wasSplit: Bool
    ) -> SuggestionOutcomeKind {
        if wasSplit {
            return .split
        }

        guard let category else {
            return .noCategory
        }

        // A correction to either half of the suggestion is still a correction. When no
        // account or category was offered, there is nothing to have accepted or changed.
        let categoryChanged = suggestedCategory.map { $0.id != category.id } ?? false
        let accountChanged = suggestedAccount.map { $0.id != account?.id } ?? false

        return categoryChanged || accountChanged ? .corrected : .accepted
    }

    public func ignore(_ entry: LedgerEntry, reason: IngestMemoryReason = .notATransaction) throws {
        guard !entry.isSoftDeleted else {
            throw InboxError.deletedEntry
        }

        guard entry.transfer == nil else {
            throw InboxError.linkedTransfer
        }

        entry.status = .ignored

        // Only a fingerprint computed at ingest can teach anything. When the fingerprint
        // is missing (an older row, or a manually created entry) the ignore still works,
        // it just has nothing durable to remember.
        if !entry.ingestFingerprint.isEmpty {
            try recordMemory(for: entry, reason: reason)
        }

        try context.save()

        // An ignore is an explicit choice, but it is not a category or account confirmation.
        try outcomes.record(
            entry: entry,
            outcome: .ignored,
            origin: .explicit,
            chosenAccount: entry.account
        )

        ManotiNotifications.postDataChanged()
    }

    /// Rows ingest filed automatically because the user ignored that message pattern before.
    public func autoIgnored() throws -> [LedgerEntry] {
        try context.fetch(
            FetchDescriptor<LedgerEntry>(
                predicate: #Predicate<LedgerEntry> {
                    !$0.isSoftDeleted && $0.statusRaw == "ignored" && $0.sourceRaw == "message"
                },
                sortBy: [SortDescriptor(\LedgerEntry.occurredAt, order: .reverse)]
            )
        )
    }

    /// Puts an auto-ignored row back in Review and forgets the pattern that hid it.
    public func undoAutoIgnore(_ entry: LedgerEntry) throws {
        entry.status = .needsReview

        if !entry.ingestFingerprint.isEmpty {
            let fingerprint = entry.ingestFingerprint
            let memories = try context.fetch(FetchDescriptor<IngestMemory>())
            for memory in memories
            where memory.fingerprint == fingerprint && memory.reason == .notATransaction {
                context.delete(memory)
            }
        }

        // Undo also reverses the audit row written when the entry was ignored.
        let ignoredOutcomes = try context.fetch(FetchDescriptor<SuggestionOutcome>())
        for outcome in ignoredOutcomes where outcome.entryID == entry.id && outcome.outcome == .ignored {
            context.delete(outcome)
        }

        try context.save()
        ManotiNotifications.postDataChanged()
    }

    /// Removes one auto-ignored row from history. The learned message pattern is kept, so new
    /// look-alikes stay out of Review. This is a hard delete: ignored rows are audit history,
    /// not ledger data, and they would otherwise accumulate forever.
    public func deleteAutoIgnored(_ entry: LedgerEntry) throws {
        guard !entry.isSoftDeleted, entry.status == .ignored, entry.source == .message else {
            return
        }

        context.delete(entry)
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    /// Removes every auto-ignored row, keeping all learned message patterns.
    @discardableResult
    public func deleteAllAutoIgnored() throws -> Int {
        let rows = try autoIgnored()

        guard !rows.isEmpty else {
            return 0
        }

        for entry in rows {
            context.delete(entry)
        }

        try context.save()
        ManotiNotifications.postDataChanged()
        return rows.count
    }

    /// A likely repeat of money already in the ledger. Never linked automatically.
    public func possibleDuplicate(of entry: LedgerEntry) -> LedgerEntry? {
        guard let account = entry.account else {
            return nil
        }

        let kindRaw = entry.kindRaw
        let amountMinor = entry.amountMinor
        let window: TimeInterval = 5 * 60
        let lower = entry.occurredAt.addingTimeInterval(-window)
        let upper = entry.occurredAt.addingTimeInterval(window)

        let candidates = try? context.fetch(
            FetchDescriptor<LedgerEntry>(
                predicate: #Predicate<LedgerEntry> {
                    !$0.isSoftDeleted && $0.statusRaw != "ignored"
                        && $0.kindRaw == kindRaw && $0.amountMinor == amountMinor
                }
            )
        )

        return (candidates ?? []).first {
            $0.id != entry.id
                && $0.account?.id == account.id
                && $0.occurredAt >= lower
                && $0.occurredAt <= upper
        }
    }

    /// Everything the app has learned from the Inbox, newest first.
    public func memories() throws -> [IngestMemory] {
        try context.fetch(
            FetchDescriptor<IngestMemory>(
                sortBy: [SortDescriptor(\IngestMemory.lastSeenAt, order: .reverse)]
            )
        )
    }

    public func deleteMemory(_ memory: IngestMemory) throws {
        context.delete(memory)
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    // MARK: - Suggestion outcomes

    /// Everything recorded about suggestions, newest first.
    public func suggestionOutcomes(limit: Int? = nil) throws -> [SuggestionOutcome] {
        try outcomes.outcomes(limit: limit)
    }

    /// Removes one audit row without changing the entry or merchant memory.
    public func deleteSuggestionOutcome(_ outcome: SuggestionOutcome) throws {
        try outcomes.remove(outcome)
    }

    @discardableResult
    public func deleteAllSuggestionOutcomes() throws -> Int {
        try outcomes.deleteAll()
    }

    /// Removes a merchant's remembered category, account, aliases and outcome audit.
    @discardableResult
    public func forgetMerchantLearning(for payee: String) throws -> Int {
        try outcomes.forgetMerchant(payee: payee)
    }

    private func recordMemory(for entry: LedgerEntry, reason: IngestMemoryReason) throws {
        let fingerprint = entry.ingestFingerprint
        let memories = try context.fetch(FetchDescriptor<IngestMemory>())
        let memory =
            memories.first { $0.fingerprint == fingerprint && $0.reason == reason }
            ?? {
                let created = IngestMemory(
                    sender: entry.messageSender,
                    fingerprint: fingerprint,
                    reason: reason
                )
                context.insert(created)
                return created
            }()

        memory.hitCount += 1
        memory.lastSeenAt = Date()
        memory.amountMinor = entry.amountMinor
        memory.kindRaw = entry.kindRaw
        memory.externalRef = entry.externalRef
    }
}
