//
//  WorkspaceDetailView.swift
//  SharingFeature
//

import AppModels
import AppServices
import CloudKit
import Modifiers
import SwiftUI

/// Everything a shared space can do, whatever its kind.
///
/// CloudKit actions are enabled only when the sharing transport is available; otherwise they
/// remain visible and disabled with a clear reason.
public struct WorkspaceDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceService.self) private var workspaceService
    @Environment(WorkspaceIdentityStore.self) private var identity
    @Environment(SharingCentreService.self) private var sharingService

    private let workspace: Workspace

    @State private var expenses: [SharedExpense] = []
    @State private var memberships: [WorkspaceMembership] = []
    @State private var tags: [WorkspaceTag] = []
    @State private var activity: [WorkspaceActivity] = []
    @State private var totals: WorkspaceTotals?
    @State private var editorTarget: WorkspaceExpenseEditorTarget?
    @State private var deleteExpenseTarget: SharedExpense?
    @State private var isAddingTag = false
    @State private var newTagName = ""
    @State private var isConfirmingDelete = false
    @State private var isConfirmingStopSharing = false
    @State private var isConfirmingLeave = false
    @State private var removeParticipantTarget: WorkspaceMembership?
    @State private var presentedShare: CloudSharePresentation?
    @State private var errorMessage: String?

    public init(workspace: Workspace) {
        self.workspace = workspace
    }

    public var body: some View {
        List {
            statusSection
            summarySection
            participantsSection
            sharingActionsSection
            totalsSection
            tagsSection
            expensesSection
            activitySection
            privacySection
            deleteSection
        }
        .navigationTitle(workspace.name)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add expense", systemImage: "plus") {
                    editorTarget = .create()
                }
            }
        }
        .sheet(item: $editorTarget) { target in
            WorkspaceExpenseEditorView(workspace: workspace, expense: target.expense)
        }
        .alert(
            "Could not update workspace",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("New workspace tag", isPresented: $isAddingTag) {
            TextField("Tag name", text: $newTagName)
            Button("Cancel", role: .cancel) {
                newTagName = ""
            }
            Button("Add", action: addTag)
        } message: {
            Text("Tags belong to this workspace only.")
        }
        .confirmationDialog(
            "Remove this expense?",
            isPresented: Binding(
                get: { deleteExpenseTarget != nil },
                set: { if !$0 { deleteExpenseTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive, action: confirmDeleteExpense)
        } message: {
            Text("It will be hidden from totals but kept so it can be recovered.")
        }
        .confirmationDialog(
            "Delete \(workspace.name)?",
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete workspace", role: .destructive, action: deleteWorkspace)
        } message: {
            Text("This removes the workspace, its expenses, tags and activity from this device.")
        }
        .confirmationDialog(
            "Stop sharing \(workspace.name)?",
            isPresented: $isConfirmingStopSharing,
            titleVisibility: .visible
        ) {
            Button("Stop sharing", role: .destructive, action: stopSharing)
        } message: {
            Text("People you invited lose access. The workspace and its expenses stay on this device.")
        }
        .confirmationDialog(
            "Leave \(workspace.name)?",
            isPresented: $isConfirmingLeave,
            titleVisibility: .visible
        ) {
            Button("Leave workspace", role: .destructive, action: leaveWorkspace)
        } message: {
            Text("This removes the shared workspace from this device. The owner keeps their copy.")
        }
        .confirmationDialog(
            "Remove this participant?",
            isPresented: Binding(
                get: { removeParticipantTarget != nil },
                set: { if !$0 { removeParticipantTarget = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive, action: confirmRemoveParticipant)
        } message: {
            Text("They lose access to this workspace. Already-downloaded copies cannot be recalled.")
        }
        .sheet(item: $presentedShare) { presentation in
            CloudSharingView(
                presentation: presentation,
                container: CKContainer(identifier: sharingService.containerIdentifier),
                onError: { message in
                    errorMessage = message
                },
                onStoppedSharing: {
                    Task {
                        do {
                            try await sharingService.stopSharing(workspace: workspace)
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                        reload()
                    }
                }
            )
        }
        .onManotiDataChange { reload() }
        .task {
            await sharingService.refreshAvailability()
            reload()
        }
    }

    private var statusSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(statusTitle)
                        .font(.subheadline.weight(.medium))
                    Text(statusDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: isConnectedToShare ? "icloud" : "iphone")
                    .foregroundStyle(.tint)
            }

            if isConnectedToShare {
                LabeledContent("Role", value: workspace.role.displayName)

                if let shareURL = URL(string: workspace.shareURLString), !workspace.shareURLString.isEmpty {
                    Link("Open invitation link", destination: shareURL)
                }
            }

            if workspace.pendingUploadCount > 0 {
                LabeledContent("Pending changes") {
                    Text("\(workspace.pendingUploadCount)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            if let lastSyncedAt = workspace.lastSyncedAt {
                LabeledContent("Last sync") {
                    Text(lastSyncedAt.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
            }

            if !workspace.lastSyncError.isEmpty {
                Text(workspace.lastSyncError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } footer: {
            if !sharingService.isAvailable {
                Text(sharingService.unavailableExplanation ?? "Sharing is not available right now.")
            }
        }
    }

    private var isConnectedToShare: Bool {
        !workspace.shareRecordName.isEmpty
    }

    private var statusTitle: String {
        if isConnectedToShare {
            if workspace.role == .owner {
                return "Shared with \(max(memberships.count - 1, 0)) \(memberships.count == 2 ? "person" : "people")"
            }

            return "Shared with you"
        }

        return "Local only — not shared"
    }

    private var statusDetail: String {
        if isConnectedToShare {
            if workspace.role == .owner {
                return "You own this workspace. Participants see only its shared records."
            }

            let owner = workspace.ownerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return owner.isEmpty
                ? "You joined this workspace as \(workspace.role.displayName.lowercased())."
                : "Owned by \(owner). You joined as \(workspace.role.displayName.lowercased())."
        }

        return "This workspace and its expenses are stored only on this device. No participant has access yet."
    }

    private var summarySection: some View {
        Section {
            LabeledContent("Type", value: workspace.kind.displayName)

            if dateRangeText != nil {
                LabeledContent("Dates", value: dateRangeText ?? "")
            }

            LabeledContent("Currency", value: workspace.currencyCode)
            LabeledContent("Your role", value: workspace.role.displayName)
        } header: {
            Text("Workspace")
        }
    }

    private var participantsSection: some View {
        Section {
            ForEach(memberships, id: \.id) { membership in
                HStack(spacing: ManotiSpacing.medium) {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.tint)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayName(for: membership))
                            .font(.subheadline.weight(.medium))

                        Text(
                            "\(membership.role.displayName) · \(membership.permission.displayName) · \(acceptanceLabel(membership.acceptance))"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: ManotiSpacing.small)

                    if membership.isCurrentUser {
                        Text("You")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if canRemove(membership) {
                        Button("Remove", systemImage: "person.badge.minus", role: .destructive) {
                            removeParticipantTarget = membership
                        }
                    }
                }
            }
        } header: {
            Text("Participants")
        } footer: {
            if isConnectedToShare {
                Text("Roles are enforced by Manoti. CloudKit read-write access is broader than a viewer role.")
            } else {
                Text("Only you belong to this workspace today. Invite someone to add participants.")
            }
        }
    }

    private func canRemove(_ membership: WorkspaceMembership) -> Bool {
        workspace.role == .owner
            && !membership.isCurrentUser
            && !membership.userRecordName.isEmpty
            && sharingService.isAvailable
    }

    private func acceptanceLabel(_ acceptance: WorkspaceAcceptance) -> String {
        switch acceptance {
            case .pending: "Invitation pending"
            case .accepted: "Accepted"
            case .declined: "Declined"
            case .removed: "Removed"
            case .left: "Left"
        }
    }

    private var sharingActionsSection: some View {
        Section {
            if workspace.role == .owner {
                Button("Invite people", systemImage: "person.badge.plus", action: invitePeople)
                    .disabled(!sharingService.isAvailable || sharingService.isRefreshing)

                Button("Manage access", systemImage: "person.2.badge.gearshape", action: manageAccess)
                    .disabled(
                        !sharingService.isAvailable
                            || sharingService.isRefreshing
                            || !isConnectedToShare
                    )
            }

            if isConnectedToShare {
                Button("Refresh participants", systemImage: "person.2.circle", action: refreshParticipants)
                    .disabled(!sharingService.isAvailable || sharingService.isRefreshing)

                Button("Sync now", systemImage: "arrow.clockwise", action: syncNow)
                    .disabled(!sharingService.isAvailable || sharingService.isRefreshing)
            }

            if workspace.role != .owner {
                Button("Leave workspace", systemImage: "rectangle.portrait.and.arrow.right") {
                    isConfirmingLeave = true
                }
                .disabled(!sharingService.isAvailable || sharingService.isRefreshing)
            }

            if workspace.role == .owner, isConnectedToShare {
                Button("Stop sharing", systemImage: "person.2.slash") {
                    isConfirmingStopSharing = true
                }
                .disabled(!sharingService.isAvailable || sharingService.isRefreshing)
            }
        } header: {
            Text("Sharing")
        } footer: {
            if sharingService.isAvailable {
                Text("Invitations are private. Manoti never creates a public link for a financial workspace.")
            } else {
                Text(sharingService.unavailableExplanation ?? "Available when iCloud sharing is connected.")
            }
        }
    }

    private var totalsSection: some View {
        Section {
            WorkspaceTotalsView(totals: totals, currencyCode: workspace.currencyCode)
        } header: {
            Text("Totals")
        } footer: {
            Text("Only expenses in this workspace count. Personal ledger entries are never read.")
        }
    }

    private var tagsSection: some View {
        Section {
            if tags.isEmpty {
                Text("No workspace tags yet.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(tags, id: \.id) { tag in
                    HStack(spacing: ManotiSpacing.medium) {
                        Circle()
                            .fill(ManotiColor.forHex(tag.colorHex))
                            .frame(width: 8, height: 8)

                        Text(tag.name)

                        Spacer(minLength: ManotiSpacing.small)

                        Text(expenseCount(for: tag).description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            deleteTag(tag)
                        }
                    }
                }
            }

            Button("Add tag", systemImage: "plus") {
                newTagName = ""
                isAddingTag = true
            }
        } header: {
            Text("Workspace tags")
        } footer: {
            Text("Tags belong to this workspace. Your personal tags stay private.")
        }
    }

    private var expensesSection: some View {
        Section {
            if expenses.isEmpty {
                VStack(alignment: .leading, spacing: ManotiSpacing.small) {
                    Text("No shared expenses yet")
                        .font(.subheadline.weight(.medium))

                    Text("Add the first expense to start the shared total.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button("Add expense", systemImage: "plus") {
                        editorTarget = .create()
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, ManotiSpacing.tiny)
                }
                .padding(.vertical, ManotiSpacing.tiny)
            } else {
                ForEach(expenses, id: \.id) { expense in
                    Button {
                        editorTarget = .edit(expense)
                    } label: {
                        expenseRow(expense)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            deleteExpenseTarget = expense
                        }

                        Button("Edit", systemImage: "pencil") {
                            editorTarget = .edit(expense)
                        }
                        .tint(.blue)
                    }
                }

                Button("Add expense", systemImage: "plus") {
                    editorTarget = .create()
                }
            }
        } header: {
            Text("Expenses")
        } footer: {
            Text("Paid amounts are attributed to the local identity until sharing is connected.")
        }
    }

    private var activitySection: some View {
        Section {
            WorkspaceActivityView(activity: activity)
        } header: {
            Text("Activity")
        }
    }

    private var privacySection: some View {
        Section {
            SharingPreviewView()
        } header: {
            Text("Privacy")
        }
    }

    private var deleteSection: some View {
        Section {
            Button("Delete workspace", systemImage: "trash", role: .destructive) {
                isConfirmingDelete = true
            }
            .disabled(!WorkspacePermissionPolicy(role: workspace.role).canDeleteWorkspace)
        } footer: {
            Text("Deleting removes the workspace and its expenses from this device.")
        }
    }

    private var dateRangeText: String? {
        switch (workspace.startDate, workspace.endDate) {
            case (let start?, let end?):
                return
                    "\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.formatted(date: .abbreviated, time: .omitted))"
            case (let start?, nil):
                return "From \(start.formatted(date: .abbreviated, time: .omitted))"
            case (nil, let end?):
                return "Until \(end.formatted(date: .abbreviated, time: .omitted))"
            case (nil, nil):
                return nil
        }
    }

    private func displayName(for membership: WorkspaceMembership) -> String {
        let trimmed = membership.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (membership.isCurrentUser ? identity.resolvedDisplayName : "Participant") : trimmed
    }

    private func expenseCount(for tag: WorkspaceTag) -> Int {
        expenses.filter { $0.tagID == tag.id }.count
    }

    private func expenseRow(_ expense: SharedExpense) -> some View {
        HStack(alignment: .center, spacing: ManotiSpacing.medium) {
            VStack(alignment: .leading, spacing: 2) {
                Text(expense.payee.isEmpty ? "Shared expense" : expense.payee)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Text(expense.occurredAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let tag = tags.first(where: { $0.id == expense.tagID }) {
                    Label(tag.name, systemImage: "tag")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if !expense.payerDisplayName.isEmpty {
                    Text("Paid by \(expense.payerDisplayName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: ManotiSpacing.small)

            VStack(alignment: .trailing, spacing: 2) {
                AmountText(
                    Money(
                        minorUnits: expense.amountMinor,
                        currency: CurrencyCatalog.currency(for: expense.currencyCode)
                    ),
                    style: .subheadline.weight(.semibold)
                )

                if expense.status != .confirmed {
                    Text(expense.status.displayName)
                        .font(.caption2)
                        .foregroundStyle(expense.status == .pending ? .orange : .secondary)
                }
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }

    private func reload() {
        do {
            expenses = try workspaceService.expenses(workspaceID: workspace.id)
            memberships = try workspaceService.memberships(workspaceID: workspace.id)
            tags = try workspaceService.tags(workspaceID: workspace.id)
            activity = try workspaceService.activity(workspaceID: workspace.id)
            totals = try workspaceService.totals(
                workspaceID: workspace.id,
                displayCurrencyCode: workspace.currencyCode
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func addTag() {
        let name = newTagName
        newTagName = ""

        do {
            try workspaceService.createTag(workspaceID: workspace.id, name: name)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteTag(_ tag: WorkspaceTag) {
        do {
            try workspaceService.deleteTag(tag)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func confirmDeleteExpense() {
        guard let expense = deleteExpenseTarget else {
            return
        }

        deleteExpenseTarget = nil

        do {
            try workspaceService.softDeleteExpense(
                expense,
                deletedByParticipantID: identity.participantID,
                deletedByDisplayName: identity.resolvedDisplayName
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteWorkspace() {
        do {
            try workspaceService.deleteWorkspace(workspace)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func invitePeople() {
        guard sharingService.isAvailable else {
            return
        }

        Task {
            do {
                let share = try await sharingService.createShare(for: workspace)
                presentedShare = CloudSharePresentation(share: share, title: workspace.name)
                reload()
            } catch {
                errorMessage = error.localizedDescription
                reload()
            }
        }
    }

    private func manageAccess() {
        guard sharingService.isAvailable else {
            return
        }

        Task {
            do {
                let share = try await sharingService.fetchShare(for: workspace)
                presentedShare = CloudSharePresentation(share: share, title: workspace.name)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func refreshParticipants() {
        Task {
            do {
                try await sharingService.refreshParticipants(for: workspace)
            } catch {
                errorMessage = error.localizedDescription
            }
            reload()
        }
    }

    private func syncNow() {
        Task {
            do {
                try await sharingService.syncNow(workspace: workspace)
            } catch {
                errorMessage = error.localizedDescription
            }
            reload()
        }
    }

    private func stopSharing() {
        Task {
            do {
                try await sharingService.stopSharing(workspace: workspace)
            } catch {
                errorMessage = error.localizedDescription
            }
            reload()
        }
    }

    private func leaveWorkspace() {
        Task {
            do {
                try await sharingService.leave(workspace: workspace)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func confirmRemoveParticipant() {
        guard let membership = removeParticipantTarget else {
            return
        }

        removeParticipantTarget = nil

        Task {
            do {
                try await sharingService.removeParticipant(membership, from: workspace)
            } catch {
                errorMessage = error.localizedDescription
            }
            reload()
        }
    }
}
