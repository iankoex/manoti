//
//  CategoryPickerSheet.swift
//  EntryFormFeature
//

import AppModels
import AppServices
import CategoryFeature
import Modifiers
import SwiftUI

/// One group's categories after searching. The list is flat; the group is only a header.
struct CategoryPickerSection: Identifiable {
    let group: CategoryGroup
    let categories: [SpendingCategory]

    var id: UUID { group.id }
}

enum CategoryPickerFilter {
    /// A flat list of matching categories, still grouped under their group's name.
    ///
    /// A query matches a category name, or a group name (which keeps all of that group's
    /// categories). Groups with no matches disappear.
    static func sections(groups: [CategoryGroup], query: String, kind: CategoryKind? = nil) -> [CategoryPickerSection] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)

        return groups.compactMap { group in
            let groupMatches = !needle.isEmpty && group.name.localizedStandardContains(needle)
            let categories = group.visibleCategories.filter { category in
                (kind == nil || category.kind == kind)
                    && (needle.isEmpty || groupMatches || category.name.localizedStandardContains(needle))
            }

            guard !categories.isEmpty else {
                return nil
            }

            return CategoryPickerSection(group: group, categories: categories)
        }
    }
}

/// Searchable single-select category picker.
///
/// There is no drill-down: every category is one row in one list, separated by
/// non-interactive group headers. Choosing a category or “No category” writes the binding
/// and dismisses.
public struct CategoryPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppService.self) private var appService
    @Environment(CategoryService.self) private var categoryService

    private let currentCategory: SpendingCategory?
    private let categoryKind: CategoryKind
    private let onCategorySaved: (SpendingCategory) -> Void
    @Binding private var selectedCategoryID: UUID?

    @State private var groups: [CategoryGroup]
    @State private var search = ""
    @State private var editorTarget: CategoryPickerEditorTarget?

    public init(
        groups: [CategoryGroup],
        currentCategory: SpendingCategory?,
        categoryKind: CategoryKind = .expense,
        onCategorySaved: @escaping (SpendingCategory) -> Void = { _ in },
        selectedCategoryID: Binding<UUID?>
    ) {
        self.currentCategory = currentCategory
        self.categoryKind = categoryKind
        self.onCategorySaved = onCategorySaved
        _selectedCategoryID = selectedCategoryID
        _groups = State(initialValue: groups)
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Button(action: clear) {
                        HStack(spacing: 10) {
                            Image(systemName: "minus.circle")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 22)

                            Text("No category")

                            Spacer(minLength: 8)

                            if selectedCategoryID == nil {
                                checkmark
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        selectedCategoryID == nil ? "No category, selected" : "No category"
                    )
                }

                if let currentCategory, !listedCategoryIDs.contains(currentCategory.id) {
                    Section("Current") {
                        Button {
                            select(currentCategory)
                        } label: {
                            categoryRow(currentCategory)
                        }
                        .buttonStyle(.plain)
                    }
                }

                ForEach(sections) { section in
                    Section {
                        ForEach(section.categories) { category in
                            HStack(spacing: 8) {
                                Button {
                                    select(category)
                                } label: {
                                    categoryRow(category)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    editorTarget = CategoryPickerEditorTarget(category: category)
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 36, height: 36)
                                        .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edit \(category.name)")
                            }
                        }
                    } header: {
                        Label {
                            Text(section.group.name)
                        } icon: {
                            Image(systemName: section.group.symbolName)
                                .foregroundStyle(ManotiColor.forHex(section.group.colorHex))
                        }
                    }
                }

                if groups.isEmpty {
                    Section {
                        Text("No categories yet. Add a group, then add a category.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if sections.isEmpty, trimmedSearch.isEmpty {
                    Section {
                        Text("No categories yet. Add one from the Manage menu.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if sections.isEmpty {
                    Section {
                        Text("No categories match “\(trimmedSearch)”.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .modifier(CategorySearchModifier(search: $search))
            .navigationTitle("Category")
            .navigationBarTitleDisplayModeCategoryInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            editorTarget = CategoryPickerEditorTarget(category: nil)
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
                    categories: (try? categoryService.fetchAllGroups())?.flatMap(\.sortedCategories)
                        ?? groups.flatMap(\.sortedCategories),
                    displayCurrency: appService.displayCurrency,
                    lockedKind: target.category == nil ? categoryKind : nil
                ) { category in
                    onCategorySaved(category)
                    selectedCategoryID = category.id
                    dismiss()
                }
            }
            .onManotiDataChange { reloadGroups() }
        }
    }

    private func reloadGroups() {
        _ = try? categoryService.repairDuplicateTaxonomy()
        groups = (try? categoryService.fetchGroups()) ?? groups
    }

    private var sections: [CategoryPickerSection] {
        CategoryPickerFilter.sections(groups: groups, query: search, kind: categoryKind)
    }

    private var trimmedSearch: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var listedCategoryIDs: Set<UUID> {
        Set(sections.flatMap { $0.categories.map(\.id) })
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.tint)
    }

    private func categoryRow(_ category: SpendingCategory) -> some View {
        let isSelected = selectedCategoryID == category.id

        return HStack(spacing: 10) {
            Image(systemName: category.symbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ManotiColor.forHex(category.colorHex))
                .frame(width: 22)

            Text(category.name)

            Spacer(minLength: 8)

            if isSelected {
                checkmark
            }
        }
        .contentShape(.rect)
        .accessibilityLabel(isSelected ? "\(category.name), selected" : category.name)
    }

    private func select(_ category: SpendingCategory) {
        selectedCategoryID = category.id
        dismiss()
    }

    private func clear() {
        selectedCategoryID = nil
        dismiss()
    }
}

private struct CategoryPickerEditorTarget: Identifiable {
    let id = UUID()
    let category: SpendingCategory?
}

extension View {
    @ViewBuilder
    fileprivate func navigationBarTitleDisplayModeCategoryInline() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}

/// Keeps the search field in the navigation bar on iOS so it never floats over the last
/// rows. Other platforms use the standard searchable placement.
private struct CategorySearchModifier: ViewModifier {
    @Binding var search: String

    func body(content: Content) -> some View {
        #if os(iOS)
        content.searchable(
            text: $search,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search categories"
        )
        #else
        content.searchable(text: $search, prompt: "Search categories")
        #endif
    }
}
