//
//  CategoryServiceTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("CategoryService")
struct CategoryServiceTests {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        try SeedService(context: context).seedIfNeeded()
        return context
    }

    private func makeGroup(_ name: String, in context: ModelContext) -> CategoryGroup {
        let group = CategoryGroup(name: name, symbolName: "square.grid.2x2", colorHex: "#8E8E93")
        context.insert(group)
        return group
    }

    @Test("A new category is an expense by default")
    func defaultKind() throws {
        _ = try makeContext()
        let category = SpendingCategory(name: "Test", symbolName: "circle", colorHex: "#FF9500")

        #expect(category.kind == .expense)
        #expect(!category.isIncome)
    }

    @Test("Kind is created, updated and filtered")
    func categoryKind() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let group = makeGroup("Kind test", in: context)

        let salary = try service.createCategory(
            name: "Test salary",
            symbolName: "banknote",
            colorHex: "#34C759",
            kind: .income,
            group: group
        )
        let lunch = try service.createCategory(
            name: "Test lunch",
            symbolName: "fork.knife",
            colorHex: "#FF9F0A",
            group: group
        )

        #expect(salary.kind == .income)
        #expect(lunch.kind == .expense)

        let income = try service.fetchCategories(kind: .income)
        let expense = try service.fetchCategories(kind: .expense)
        #expect(income.contains { $0.id == salary.id })
        #expect(!income.contains { $0.id == lunch.id })
        #expect(income.allSatisfy { $0.kind == .income })
        #expect(expense.contains { $0.id == lunch.id })
        #expect(!expense.contains { $0.id == salary.id })
        #expect(expense.allSatisfy { $0.kind == .expense })

        try service.update(
            lunch,
            name: lunch.name,
            symbolName: lunch.symbolName,
            colorHex: lunch.colorHex,
            isFixed: false,
            keywords: "",
            monthlyDefaultMinor: nil,
            group: group,
            isArchived: false,
            kind: .income
        )
        #expect(lunch.kind == .income)
    }

    @Test("Categories follow group order, then category order")
    func ordering() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)

        let names = try service.fetchCategories().map(\.name)

        #expect(names.count == 42)
        #expect(
            Array(names.prefix(12)) == [
                "Public transport", "Taxi", "Ride-hailing", "Fuel", "Parking",
                "Breakfast", "Lunch", "Dinner", "Takeout", "Groceries", "Coffee",
                "Household",
            ])
        #expect(names.last == "Uncategorised")
    }

    @Test("Archived categories and groups are excluded")
    func excludesArchived() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let groups = try service.fetchGroups()
        let food = try #require(groups.first { $0.name == "Food" })

        food.isArchived = true
        try context.save()

        let names = try service.fetchCategories().map(\.name)
        #expect(!names.contains("Lunch"))
        #expect(try service.fetchGroups().count == 11)
        #expect(try service.fetchCategories().count == 36)
    }

    @Test("Creating and updating a category round-trips every field")
    func createAndUpdate() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let food = try #require(try service.fetchAllGroups().first { $0.name == "Food" })

        let created = try service.createCategory(
            name: "  Snacks  ",
            symbolName: "carrot",
            colorHex: "#FF0000",
            isFixed: true,
            keywords: "  chips, crisps ",
            monthlyDefaultMinor: 150_000,
            group: food
        )

        #expect(created.name == "Snacks")
        #expect(created.symbolName == "carrot")
        #expect(created.colorHex == "FF0000")
        #expect(created.isFixed)
        #expect(created.keywords == "chips, crisps")
        #expect(created.monthlyDefaultMinor == 150_000)
        #expect(created.group?.id == food.id)
        #expect(created.sortIndex == 6)
        #expect(try service.fetchCategories().contains { $0.id == created.id })

        try service.update(
            created,
            name: "Snacks & treats",
            symbolName: "birthday.cake",
            colorHex: "#00FF00",
            isFixed: false,
            keywords: "  chips  ",
            monthlyDefaultMinor: nil,
            group: food,
            isArchived: false
        )

        #expect(created.name == "Snacks & treats")
        #expect(created.symbolName == "birthday.cake")
        #expect(created.colorHex == "00FF00")
        #expect(created.isFixed == false)
        #expect(created.keywords == "chips")
        #expect(created.monthlyDefaultMinor == nil)
        #expect(created.group?.id == food.id)
    }

    @Test("Category names are unique within a group and kind")
    func duplicateNames() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let groups = try service.fetchAllGroups()
        let food = try #require(groups.first { $0.name == "Food" })
        let transport = try #require(groups.first { $0.name == "Transport" })

        #expect(throws: CategoryError.duplicateName) {
            try service.createCategory(
                name: " lunch ",
                symbolName: "circle",
                colorHex: "#8E8E93",
                group: food
            )
        }

        let otherLunch = try service.createCategory(
            name: "Lunch",
            symbolName: "circle",
            colorHex: "#8E8E93",
            group: transport
        )
        #expect(otherLunch.group?.id == transport.id)

        let incomeLunch = try service.createCategory(
            name: "Lunch",
            symbolName: "circle",
            colorHex: "#8E8E93",
            kind: .income,
            group: food
        )
        #expect(incomeLunch.kind == .income)

        let lunches = try service.fetchCategories().filter { CategoryName.isSame($0.name, "Lunch") }
        #expect(lunches.count == 3)
    }

    @Test("Editing details without renaming is allowed when a legacy duplicate exists")
    func unchangedNameSkipsDuplicateCheck() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let groups = try service.fetchAllGroups()
        let food = try #require(groups.first { $0.name == "Food" })
        let transport = try #require(groups.first { $0.name == "Transport" })
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })

        let legacyDuplicate = SpendingCategory(
            name: "Lunch",
            symbolName: "circle",
            colorHex: "#8E8E93"
        )
        legacyDuplicate.group = transport
        context.insert(legacyDuplicate)
        try context.save()

        try service.update(
            lunch,
            name: "Lunch",
            symbolName: lunch.symbolName,
            colorHex: "#123456",
            isFixed: lunch.isFixed,
            keywords: lunch.keywords,
            monthlyDefaultMinor: lunch.monthlyDefaultMinor,
            group: food,
            isArchived: lunch.isArchived
        )

        #expect(lunch.colorHex == "123456")
    }

    @Test("Moving a category between groups changes its group and appends it")
    func moveCategoryBetweenGroups() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let groups = try service.fetchAllGroups()
        let utilities = try #require(groups.first { $0.name == "Utilities" })
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })

        try service.moveCategory(lunch, to: utilities)

        #expect(lunch.group?.id == utilities.id)
        #expect(utilities.sortedCategories.last?.id == lunch.id)
        #expect(try service.fetchCategories().first { $0.name == "Lunch" }?.group?.id == utilities.id)
    }

    @Test("Group names are unique across active and archived groups")
    func duplicateGroupNames() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let created = try service.createGroup(name: "Trips", symbolName: "airplane", colorHex: "#FF9500")

        #expect(throws: CategoryError.duplicateGroupName) {
            try service.createGroup(name: " trips ")
        }

        try service.updateGroup(created, name: "Travel", symbolName: "airplane", colorHex: "#FF9500", isArchived: true)
        #expect(throws: CategoryError.duplicateGroupName) {
            try service.createGroup(name: "TRAVEL")
        }

        try service.updateGroup(
            created, name: "Shared trip", symbolName: "airplane", colorHex: "#FF9500", isArchived: false)
        #expect(created.name == "Shared trip")
        #expect(!created.isArchived)
    }

    @Test("Empty names are rejected")
    func emptyName() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let food = try #require(try service.fetchAllGroups().first { $0.name == "Food" })

        #expect(throws: CategoryError.emptyName) {
            try service.createCategory(
                name: "   ",
                symbolName: "circle",
                colorHex: "#8E8E93",
                group: food
            )
        }
    }

    @Test("Archiving hides a category from active fetches and unarchiving restores it")
    func archiveAndUnarchive() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })

        try service.setArchived(lunch, true)

        #expect(lunch.isArchived)
        #expect(try service.fetchCategories().contains { $0.id == lunch.id } == false)
        #expect(try service.fetchAllGroups().flatMap(\.sortedCategories).contains { $0.id == lunch.id })

        try service.setArchived(lunch, false)

        #expect(lunch.isArchived == false)
        #expect(try service.fetchCategories().contains { $0.id == lunch.id })
    }

    @Test("An archived category with no ledger lines can be deleted")
    func deleteEmptyArchivedCategory() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })
        let id = lunch.id

        try service.setArchived(lunch, true)
        try service.deleteCategory(lunch)

        #expect(try service.fetchAllGroups().flatMap(\.sortedCategories).contains { $0.id == id } == false)
    }

    @Test("An active category must be archived before it can be deleted")
    func deleteRequiresArchive() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })

        #expect(throws: CategoryError.categoryNotArchived) {
            try service.deleteCategory(lunch)
        }
    }

    @Test("A soft-deleted entry still blocks category deletion")
    func softDeletedEntryBlocksDeletion() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })

        let entry = LedgerEntry(kind: .expense, amountMinor: 1_000)
        entry.isSoftDeleted = true
        context.insert(entry)
        let line = LedgerEntryLine(amountMinor: 1_000, category: lunch)
        line.entry = entry
        context.insert(line)
        try service.setArchived(lunch, true)
        try context.save()

        #expect(throws: CategoryError.categoryHasLedgerLines) {
            try service.deleteCategory(lunch)
        }
    }

    @Test("Deleting one of two same-named groups leaves the other")
    func deleteOnlySelectedSameNamedGroup() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let first = makeGroup("Duplicate", in: context)
        let second = makeGroup("Duplicate", in: context)
        let firstID = first.id
        let secondID = second.id

        try service.deleteGroup(first)

        let remaining = try service.fetchAllGroups().filter { $0.name == "Duplicate" }
        #expect(remaining.count == 1)
        #expect(remaining.first?.id == secondID)
        #expect(!remaining.contains { $0.id == firstID })
    }

    @Test("Moving into a group that already has the name and kind is rejected")
    func moveRejectsLegacyDuplicate() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let groups = try service.fetchAllGroups()
        let food = try #require(groups.first { $0.name == "Food" })
        let transport = try #require(groups.first { $0.name == "Transport" })
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })

        let legacy = SpendingCategory(name: "Lunch", symbolName: "circle", colorHex: "#8E8E93")
        legacy.group = transport
        context.insert(legacy)
        try context.save()

        #expect(throws: CategoryError.duplicateName) {
            try service.moveCategory(lunch, to: transport)
        }
        #expect(lunch.group?.id == food.id)
    }

    @Test("Moving into a group allows the name when the kind differs")
    func moveAllowsOtherKind() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let groups = try service.fetchAllGroups()
        let transport = try #require(groups.first { $0.name == "Transport" })
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })

        _ = try service.createCategory(
            name: "Lunch",
            symbolName: "banknote",
            colorHex: "#34C759",
            kind: .income,
            group: transport
        )

        try service.moveCategory(lunch, to: transport)

        #expect(lunch.group?.id == transport.id)
    }

    @Test("An archived category keeps its name reserved inside its group")
    func archivedNameStaysReserved() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let groups = try service.fetchAllGroups()
        let food = try #require(groups.first { $0.name == "Food" })
        let transport = try #require(groups.first { $0.name == "Transport" })
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })

        try service.setArchived(lunch, true)

        #expect(throws: CategoryError.duplicateName) {
            try service.createCategory(
                name: " lunch ",
                symbolName: "circle",
                colorHex: "#8E8E93",
                group: food
            )
        }

        let reusable = try service.createCategory(
            name: "Lunch",
            symbolName: "circle",
            colorHex: "#8E8E93",
            group: transport
        )
        #expect(reusable.group?.id == transport.id)
    }

    @Test("A category with ledger history cannot be deleted")
    func deleteCategoryWithHistory() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })
        let id = lunch.id

        try service.setArchived(lunch, true)
        let line = LedgerEntryLine(amountMinor: 1000, category: lunch)
        context.insert(line)
        try context.save()

        #expect(throws: CategoryError.categoryHasLedgerLines) {
            try service.deleteCategory(lunch)
        }
        #expect(try service.fetchAllGroups().flatMap(\.sortedCategories).contains { $0.id == id })
    }

    @Test("Deleting a category prunes merchant counts and split templates")
    func deleteCategoryPrunesMerchantMemory() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let lunch = try #require(try service.fetchCategories().first { $0.name == "Lunch" })
        let dinner = try #require(try service.fetchCategories().first { $0.name == "Dinner" })
        let lunchID = lunch.id
        let dinnerID = dinner.id

        let memory = MerchantMemory(merchantKey: "cafe", displayName: "Cafe")
        memory.category = lunch
        memory.categoryCounts = [lunchID: 3, dinnerID: 1]
        memory.splitTemplate = SplitTemplate(
            lines: [
                SplitTemplateLine(categoryID: lunchID, weightBasisPoints: 6000),
                SplitTemplateLine(categoryID: dinnerID, weightBasisPoints: 4000),
            ]
        )
        context.insert(memory)
        try service.setArchived(lunch, true)
        try context.save()

        try service.deleteCategory(lunch)

        #expect(memory.categoryCounts[lunchID] == nil)
        #expect(memory.categoryCounts[dinnerID] == 1)
        #expect(memory.splitTemplate == nil)
    }

    @Test("A user-created group without ledger history deletes with its categories")
    func deleteEmptyGroup() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let group = makeGroup("Trips", in: context)
        let category = try service.createCategory(
            name: "Flights",
            symbolName: "airplane",
            colorHex: "#FF9500",
            group: group
        )
        let groupID = group.id
        let categoryID = category.id

        try service.deleteGroup(group)

        #expect(try service.fetchAllGroups().contains { $0.id == groupID } == false)
        #expect(try service.fetchAllGroups().flatMap(\.sortedCategories).contains { $0.id == categoryID } == false)
    }

    @Test("A group with ledger history cannot be deleted")
    func deleteGroupWithHistory() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let group = makeGroup("Trips", in: context)
        let category = try service.createCategory(
            name: "Flights",
            symbolName: "airplane",
            colorHex: "#FF9500",
            group: group
        )
        let groupID = group.id

        let line = LedgerEntryLine(amountMinor: 1000, category: category)
        context.insert(line)
        try context.save()

        #expect(throws: CategoryError.groupHasLedgerLines(["Flights"])) {
            try service.deleteGroup(group)
        }
        #expect(try service.fetchAllGroups().contains { $0.id == groupID })
    }

    @Test("A built-in group cannot be deleted")
    func deleteBuiltInGroup() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let food = try #require(try service.fetchAllGroups().first { $0.name == "Food" })

        #expect(throws: CategoryError.builtInGroup) {
            try service.deleteGroup(food)
        }
    }

    @Test("Moving by an offset reorders siblings and clamps at both ends")
    func reorderClamps() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let group = makeGroup("Reorder", in: context)

        let first = try service.createCategory(
            name: "A", symbolName: "circle", colorHex: "#8E8E93", group: group)
        let second = try service.createCategory(
            name: "B", symbolName: "circle", colorHex: "#8E8E93", group: group)
        let third = try service.createCategory(
            name: "C", symbolName: "circle", colorHex: "#8E8E93", group: group)

        #expect(group.sortedCategories.map(\.name) == ["A", "B", "C"])

        try service.moveCategory(first, by: 1, within: group)
        #expect(group.sortedCategories.map(\.name) == ["B", "A", "C"])
        #expect(group.sortedCategories.map(\.sortIndex) == [0, 1, 2])

        try service.moveCategory(first, by: -10, within: group)
        #expect(group.sortedCategories.map(\.name) == ["A", "B", "C"])
        #expect(group.sortedCategories.map(\.sortIndex) == [0, 1, 2])

        try service.moveCategory(third, by: 50, within: group)
        #expect(group.sortedCategories.map(\.name) == ["A", "B", "C"])

        try service.moveCategory(second, by: -1, within: group)
        #expect(group.sortedCategories.map(\.name) == ["B", "A", "C"])
    }

    @Test("Duplicate seeded groups merge without losing ledger history")
    func repairDuplicateGroups() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let dinner = try #require(try service.fetchCategories().first { $0.name == "Dinner" })

        let duplicateGroup = CategoryGroup(name: "Food", symbolName: "fork.knife", colorHex: "#FF9F0A")
        duplicateGroup.seedKey = "food"
        context.insert(duplicateGroup)

        let duplicateLunch = SpendingCategory(
            name: "Lunch",
            symbolName: "takeoutbag.and.cup.and.straw",
            colorHex: "#FF9F0A"
        )
        duplicateLunch.group = duplicateGroup
        context.insert(duplicateLunch)

        let line = LedgerEntryLine(amountMinor: 1200, category: duplicateLunch)
        context.insert(line)

        let memory = MerchantMemory(merchantKey: "cafe", displayName: "Cafe")
        memory.category = duplicateLunch
        memory.categoryCounts = [duplicateLunch.id: 2]
        memory.splitTemplate = SplitTemplate(
            lines: [
                SplitTemplateLine(categoryID: duplicateLunch.id, weightBasisPoints: 5000),
                SplitTemplateLine(categoryID: dinner.id, weightBasisPoints: 5000),
            ]
        )
        context.insert(memory)

        let period = BudgetPeriod(
            kind: .month,
            startDate: Date(timeIntervalSince1970: 1_800_000_000),
            endDate: Date(timeIntervalSince1970: 1_802_592_000)
        )
        context.insert(period)
        let envelope = Envelope(period: period, category: duplicateLunch, limitMinor: 10_000, currencyCode: "KES")
        context.insert(envelope)
        let alert = BudgetAlert(envelope: envelope, thresholdPercent: 80)
        context.insert(alert)

        let rule = SmartRule(name: "Cafe rule", priority: 0, conditions: SmartRuleConditions())
        rule.targetCategory = duplicateLunch
        context.insert(rule)

        let fund = SinkingFund(name: "Cafe trip", category: duplicateLunch)
        context.insert(fund)

        let outcome = SuggestionOutcome(
            merchantKey: "cafe",
            merchantDisplayName: "Cafe",
            outcome: .accepted,
            origin: .explicit,
            transactionKind: .expense,
            source: .manual,
            currencyCode: "KES"
        )
        outcome.chosenCategoryID = duplicateLunch.id
        context.insert(outcome)

        try context.save()

        let summary = try service.repairDuplicateTaxonomy()

        #expect(summary.mergedGroupCount == 1)
        #expect(summary.mergedCategoryCount == 1)
        #expect(try service.fetchAllGroups().filter { $0.name == "Food" }.count == 1)

        let survivingLunch = try #require(
            try service.fetchCategories().first { $0.name == "Lunch" }
        )
        #expect(try service.fetchCategories().filter { $0.name == "Lunch" }.count == 1)
        #expect(line.category?.id == survivingLunch.id)
        #expect(memory.category?.id == survivingLunch.id)
        #expect(memory.categoryCounts[survivingLunch.id] == 2)
        #expect(memory.splitTemplate?.lines.contains { $0.categoryID == survivingLunch.id } == true)
        #expect(
            memory.splitTemplate?.lines.allSatisfy {
                $0.categoryID == survivingLunch.id || $0.categoryID == dinner.id
            } == true
        )
        #expect(envelope.category?.id == survivingLunch.id)
        #expect(alert.envelope?.id == envelope.id)
        #expect(rule.targetCategory?.id == survivingLunch.id)
        #expect(fund.category?.id == survivingLunch.id)
        #expect(outcome.chosenCategoryID == survivingLunch.id)
    }

    @Test("The duplicate repair is idempotent")
    func repairIsIdempotent() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        _ = try service.repairDuplicateTaxonomy()

        let summary = try service.repairDuplicateTaxonomy()

        #expect(summary.mergedGroupCount == 0)
        #expect(summary.mergedCategoryCount == 0)
        #expect(!summary.didChange)
    }

    @Test("The same name in two groups is left alone")
    func repairKeepsCrossGroupNames() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let transport = try #require(try service.fetchAllGroups().first { $0.name == "Transport" })

        let duplicateLunch = SpendingCategory(name: " lunch ", symbolName: "circle", colorHex: "#8E8E93")
        duplicateLunch.group = transport
        context.insert(duplicateLunch)
        try context.save()

        let summary = try service.repairDuplicateTaxonomy()

        let lunches = try service.fetchCategories().filter { CategoryName.isSame($0.name, "Lunch") }
        #expect(lunches.count == 2)
        #expect(summary.mergedCategoryCount == 0)
    }

    @Test("The same name across kinds is left alone")
    func repairKeepsCrossKindNames() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let groups = try service.fetchAllGroups()
        let food = try #require(groups.first { $0.name == "Food" })
        let income = try #require(groups.first { $0.name == "Income" })

        let expense = SpendingCategory(name: "Bonus", symbolName: "gift", colorHex: "#FF9500")
        expense.group = food
        context.insert(expense)
        let incomeCategory = SpendingCategory(
            name: "Bonus",
            symbolName: "banknote",
            colorHex: "#34C759",
            kind: .income
        )
        incomeCategory.group = income
        context.insert(incomeCategory)
        try context.save()

        _ = try service.repairDuplicateTaxonomy()

        let bonuses = try service.fetchAllGroups().flatMap(\.sortedCategories)
            .filter { CategoryName.isSame($0.name, "Bonus") }
        #expect(bonuses.count == 2)
        #expect(Set(bonuses.map(\.kind)) == Set([CategoryKind.expense, CategoryKind.income]))
    }

    @Test("The same name and kind in one group still merges")
    func repairMergesWithinScope() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let food = try #require(try service.fetchAllGroups().first { $0.name == "Food" })

        let duplicate = SpendingCategory(name: " lunch ", symbolName: "circle", colorHex: "#8E8E93")
        duplicate.group = food
        context.insert(duplicate)
        try context.save()

        let summary = try service.repairDuplicateTaxonomy()

        let lunches = try service.fetchCategories().filter { CategoryName.isSame($0.name, "Lunch") }
        #expect(lunches.count == 1)
        #expect(summary.mergedCategoryCount == 1)
    }

    @Test("fetchAllGroups includes archived groups and sorts groups and categories")
    func fetchAllGroupsIncludesArchived() throws {
        let context = try makeContext()
        let service = CategoryService(context: context)
        let food = try #require(try service.fetchAllGroups().first { $0.name == "Food" })

        food.isArchived = true
        try context.save()

        #expect(try service.fetchGroups().count == 11)

        let all = try service.fetchAllGroups()
        #expect(all.count == 12)
        #expect(all.map(\.sortIndex) == all.map(\.sortIndex).sorted())
        #expect(all.contains { $0.id == food.id && $0.isArchived })

        let archivedFood = try #require(all.first { $0.id == food.id })
        #expect(
            archivedFood.sortedCategories.map(\.sortIndex) == archivedFood.sortedCategories.map(\.sortIndex).sorted())
        #expect(archivedFood.sortedCategories.first?.name == "Breakfast")
    }
}
