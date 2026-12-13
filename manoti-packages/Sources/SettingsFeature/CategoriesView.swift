//
//  CategoriesView.swift
//  SettingsFeature
//

import AppModels
import AppServices
import CategoryFeature
import Modifiers
import SwiftUI

/// Grouped category list pushed from Settings.
struct CategoriesView: View {
    @Environment(AppService.self) private var appService
    @Environment(CategoryService.self) private var categoryService

    @State private var groups: [CategoryGroup] = []
    @State private var editorTarget: CategoryEditorTarget?
    @State private var moveTarget: CategoryMoveTarget?
    @State private var pendingDeletion: SpendingCategory?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if !hasAnyCategory {
                emptyState
            } else {
                ForEach(visibleGroups) { group in
                    groupSection(for: group)
                }

                if !archivedCategories.isEmpty {
                    archivedSection
                }
            }
        }
        .navigationTitle("Categories")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        editorTarget = CategoryEditorTarget(category: nil)
                    } label: {
                        Label("Add category", systemImage: "plus")
                    }
                    NavigationLink {
                        CategoryGroupsView()
                    } label: {
                        Label("Edit groups", systemImage: "square.grid.2x2")
                    }
                } label: {
                    Label("Manage categories", systemImage: "slider.horizontal.3")
                }
            }
        }
        .sheet(item: $editorTarget) { target in
            CategoryEditorView(
                category: target.category,
                groups: groups.filter { !$0.isArchived || $0.id == target.category?.group?.id },
                categories: groups.flatMap(\.sortedCategories),
                displayCurrency: appService.displayCurrency
            )
        }
        .sheet(item: $moveTarget) { target in
            MoveCategorySheet(
                category: target.category,
                groups: groups.filter { !$0.isArchived }
            )
        }
        .confirmationDialog(
            "Delete category?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { category in
            Button("Delete", role: .destructive) {
                delete(category)
            }
            Button("Cancel", role: .cancel) {}
        } message: { category in
            Text("Delete \(category.name)? \(deletionMessage(for: category))")
        }
        .alert(
            "Could not update category",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onManotiDataChange { reload() }
    }

    private var visibleGroups: [CategoryGroup] {
        groups.filter { !$0.isArchived && !$0.visibleCategories.isEmpty }
    }

    private var archivedCategories: [SpendingCategory] {
        groups.flatMap { group in
            group.sortedCategories.filter { $0.isArchived || group.isArchived }
        }
    }

    private var hasAnyCategory: Bool {
        groups.contains { !$0.sortedCategories.isEmpty }
    }

    private func groupSection(for group: CategoryGroup) -> some View {
        Section {
            ForEach(group.visibleCategories) { category in
                categoryRow(category)
            }
        } header: {
            Label {
                Text(group.name)
            } icon: {
                Image(systemName: group.symbolName)
                    .foregroundStyle(ManotiColor.forHex(group.colorHex))
            }
        }
    }

    private var archivedSection: some View {
        Section {
            ForEach(archivedCategories) { category in
                categoryRow(category)
            }
        } header: {
            Text("Archived")
        } footer: {
            Text(
                "Archived categories with no transactions can be deleted. Categories with transactions stay archived so their history is kept."
            )
        }
    }

    private func categoryRow(_ category: SpendingCategory) -> some View {
        Button {
            editorTarget = CategoryEditorTarget(category: category)
        } label: {
            CategoryRow(category: category, displayCurrency: appService.displayCurrency)
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if category.isArchived {
                Button("Unarchive", systemImage: "tray.and.arrow.up") {
                    setArchived(category, false)
                }

                if !category.hasLedgerLines {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        pendingDeletion = category
                    }
                }
            } else if category.group?.isArchived != true {
                Button("Archive", systemImage: "archivebox", role: .destructive) {
                    setArchived(category, true)
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            if !category.isArchived, category.group?.isArchived != true {
                Button("Move", systemImage: "folder") {
                    moveTarget = CategoryMoveTarget(category: category)
                }
                .tint(.blue)
            }
        }
    }

    private var emptyState: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label("No categories yet", systemImage: "square.grid.2x2")
                    .font(.headline)

                Text(
                    "Categories group spending and power budgets, insights and message suggestions."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)

                Button {
                    editorTarget = CategoryEditorTarget(category: nil)
                } label: {
                    Label("Add a category", systemImage: "plus")
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 8)
        }
    }

    private func setArchived(_ category: SpendingCategory, _ archived: Bool) {
        do {
            try categoryService.setArchived(category, archived)
            reload()
        } catch {
            errorMessage = "The category could not be updated."
        }
    }

    private func delete(_ category: SpendingCategory) {
        do {
            try categoryService.deleteCategory(category)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deletionMessage(for category: SpendingCategory) -> String {
        let preview = categoryService.deletionPreview(for: category)
        var parts = ["This cannot be undone."]
        var detached: [String] = []

        if preview.detachedEnvelopeCount > 0 {
            detached.append("\(preview.detachedEnvelopeCount) budget envelope(s)")
        }
        if preview.detachedFundCount > 0 {
            detached.append("\(preview.detachedFundCount) sinking fund(s)")
        }
        if preview.detachedRuleCount > 0 {
            detached.append("\(preview.detachedRuleCount) rule(s)")
        }
        if preview.detachedMemoryCount > 0 {
            detached.append("\(preview.detachedMemoryCount) merchant memory record(s)")
        }

        if !detached.isEmpty {
            parts.append("\(detached.joined(separator: ", ")) will no longer have a category.")
        }

        return parts.joined(separator: " ")
    }

    private func reload() {
        _ = try? categoryService.repairDuplicateTaxonomy()
        groups = (try? categoryService.fetchAllGroups()) ?? []
    }
}

private struct CategoryRow: View {
    let category: SpendingCategory
    let displayCurrency: Currency

    @Environment(\.manotiAmountsHidden) private var amountsHidden

    var body: some View {
        let tint = ManotiColor.forHex(category.colorHex)

        HStack(spacing: ManotiSpacing.medium) {
            Image(systemName: category.symbolName)
                .font(.body)
                .foregroundStyle(tint)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(category.name)

                    if category.isFixed {
                        fixedBadge(tint: tint)
                    }
                }

                if let monthlyDefaultMinor = category.monthlyDefaultMinor, !amountsHidden {
                    MaskedAmountText(
                        Money(minorUnits: monthlyDefaultMinor, currency: displayCurrency),
                        style: .caption,
                        colour: .secondary
                    )
                }

                if category.group?.isArchived == true, !category.isArchived {
                    Text("Group archived")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func fixedBadge(tint: Color) -> some View {
        Text("Fixed")
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(0.12), in: .capsule)
    }
}

private struct CategoryEditorTarget: Identifiable {
    let id = UUID()
    let category: SpendingCategory?
}

private struct CategoryMoveTarget: Identifiable {
    let id = UUID()
    let category: SpendingCategory
}
