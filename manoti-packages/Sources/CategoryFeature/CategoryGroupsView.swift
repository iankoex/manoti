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
        .onManotiDataChange { reload() }
        .task { reload() }
    }

    private func reload() {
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
