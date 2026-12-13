//
//  CategoryGroupsView.swift
//  CategoryFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

/// Group list pushed from Settings and from the category picker.
public struct CategoryGroupsView: View {
    @Environment(CategoryService.self) private var categoryService
    @State private var groups: [CategoryGroup] = []
    @State private var target: GroupEditorTarget?
    @State private var pendingDeletion: CategoryGroup?
    @State private var errorMessage: String?

    public init() {}

    public var body: some View {
        List {
            ForEach(groups) { group in
                Button {
                    target = GroupEditorTarget(group: group)
                } label: {
                    HStack {
                        Label {
                            Text(group.name)
                        } icon: {
                            Image(systemName: group.symbolName)
                                .foregroundStyle(ManotiColor.forHex(group.colorHex))
                        }
                        Spacer()
                        if group.isArchived {
                            Text("Archived")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if group.seedKey.isEmpty {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDeletion = group
                        }
                    }
                }
                .contextMenu {
                    if group.seedKey.isEmpty {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            pendingDeletion = group
                        }
                    }
                }
            }
        }
        .navigationTitle("Category groups")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    target = GroupEditorTarget(group: nil)
                } label: {
                    Label("Add group", systemImage: "plus")
                }
            }
        }
        .sheet(item: $target) { value in
            CategoryGroupEditorView(group: value.group, groups: groups)
        }
        .confirmationDialog(
            "Delete group?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { group in
            Button("Delete", role: .destructive) {
                delete(group)
            }
            .disabled(!categoryService.deletionPreview(for: group).canDelete)

            Button("Cancel", role: .cancel) {}
        } message: { group in
            Text("Delete \(group.name)? \(deletionMessage(for: group))")
        }
        .alert(
            "Could not delete group",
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
        .task { reload() }
    }

    private func delete(_ group: CategoryGroup) {
        do {
            try categoryService.deleteGroup(group)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deletionMessage(for group: CategoryGroup) -> String {
        let preview = categoryService.deletionPreview(for: group)

        if !preview.blockingCategoryNames.isEmpty {
            return "Move or keep these categories before deleting the group: \(preview.blockingCategoryNames.joined(separator: ", "))."
        }

        var parts: [String] = []
        if preview.categoryCount == 0 {
            parts.append("This group has no categories.")
        } else if preview.categoryCount == 1 {
            parts.append("Its 1 category has no transactions and will be deleted too.")
        } else {
            parts.append("Its \(preview.categoryCount) categories have no transactions and will be deleted too.")
        }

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

private struct GroupEditorTarget: Identifiable {
    let id = UUID()
    let group: CategoryGroup?
}

private struct CategoryGroupEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CategoryService.self) private var categoryService

    private let group: CategoryGroup?
    private let groups: [CategoryGroup]
    @State private var name: String
    @State private var symbolName: String
    @State private var colorHex: String
    @State private var isArchived: Bool
    @State private var errorMessage: String?

    init(group: CategoryGroup?, groups: [CategoryGroup]) {
        self.group = group
        self.groups = groups
        _name = State(initialValue: group?.name ?? "")
        _symbolName = State(initialValue: group?.symbolName ?? "square.grid.2x2")
        _colorHex = State(initialValue: group?.colorHex ?? "#8E8E93")
        _isArchived = State(initialValue: group?.isArchived ?? false)
    }

    private var canSave: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && !groups.contains {
                $0.id != group?.id
                    && $0.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        .localizedCaseInsensitiveCompare(trimmed) == .orderedSame
            }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    ManotiAppearancePicker(
                        colorHex: $colorHex,
                        symbolName: $symbolName,
                        colours: ManotiPalette.categoryColours,
                        symbols: ManotiPalette.categorySymbols
                    )
                    if group != nil {
                        Toggle("Archived", isOn: $isArchived)
                    }
                } footer: {
                    Text("Group names must be unique. Choose a colour and symbol to recognise this group.")
                }
                if !name.isEmpty && !canSave {
                    Text("A group with that name already exists.")
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle(group == nil ? "New group" : "Edit group")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
            .alert(
                "Could not save group",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private func save() {
        do {
            if let group {
                try categoryService.updateGroup(
                    group, name: name, symbolName: symbolName, colorHex: colorHex, isArchived: isArchived)
            } else {
                _ = try categoryService.createGroup(name: name, symbolName: symbolName, colorHex: colorHex)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
