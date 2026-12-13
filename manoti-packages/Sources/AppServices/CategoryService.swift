//
//  CategoryService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData

public enum CategoryError: Error, Equatable {
    case emptyName
    case duplicateName
    case emptyGroupName
    case duplicateGroupName
    case kindInUse
    case categoryNotArchived
    case categoryHasLedgerLines
    case groupHasLedgerLines([String])
    case builtInGroup
}

extension CategoryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
            case .emptyName:
                return "Give the category a name."
            case .duplicateName:
                return "That name is already used by another category."
            case .emptyGroupName:
                return "Give the group a name."
            case .duplicateGroupName:
                return "A group with that name already exists."
            case .kindInUse:
                return "This category is used by a budget envelope. Archive the envelope before making it income."
            case .categoryNotArchived:
                return "Archive the category before deleting it."
            case .categoryHasLedgerLines:
                return "This category has transactions and must stay archived to keep its history."
            case .groupHasLedgerLines(let names):
                return "Move or keep these categories before deleting the group: \(names.joined(separator: ", "))."
            case .builtInGroup:
                return "Built-in groups can be archived but not deleted."
        }
    }
}

/// What one duplicate-taxonomy repair changed. All zero means the store was already clean.
public struct TaxonomyRepairSummary: Equatable, Sendable {
    public var mergedGroupCount: Int
    public var mergedCategoryCount: Int
    public var movedCategoryCount: Int

    public var didChange: Bool {
        mergedGroupCount > 0 || mergedCategoryCount > 0 || movedCategoryCount > 0
    }

    public init(
        mergedGroupCount: Int = 0,
        mergedCategoryCount: Int = 0,
        movedCategoryCount: Int = 0
    ) {
        self.mergedGroupCount = mergedGroupCount
        self.mergedCategoryCount = mergedCategoryCount
        self.movedCategoryCount = movedCategoryCount
    }
}

/// What deleting one category would remove or detach.
public struct CategoryDeletionPreview: Equatable, Sendable {
    public let hasLedgerLines: Bool
    public let detachedEnvelopeCount: Int
    public let detachedFundCount: Int
    public let detachedRuleCount: Int
    public let detachedMemoryCount: Int

    public var canDelete: Bool {
        !hasLedgerLines
    }

    public init(
        hasLedgerLines: Bool,
        detachedEnvelopeCount: Int,
        detachedFundCount: Int,
        detachedRuleCount: Int,
        detachedMemoryCount: Int
    ) {
        self.hasLedgerLines = hasLedgerLines
        self.detachedEnvelopeCount = detachedEnvelopeCount
        self.detachedFundCount = detachedFundCount
        self.detachedRuleCount = detachedRuleCount
        self.detachedMemoryCount = detachedMemoryCount
    }
}

/// What deleting one group would remove or detach.
public struct GroupDeletionPreview: Equatable, Sendable {
    public let categoryCount: Int
    public let blockingCategoryNames: [String]
    public let detachedEnvelopeCount: Int
    public let detachedFundCount: Int
    public let detachedRuleCount: Int
    public let detachedMemoryCount: Int

    public var canDelete: Bool {
        blockingCategoryNames.isEmpty
    }

    public init(
        categoryCount: Int,
        blockingCategoryNames: [String],
        detachedEnvelopeCount: Int,
        detachedFundCount: Int,
        detachedRuleCount: Int,
        detachedMemoryCount: Int
    ) {
        self.categoryCount = categoryCount
        self.blockingCategoryNames = blockingCategoryNames
        self.detachedEnvelopeCount = detachedEnvelopeCount
        self.detachedFundCount = detachedFundCount
        self.detachedRuleCount = detachedRuleCount
        self.detachedMemoryCount = detachedMemoryCount
    }
}

@Observable
public final class CategoryService: Loggable {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    /// Non-archived groups in sort order.
    ///
    /// Prefer `fetchAllGroups` when archived rows are needed.
    public func fetchGroups() throws -> [CategoryGroup] {
        try context.fetch(
            FetchDescriptor<CategoryGroup>(
                predicate: #Predicate<CategoryGroup> { !$0.isArchived },
                sortBy: [SortDescriptor(\CategoryGroup.sortIndex)]
            )
        )
    }

    /// Every group, including archived ones.
    ///
    /// Callers use the group's own sorted accessors.
    public func fetchAllGroups() throws -> [CategoryGroup] {
        try context.fetch(
            FetchDescriptor<CategoryGroup>(
                sortBy: [SortDescriptor(\CategoryGroup.sortIndex), SortDescriptor(\CategoryGroup.name)]
            )
        )
    }

    @discardableResult
    public func createGroup(name: String, symbolName: String = "square.grid.2x2", colorHex: String = "#8E8E93") throws
        -> CategoryGroup
    {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CategoryError.emptyGroupName }
        let groups = try fetchAllGroups()
        try ensureUniqueGroupName(trimmed, among: groups, excluding: nil)
        let group = CategoryGroup(
            name: trimmed,
            symbolName: symbolName,
            colorHex: HexColor.normalised(colorHex) ?? colorHex,
            sortIndex: (groups.map(\.sortIndex).max() ?? -1) + 1
        )
        context.insert(group)
        try context.save()
        ManotiNotifications.postDataChanged()
        return group
    }

    public func updateGroup(
        _ group: CategoryGroup, name: String, symbolName: String, colorHex: String, isArchived: Bool
    ) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CategoryError.emptyGroupName }
        try ensureUniqueGroupName(trimmed, among: fetchAllGroups(), excluding: group)
        group.name = trimmed
        group.symbolName = symbolName
        group.colorHex = HexColor.normalised(colorHex) ?? group.colorHex
        group.isArchived = isArchived
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    /// Non-archived categories, flattened in group order and then category order.
    public func fetchCategories() throws -> [SpendingCategory] {
        try fetchGroups().flatMap(\.visibleCategories)
    }

    /// Non-archived categories of one kind, in the same order as `fetchCategories()`.
    public func fetchCategories(kind: CategoryKind) throws -> [SpendingCategory] {
        try fetchCategories().filter { $0.kind == kind }
    }

    @discardableResult
    public func createCategory(
        name: String,
        symbolName: String,
        colorHex: String,
        isFixed: Bool = false,
        keywords: String = "",
        monthlyDefaultMinor: Int64? = nil,
        kind: CategoryKind = .expense,
        group: CategoryGroup? = nil
    ) throws -> SpendingCategory {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CategoryError.emptyName
        }

        try ensureUniqueName(trimmed, kind: kind, group: group, excluding: nil)

        let siblings = try siblings(in: group)
        let nextIndex = (siblings.map(\.sortIndex).max() ?? -1) + 1
        let category = SpendingCategory(
            name: trimmed,
            symbolName: symbolName,
            colorHex: HexColor.normalised(colorHex) ?? colorHex,
            isFixed: isFixed,
            keywords: keywords.trimmingCharacters(in: .whitespacesAndNewlines),
            sortIndex: nextIndex,
            kind: kind
        )
        category.monthlyDefaultMinor = monthlyDefaultMinor
        category.group = group
        context.insert(category)

        try context.save()
        ManotiNotifications.postDataChanged()
        return category
    }

    public func update(
        _ category: SpendingCategory,
        name: String,
        symbolName: String,
        colorHex: String,
        isFixed: Bool,
        keywords: String,
        monthlyDefaultMinor: Int64?,
        group: CategoryGroup?,
        isArchived: Bool,
        kind: CategoryKind? = nil
    ) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CategoryError.emptyName
        }

        if let kind, kind == .income, !(category.budgetEnvelopes ?? []).isEmpty {
            throw CategoryError.kindInUse
        }

        let nameIsUnchanged = CategoryName.isSame(trimmed, category.name)
        let kindIsUnchanged = kind == nil || kind == category.kind
        let groupIsUnchanged = category.group?.id == group?.id
        if !(nameIsUnchanged && kindIsUnchanged && groupIsUnchanged) {
            try ensureUniqueName(
                trimmed,
                kind: kind ?? category.kind,
                group: group,
                excluding: category
            )
        }

        let siblings = try siblings(in: group)
        if category.group?.id != group?.id {
            let targetSiblings = siblings.filter { $0.id != category.id }
            category.sortIndex = (targetSiblings.map(\.sortIndex).max() ?? -1) + 1
        }

        category.name = trimmed
        category.symbolName = symbolName
        category.colorHex = HexColor.normalised(colorHex) ?? category.colorHex
        category.isFixed = isFixed
        category.keywords = keywords.trimmingCharacters(in: .whitespacesAndNewlines)
        category.monthlyDefaultMinor = monthlyDefaultMinor
        category.group = group
        category.isArchived = isArchived
        if let kind {
            category.kind = kind
        }

        try context.save()
        ManotiNotifications.postDataChanged()
    }

    public func setArchived(_ category: SpendingCategory, _ archived: Bool) throws {
        category.isArchived = archived
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    /// Moves a category to another group, appending it to the target order.
    ///
    /// This is the same group change the editor's picker performs, exposed for the list's
    /// direct Move action. A legacy duplicate name is reported rather than silently merged.
    public func moveCategory(_ category: SpendingCategory, to group: CategoryGroup) throws {
        guard category.group?.id != group.id else {
            return
        }

        try ensureUniqueName(category.name, kind: category.kind, group: group, excluding: category)

        let nextIndex = ((group.categories ?? []).map(\.sortIndex).max() ?? -1) + 1
        category.group = group
        category.sortIndex = nextIndex
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    /// Deletes an archived category that has never been used by a ledger entry.
    public func deleteCategory(_ category: SpendingCategory) throws {
        guard category.isArchived else {
            throw CategoryError.categoryNotArchived
        }

        guard !category.hasLedgerLines else {
            throw CategoryError.categoryHasLedgerLines
        }

        try pruneMerchantReferences(categoryID: category.id)
        context.delete(category)
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    /// Deletes a user-created group when none of its categories has ledger history.
    ///
    /// Built-in groups are archive-only: seeding would recreate a deleted starter group.
    public func deleteGroup(_ group: CategoryGroup) throws {
        guard group.seedKey.isEmpty else {
            throw CategoryError.builtInGroup
        }

        let categories = group.categories ?? []
        let blockingNames = categories
            .filter(\.hasLedgerLines)
            .map(\.name)
            .sorted()
        guard blockingNames.isEmpty else {
            throw CategoryError.groupHasLedgerLines(blockingNames)
        }

        for category in categories {
            try pruneMerchantReferences(categoryID: category.id)
            context.delete(category)
        }

        context.delete(group)
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    public func deletionPreview(for category: SpendingCategory) -> CategoryDeletionPreview {
        CategoryDeletionPreview(
            hasLedgerLines: category.hasLedgerLines,
            detachedEnvelopeCount: (category.budgetEnvelopes ?? []).count,
            detachedFundCount: (category.sinkingFunds ?? []).count,
            detachedRuleCount: (category.smartRules ?? []).count,
            detachedMemoryCount: (category.merchantMemories ?? []).count
        )
    }

    public func deletionPreview(for group: CategoryGroup) -> GroupDeletionPreview {
        let categories = group.categories ?? []

        return GroupDeletionPreview(
            categoryCount: categories.count,
            blockingCategoryNames: categories.filter(\.hasLedgerLines).map(\.name).sorted(),
            detachedEnvelopeCount: categories.reduce(0) { $0 + ($1.budgetEnvelopes ?? []).count },
            detachedFundCount: categories.reduce(0) { $0 + ($1.sinkingFunds ?? []).count },
            detachedRuleCount: categories.reduce(0) { $0 + ($1.smartRules ?? []).count },
            detachedMemoryCount: categories.reduce(0) { $0 + ($1.merchantMemories ?? []).count }
        )
    }

    /// Collapses duplicate seeded groups and duplicate category names.
    ///
    /// Safe to run at launch, after a restore, and whenever the category screens load. It does
    /// nothing when the store is clean. Ledger lines and the other category references are
    /// repointed at the survivor before the duplicate rows are removed.
    @discardableResult
    public func repairDuplicateTaxonomy() throws -> TaxonomyRepairSummary {
        var summary = TaxonomyRepairSummary()
        var changed = false
        let groups = try fetchAllGroups()

        for group in groups where group.seedKey.isEmpty {
            if let seed = StarterTaxonomy.groups.first(where: { CategoryName.isSame($0.name, group.name) }) {
                group.seedKey = seed.key
                changed = true
            }
        }

        var mergedGroupIDs = Set<UUID>()
        let seededGroups = try fetchAllGroups().filter { !$0.seedKey.isEmpty }
        let seededBuckets = Dictionary(grouping: seededGroups, by: { $0.seedKey.lowercased() })

        for bucket in seededBuckets.values where bucket.count > 1 {
            let survivor = chooseGroupSurvivor(bucket)
            for group in bucket where group.id != survivor.id {
                try mergeGroup(group, into: survivor, summary: &summary)
                mergedGroupIDs.insert(group.id)
            }
            summary.mergedGroupCount += bucket.count - 1
            changed = true
        }

        let remainingGroups = try fetchAllGroups().filter { !mergedGroupIDs.contains($0.id) }
        let nameBuckets = Dictionary(grouping: remainingGroups, by: { CategoryName.normalised($0.name) })

        for bucket in nameBuckets.values where bucket.count > 1 {
            let survivor = chooseGroupSurvivor(bucket)
            for group in bucket where group.id != survivor.id {
                try mergeGroup(group, into: survivor, summary: &summary)
                mergedGroupIDs.insert(group.id)
            }
            summary.mergedGroupCount += bucket.count - 1
            changed = true
        }

        if try mergeDuplicateCategories(summary: &summary) {
            changed = true
        }

        if changed {
            try context.save()
            ManotiNotifications.postDataChanged()
            log(
                "Taxonomy repair: \(summary.mergedGroupCount) groups, \(summary.mergedCategoryCount) categories merged, \(summary.movedCategoryCount) moved.",
                level: .info
            )
        }

        return summary
    }

    private func mergeGroup(
        _ duplicate: CategoryGroup,
        into survivor: CategoryGroup,
        summary: inout TaxonomyRepairSummary
    ) throws {
        for category in duplicate.categories ?? [] {
            try mergeCategory(category, intoGroup: survivor, summary: &summary)
        }

        if survivor.seedKey.isEmpty {
            survivor.seedKey = duplicate.seedKey
        }

        context.delete(duplicate)
    }

    private func mergeCategory(
        _ category: SpendingCategory,
        intoGroup group: CategoryGroup,
        summary: inout TaxonomyRepairSummary
    ) throws {
        let existing = (group.categories ?? []).first { candidate in
            candidate.id != category.id
                && candidate.kind == category.kind
                && CategoryName.isSame(candidate.name, category.name)
        }

        if let existing {
            try mergeCategory(category, into: existing, summary: &summary)
            return
        }

        let nextIndex = ((group.categories ?? []).map(\.sortIndex).max() ?? -1) + 1
        category.group = group
        category.sortIndex = nextIndex
        summary.movedCategoryCount += 1
    }

    private func mergeCategory(
        _ duplicate: SpendingCategory,
        into survivor: SpendingCategory,
        summary: inout TaxonomyRepairSummary
    ) throws {
        guard duplicate.id != survivor.id else {
            return
        }

        for line in duplicate.transactionLines ?? [] {
            line.category = survivor
        }

        for rule in duplicate.smartRules ?? [] {
            rule.targetCategory = survivor
        }

        for fund in duplicate.sinkingFunds ?? [] {
            fund.category = survivor
        }

        for envelope in duplicate.budgetEnvelopes ?? [] {
            if let existing = (survivor.budgetEnvelopes ?? []).first(where: {
                $0.period?.id == envelope.period?.id
            }) {
                try mergeEnvelope(envelope, into: existing)
            } else {
                envelope.category = survivor
            }
        }

        for memory in try context.fetch(FetchDescriptor<MerchantMemory>()) {
            var counts = memory.categoryCounts
            if let count = counts.removeValue(forKey: duplicate.id) {
                counts[survivor.id, default: 0] += count
                memory.categoryCounts = counts
            }

            if let template = memory.splitTemplate,
                template.lines.contains(where: { $0.categoryID == duplicate.id })
            {
                memory.splitTemplate = SplitTemplate(
                    lines: template.lines.map { line in
                        SplitTemplateLine(
                            categoryID: line.categoryID == duplicate.id ? survivor.id : line.categoryID,
                            weightBasisPoints: line.weightBasisPoints
                        )
                    }
                )
            }

            if memory.category?.id == duplicate.id {
                memory.category = survivor
            }
        }

        for outcome in try context.fetch(FetchDescriptor<SuggestionOutcome>()) {
            if outcome.suggestedCategoryID == duplicate.id {
                outcome.suggestedCategoryID = survivor.id
            }
            if outcome.chosenCategoryID == duplicate.id {
                outcome.chosenCategoryID = survivor.id
            }

            let ids = outcome.splitCategoryIDs
            if ids.contains(duplicate.id) {
                var seen = Set<UUID>()
                outcome.splitCategoryIDs = ids
                    .map { $0 == duplicate.id ? survivor.id : $0 }
                    .filter { seen.insert($0).inserted }
            }
        }

        survivor.keywords = mergedKeywords(survivor.keywords, duplicate.keywords)
        survivor.isFixed = survivor.isFixed || duplicate.isFixed
        if survivor.monthlyDefaultMinor == nil {
            survivor.monthlyDefaultMinor = duplicate.monthlyDefaultMinor
        }
        survivor.isArchived = survivor.isArchived && duplicate.isArchived

        context.delete(duplicate)
        summary.mergedCategoryCount += 1
    }

    private func mergeEnvelope(_ duplicate: Envelope, into survivor: Envelope) throws {
        let keep: Envelope
        let discard: Envelope

        if duplicate.createdAt < survivor.createdAt {
            keep = duplicate
            discard = survivor
            keep.category = survivor.category
        } else {
            keep = survivor
            discard = duplicate
        }

        for alert in discard.alerts ?? [] {
            if !(keep.alerts ?? []).contains(where: { $0.thresholdPercent == alert.thresholdPercent }) {
                alert.envelope = keep
            }
        }

        for record in try context.fetch(FetchDescriptor<NotificationAlertRecord>())
        where record.envelopeID == discard.id {
            record.envelopeID = keep.id
            if record.identityKey.contains(discard.id.uuidString) {
                record.identityKey = record.identityKey.replacingOccurrences(
                    of: discard.id.uuidString,
                    with: keep.id.uuidString
                )
            }
        }

        context.delete(discard)
    }

    private struct CategoryScopeKey: Hashable {
        let groupID: UUID?
        let kind: CategoryKind
        let name: String
    }

    /// Merges categories that collide inside one group with the same kind. A name repeated in
    /// another group, or across income and expense, is a pair the person chose to keep.
    private func mergeDuplicateCategories(summary: inout TaxonomyRepairSummary) throws -> Bool {
        let categories = try allCategories()
        let buckets = Dictionary(grouping: categories) { category in
            CategoryScopeKey(
                groupID: category.group?.id,
                kind: category.kind,
                name: CategoryName.normalised(category.name)
            )
        }
        var changed = false

        for bucket in buckets.values where bucket.count > 1 {
            let survivor = chooseCategorySurvivor(bucket)

            for category in bucket where category.id != survivor.id {
                try mergeCategory(category, into: survivor, summary: &summary)
                changed = true
            }
        }

        return changed
    }

    private func chooseGroupSurvivor(_ groups: [CategoryGroup]) -> CategoryGroup {
        groups.sorted { lhs, rhs in
            let lhsHistory = (lhs.categories ?? []).filter(\.hasLedgerLines).count
            let rhsHistory = (rhs.categories ?? []).filter(\.hasLedgerLines).count
            if lhsHistory != rhsHistory {
                return lhsHistory > rhsHistory
            }

            let lhsCount = (lhs.categories ?? []).count
            let rhsCount = (rhs.categories ?? []).count
            if lhsCount != rhsCount {
                return lhsCount > rhsCount
            }

            if lhs.isArchived != rhs.isArchived {
                return !lhs.isArchived
            }

            if lhs.sortIndex != rhs.sortIndex {
                return lhs.sortIndex < rhs.sortIndex
            }

            return lhs.id.uuidString < rhs.id.uuidString
        }[0]
    }

    private func chooseCategorySurvivor(_ categories: [SpendingCategory]) -> SpendingCategory {
        categories.sorted { lhs, rhs in
            let lhsHistory = (lhs.transactionLines ?? []).count
            let rhsHistory = (rhs.transactionLines ?? []).count
            if lhsHistory != rhsHistory {
                return lhsHistory > rhsHistory
            }

            if lhs.isArchived != rhs.isArchived {
                return !lhs.isArchived
            }

            if lhs.sortIndex != rhs.sortIndex {
                return lhs.sortIndex < rhs.sortIndex
            }

            return lhs.id.uuidString < rhs.id.uuidString
        }[0]
    }

    private func mergedKeywords(_ lhs: String, _ rhs: String) -> String {
        var seen = Set<String>()
        var result: [String] = []

        for part in (lhs + "," + rhs).split(separator: ",") {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }

            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }

        return result.joined(separator: ", ")
    }

    /// Reorders siblings by rewriting their `sortIndex`, clamping at the ends.
    public func moveCategory(_ category: SpendingCategory, by offset: Int, within group: CategoryGroup) throws {
        var siblings = sorted(group.categories ?? [])
        guard let index = siblings.firstIndex(where: { $0.id == category.id }) else {
            return
        }

        let target = min(max(index + offset, 0), siblings.count - 1)
        if target != index {
            let moved = siblings.remove(at: index)
            siblings.insert(moved, at: target)
        }

        for (position, sibling) in siblings.enumerated() {
            sibling.sortIndex = position
        }

        try context.save()
        ManotiNotifications.postDataChanged()
    }

    private func siblings(in group: CategoryGroup?) throws -> [SpendingCategory] {
        guard let group else {
            return try context.fetch(FetchDescriptor<SpendingCategory>())
                .filter { $0.group == nil }
        }

        return group.categories ?? []
    }

    private func allCategories() throws -> [SpendingCategory] {
        try context.fetch(FetchDescriptor<SpendingCategory>())
    }

    /// Removes a category UUID from the JSON reference stores that do not use relationships.
    ///
    /// Merchant counts feed suggestion confidence, so a deleted category must not keep
    /// inflating the total. A split template that falls below two categories is dropped.
    private func pruneMerchantReferences(categoryID: UUID) throws {
        for memory in try context.fetch(FetchDescriptor<MerchantMemory>()) {
            var counts = memory.categoryCounts
            if counts.removeValue(forKey: categoryID) != nil {
                memory.categoryCounts = counts
            }

            if let template = memory.splitTemplate,
                template.lines.contains(where: { $0.categoryID == categoryID })
            {
                memory.splitTemplate = SplitTemplate(
                    lines: template.lines.filter { $0.categoryID != categoryID }
                )
            }
        }
    }

    /// A name is taken only inside one group and one kind. An income category and an expense
    /// category may share a name, and so may two groups.
    private func ensureUniqueName(
        _ name: String,
        kind: CategoryKind,
        group: CategoryGroup?,
        excluding category: SpendingCategory?
    ) throws {
        let clash = try allCategories().contains { candidate in
            candidate.id != category?.id
                && candidate.kind == kind
                && candidate.group?.id == group?.id
                && CategoryName.isSame(candidate.name, name)
        }

        guard !clash else {
            throw CategoryError.duplicateName
        }
    }

    private func ensureUniqueGroupName(_ name: String, among groups: [CategoryGroup], excluding group: CategoryGroup?)
        throws
    {
        guard
            !groups.contains(where: { candidate in
                candidate.id != group?.id
                    && candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        .localizedCaseInsensitiveCompare(name) == .orderedSame
            })
        else {
            throw CategoryError.duplicateGroupName
        }
    }

    private func sorted(_ categories: [SpendingCategory]) -> [SpendingCategory] {
        categories.sorted { lhs, rhs in
            if lhs.sortIndex != rhs.sortIndex {
                return lhs.sortIndex < rhs.sortIndex
            }

            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }
}
