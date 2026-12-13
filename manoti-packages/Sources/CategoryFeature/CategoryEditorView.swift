//
//  CategoryEditorView.swift
//  CategoryFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

/// Sheet for adding or editing one spending category.
///
/// Shared by Settings and the entry form's category picker so both offer the same fields,
/// grouping and appearance controls.
public struct CategoryEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CategoryService.self) private var categoryService

    @Bindable private var state: CategoryEditorState
    @State private var errorMessage: String?

    /// A category's type is chosen when it is created. The picker also locks the type to
    /// the entry it is filing, so a category can never be created for the wrong direction.
    private let kindIsLocked: Bool

    /// Fixed status is chosen when a category is created and preserved afterwards.
    private let fixedIsLocked: Bool

    private let onSave: ((SpendingCategory) -> Void)?

    public init(
        category: SpendingCategory?,
        groups: [CategoryGroup],
        categories: [SpendingCategory],
        displayCurrency: Currency,
        lockedKind: CategoryKind? = nil,
        onSave: ((SpendingCategory) -> Void)? = nil
    ) {
        self.kindIsLocked = category != nil || lockedKind != nil
        self.fixedIsLocked = category != nil
        self.onSave = onSave
        _state = Bindable(
            CategoryEditorState(
                category: category,
                groups: groups,
                categories: categories,
                displayCurrency: displayCurrency,
                initialKind: lockedKind ?? .expense
            )
        )
    }

    public var body: some View {
        NavigationStack {
            Form {
                detailsSection
                appearanceSection
                budgetSection
                if !state.isNew {
                    archiveSection
                }
            }
            .navigationTitle(state.isNew ? "New category" : "Edit category")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .buttonStyle(.glassProminent)
                        .disabled(!state.canSave)
                }
            }
            .alert(
                "Could not save",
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

    private var detailsSection: some View {
        Section {
            TextField("Name", text: $state.name)

            if state.groups.isEmpty {
                Text("No groups available. Add a group before creating a category.")
                    .foregroundStyle(.secondary)
            } else {
                Picker("Group", selection: $state.groupID) {
                    ForEach(state.groups) { group in
                        Label {
                            Text(group.name)
                        } icon: {
                            Image(systemName: group.symbolName)
                                .foregroundStyle(ManotiColor.forHex(group.colorHex))
                        }
                        .tag(Optional(group.id))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Use for")
                    .font(.subheadline)

                Picker("Use for", selection: $state.kind) {
                    ForEach(CategoryKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Use for")
                .disabled(kindIsLocked)
            }
        } footer: {
            VStack(alignment: .leading, spacing: ManotiSpacing.small) {
                if let message = state.validationMessage,
                    !state.name.isEmpty || !state.monthlyDefaultText.isEmpty
                {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Text("A category name must be unique across all groups.")

                if kindIsLocked, state.isNew {
                    Text("Type matches the entry you're filing.")
                } else if kindIsLocked, !state.isNew {
                    Text("Type is set when a category is created and can't be changed.")
                }
            }
        }
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            ManotiAppearancePicker(
                colorHex: $state.colorHex,
                symbolName: $state.symbolName,
                colours: ManotiPalette.categoryColours,
                symbols: ManotiPalette.categorySymbols
            )
        }
    }

    private var budgetSection: some View {
        Section {
            Toggle(fixedLabel, isOn: $state.isFixed)
                .disabled(fixedIsLocked)

            LabeledContent("Monthly default") {
                HStack(spacing: ManotiSpacing.small) {
                    Text(state.displayCurrency.code)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    TextField("0.00", text: $state.monthlyDefaultText)
                        .decimalKeyboard()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                }
            }

            TextField("Keywords", text: $state.keywords)
        } footer: {
            VStack(alignment: .leading, spacing: ManotiSpacing.small) {
                Text(
                    "The monthly default is optional. Keywords are separated by commas and matched case-insensitively when suggesting a category."
                )

                if fixedIsLocked {
                    Text("Fixed status is set when a category is created and can't be changed.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var archiveSection: some View {
        Section {
            Toggle("Archived", isOn: $state.isArchived)
        } footer: {
            Text("Archived categories keep their history but are hidden from pickers and suggestions.")
        }
    }

    private var fixedLabel: String {
        state.kind == .income ? "Fixed income" : "Fixed expense"
    }

    private func save() {
        do {
            let saved = try state.save(using: categoryService)
            onSave?(saved)
            dismiss()
        } catch CategoryEditorState.ValidationError.invalid {
            errorMessage = state.validationMessage ?? "Check the category details and try again."
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
