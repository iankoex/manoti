//
//  WorkspaceExpenseEditorView.swift
//  SharingFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

/// Identifies either the "new expense" form or an existing expense to edit.
struct WorkspaceExpenseEditorTarget: Identifiable {
    let id: UUID
    let expense: SharedExpense?

    static func create() -> WorkspaceExpenseEditorTarget {
        WorkspaceExpenseEditorTarget(id: UUID(), expense: nil)
    }

    static func edit(_ expense: SharedExpense) -> WorkspaceExpenseEditorTarget {
        WorkspaceExpenseEditorTarget(id: expense.id, expense: expense)
    }
}

/// Adds or edits one expense inside a workspace. It never reads or writes the personal
/// ledger; only workspace fields are stored.
struct WorkspaceExpenseEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceService.self) private var workspaceService
    @Environment(WorkspaceIdentityStore.self) private var identity

    private let workspace: Workspace
    private let expense: SharedExpense?

    @State private var draft: WorkspaceExpenseDraft
    @State private var tags: [WorkspaceTag] = []
    @State private var isConfirmingDelete = false
    @State private var errorMessage: String?

    init(workspace: Workspace, expense: SharedExpense?) {
        self.workspace = workspace
        self.expense = expense

        let currency = CurrencyCatalog.currency(for: workspace.currencyCode)
        _draft = State(
            initialValue: expense.map {
                WorkspaceExpenseDraft(expense: $0, currency: currency)
            } ?? WorkspaceExpenseDraft(currency: currency)
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                expenseSection
                payerSection
                statusSection
                if expense != nil {
                    deleteSection
                }
            }
            .navigationTitle(expense == nil ? "New shared expense" : "Edit shared expense")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .buttonStyle(.glassProminent)
                        .disabled(!draft.canSave || !canEdit)
                }
            }
            .alert(
                "Could not save expense",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .confirmationDialog(
                "Remove this expense?",
                isPresented: $isConfirmingDelete,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive, action: deleteExpense)
            } message: {
                Text("It will be hidden from totals but kept so it can be recovered.")
            }
            .task { reloadTags() }
        }
    }

    private var expenseSection: some View {
        Section {
            LabeledContent("Amount") {
                HStack(spacing: ManotiSpacing.small) {
                    Text(workspace.currencyCode)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    TextField("0.00", text: $draft.amountText)
                        .decimalKeyboard()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                }
            }

            TextField("Paid to", text: $draft.payee)

            DatePicker("Date", selection: $draft.occurredAt, displayedComponents: .date)

            Picker("Tag", selection: $draft.tagID) {
                Text("No tag").tag(Optional<UUID>.none)
                ForEach(tags, id: \.id) { tag in
                    Text(tag.name).tag(Optional(tag.id))
                }
            }

            TextField("Note (optional)", text: $draft.note, axis: .vertical)
                .lineLimit(1...3)
        } header: {
            Text("Expense")
        } footer: {
            if let message = draft.validationMessage {
                Text(message)
                    .foregroundStyle(.red)
            } else {
                Text("Only these fields are stored in the workspace. Your personal ledger is not changed.")
            }
        }
    }

    private var payerSection: some View {
        Section {
            LabeledContent("Paid by", value: identity.resolvedDisplayName)

            if let expense, !expense.createdByDisplayName.isEmpty {
                LabeledContent("Added by", value: expense.createdByDisplayName)
            }
        } footer: {
            Text("Attribution stays with the local identity until iCloud sharing is connected.")
        }
    }

    private var statusSection: some View {
        Section("Status") {
            Picker("Status", selection: $draft.status) {
                ForEach(selectableStatuses) { status in
                    Text(status.displayName).tag(status)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Status")
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Remove expense", systemImage: "trash", role: .destructive) {
                isConfirmingDelete = true
            }
            .disabled(!canEdit)
        } footer: {
            Text("Removed expenses stay recoverable and stop counting toward totals.")
        }
    }

    private var selectableStatuses: [WorkspaceExpenseStatus] {
        [.confirmed, .pending, .corrected]
    }

    private var canEdit: Bool {
        let policy = WorkspacePermissionPolicy(
            role: workspace.role,
            sharePermission: .readWrite
        )

        guard let expense else {
            return policy.canAddRecords
        }

        return policy.canEditRecords(
            createdBy: expense.createdByParticipantID,
            currentParticipantID: identity.participantID
        )
    }

    private func reloadTags() {
        tags = (try? workspaceService.tags(workspaceID: workspace.id)) ?? []
    }

    private func save() {
        guard let amountMinor = draft.amountMinor, canEdit else {
            return
        }

        do {
            if let expense {
                try workspaceService.updateExpense(
                    expense,
                    amountMinor: amountMinor,
                    currencyCode: workspace.currencyCode,
                    occurredAt: draft.occurredAt,
                    payee: draft.trimmedPayee,
                    note: draft.note,
                    tagID: draft.tagID,
                    payerParticipantID: identity.participantID,
                    payerDisplayName: identity.resolvedDisplayName,
                    beneficiaryParticipantIDs: expense.beneficiaryParticipantIDs,
                    status: draft.status,
                    updatedByParticipantID: identity.participantID,
                    updatedByDisplayName: identity.resolvedDisplayName
                )
            } else {
                try workspaceService.createExpense(
                    workspaceID: workspace.id,
                    amountMinor: amountMinor,
                    currencyCode: workspace.currencyCode,
                    occurredAt: draft.occurredAt,
                    payee: draft.trimmedPayee,
                    note: draft.note,
                    tagID: draft.tagID,
                    payerParticipantID: identity.participantID,
                    payerDisplayName: identity.resolvedDisplayName,
                    beneficiaryParticipantIDs: [identity.participantID],
                    status: draft.status,
                    createdByParticipantID: identity.participantID,
                    createdByDisplayName: identity.resolvedDisplayName
                )
            }

            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteExpense() {
        guard let expense else {
            return
        }

        do {
            try workspaceService.softDeleteExpense(
                expense,
                deletedByParticipantID: identity.participantID,
                deletedByDisplayName: identity.resolvedDisplayName
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
