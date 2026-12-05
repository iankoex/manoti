//
//  CategoryPickerFilterTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import EntryFormFeature

@MainActor
@Suite("Category picker filter")
struct CategoryPickerFilterTests {
    private func makeGroups() throws -> [CategoryGroup] {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)

        let food = CategoryGroup(
            name: "Food",
            symbolName: "fork.knife",
            colorHex: "#FF9500",
            sortIndex: 0
        )
        context.insert(food)

        let transport = CategoryGroup(
            name: "Transport",
            symbolName: "car",
            colorHex: "#2F80ED",
            sortIndex: 1
        )
        context.insert(transport)

        for (name, sortIndex, group) in [
            ("Lunch", 0, food),
            ("Groceries", 1, food),
            ("Fuel", 0, transport),
        ] {
            let category = SpendingCategory(
                name: name,
                symbolName: "circle",
                colorHex: "#FF9500",
                sortIndex: sortIndex
            )
            category.group = group
            context.insert(category)
        }

        try context.save()
        return [food, transport]
    }

    @Test("An empty query returns every group with all its categories")
    func emptyQuery() throws {
        let groups = try makeGroups()
        let sections = CategoryPickerFilter.sections(groups: groups, query: "")

        #expect(sections.count == 2)
        #expect(sections[0].group.name == "Food")
        #expect(sections[0].categories.map(\.name) == ["Lunch", "Groceries"])
        #expect(sections[1].group.name == "Transport")
        #expect(sections[1].categories.map(\.name) == ["Fuel"])
    }

    @Test("A category name narrows to that row")
    func categoryQuery() throws {
        let groups = try makeGroups()
        let sections = CategoryPickerFilter.sections(groups: groups, query: "lunch")

        #expect(sections.count == 1)
        #expect(sections[0].group.name == "Food")
        #expect(sections[0].categories.map(\.name) == ["Lunch"])
    }

    @Test("A group name keeps every category in that group")
    func groupQuery() throws {
        let groups = try makeGroups()
        let sections = CategoryPickerFilter.sections(groups: groups, query: "trans")

        #expect(sections.count == 1)
        #expect(sections[0].group.name == "Transport")
        #expect(sections[0].categories.map(\.name) == ["Fuel"])
    }

    @Test("A query with no match returns nothing")
    func noMatch() throws {
        let groups = try makeGroups()
        let sections = CategoryPickerFilter.sections(groups: groups, query: "pharmacy")

        #expect(sections.isEmpty)
    }

    @Test("Archived categories do not appear")
    func archivedExcluded() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        let group = CategoryGroup(name: "Food", symbolName: "fork.knife", colorHex: "#FF9500")
        context.insert(group)

        let visible = SpendingCategory(name: "Lunch", symbolName: "circle", colorHex: "#FF9500")
        visible.group = group
        context.insert(visible)

        let archived = SpendingCategory(name: "Old lunch", symbolName: "circle", colorHex: "#FF9500")
        archived.group = group
        archived.isArchived = true
        context.insert(archived)
        try context.save()

        let sections = CategoryPickerFilter.sections(groups: [group], query: "lunch")

        #expect(sections.count == 1)
        #expect(sections[0].categories.map(\.name) == ["Lunch"])
    }
}
