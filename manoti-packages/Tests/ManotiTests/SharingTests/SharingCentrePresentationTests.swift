//
//  SharingCentrePresentationTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import SharingFeature

@MainActor
@Suite("Sharing centre presentation")
struct SharingCentrePresentationTests {
    @Test("Owned spaces go to Created by you and other roles go to Shared with you")
    func groupingByRole() {
        let owned = Workspace(
            name: "Kilifi trip",
            kind: .trip,
            role: .owner,
            ownerDisplayName: "Me"
        )
        let invited = Workspace(
            name: "Family trip",
            kind: .trip,
            role: .collaborator,
            ownerDisplayName: "Amina"
        )

        let sections = WorkspaceListSections.make(
            from: [
                WorkspaceListEntry(workspace: owned, participantCount: 1),
                WorkspaceListEntry(workspace: invited, participantCount: 3),
            ]
        )

        #expect(sections.createdByYou.map(\.name) == ["Kilifi trip"])
        #expect(sections.sharedWithYou.map(\.name) == ["Family trip"])
        #expect(!sections.isEmpty)
    }

    @Test("Sharing centre section labels are generic and stable")
    func sectionLabels() {
        #expect(SharingCentreCopy.createdByYouTitle == "Created by you")
        #expect(SharingCentreCopy.sharedWithYouTitle == "Shared with you")
        #expect(SharingCentreCopy.newSpaceTitle == "New shared space")
        #expect(SharingCentreCopy.createdByYouFooter.contains("Spaces you created"))
    }

    @Test("A locally created space reports local-only status and has no other participants")
    func localOnlyStatus() {
        let workspace = Workspace(name: "Kilifi trip", kind: .trip)
        workspace.pendingUploadCount = 2
        workspace.lastSyncError = "No transport yet"

        let entry = WorkspaceListEntry(workspace: workspace, participantCount: 1)

        #expect(entry.isLocalOnly)
        #expect(entry.syncLabel == "Local only")
        #expect(entry.participantLabel == "Only you")
        #expect(entry.detailLabel == "Trip · Owner")
    }

    @Test("A connected space shows its pending or failed sync state and is not local only")
    func connectedStatus() {
        let pending = Workspace(
            name: "Kilifi trip",
            kind: .trip,
            zoneName: "ManotiZone",
            shareRecordName: "share-record"
        )
        pending.pendingUploadCount = 3

        let failed = Workspace(
            name: "Family trip",
            kind: .trip,
            zoneName: "ManotiZone",
            shareRecordName: "share-record"
        )
        failed.lastSyncError = "Upload failed"

        let pendingEntry = WorkspaceListEntry(workspace: pending, participantCount: 2)
        let failedEntry = WorkspaceListEntry(workspace: failed, participantCount: 2)

        #expect(!pendingEntry.isLocalOnly)
        #expect(pendingEntry.syncState == .pendingUpload)
        #expect(pendingEntry.syncLabel == "Waiting to sync")
        #expect(pendingEntry.participantLabel == "You and 1 other")

        #expect(failedEntry.syncState == .failed)
        #expect(failedEntry.syncLabel == "Sync failed")
    }

    @Test("Participant labels read naturally for every group size")
    func participantLabels() {
        let workspace = Workspace(name: "Flat expenses", kind: .sharedAccount)

        let labels = [0, 1, 2, 3, 5].map { count in
            WorkspaceListEntry(workspace: workspace, participantCount: count).participantLabel
        }

        #expect(
            labels == [
                "Only you",
                "Only you",
                "You and 1 other",
                "You and 2 others",
                "You and 4 others",
            ])
    }

    @Test("Budget is the general display name and the raw value stays stable")
    func budgetDisplayName() {
        #expect(WorkspaceKind.householdBudget.displayName == "Budget")
        #expect(WorkspaceKind.householdBudget.rawValue == "householdBudget")
        #expect(WorkspaceKind.householdBudget.symbolName == "chart.pie")
    }

    @Test("Suggestions map to every kind without restricting what a space can contain")
    func suggestionMapping() {
        #expect(WorkspaceCreationSuggestion.trip.kind == .trip)
        #expect(WorkspaceCreationSuggestion.dinnerOrEvent.kind == .custom)
        #expect(WorkspaceCreationSuggestion.householdOrProject.kind == .sharedAccount)
        #expect(WorkspaceCreationSuggestion.budget.kind == .householdBudget)
        #expect(WorkspaceCreationSuggestion.goal.kind == .goal)
        #expect(WorkspaceCreationSuggestion.somethingElse.kind == .custom)

        #expect(Set(WorkspaceCreationSuggestion.allCases.map(\.kind)) == Set(WorkspaceKind.allCases))
        #expect(WorkspaceCreationSuggestion.allCases.count == 6)
    }

    @Test("Only date-based suggestions propose a date range")
    func suggestionDates() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let tripDates = WorkspaceCreationSuggestion.trip.suggestedDates(now: now)
        #expect(tripDates?.start == now)
        #expect((tripDates?.end ?? now) > now)

        let dinnerDates = WorkspaceCreationSuggestion.dinnerOrEvent.suggestedDates(now: now)
        #expect(dinnerDates?.start == now)
        #expect(dinnerDates?.end == now)

        #expect(WorkspaceCreationSuggestion.budget.suggestedDates(now: now) == nil)
        #expect(WorkspaceCreationSuggestion.goal.suggestedDates(now: now) == nil)
    }

    @Test("The expense draft parses the workspace currency and rejects unusable amounts")
    func expenseDraftValidation() {
        let kes = CurrencyCatalog.currency(for: "KES")
        var draft = WorkspaceExpenseDraft(amountText: "1,250.50", currency: kes)

        #expect(draft.amountMinor == 125_050)
        #expect(draft.canSave)
        #expect(draft.validationMessage == nil)

        draft.amountText = "0"
        #expect(draft.amountMinor == nil)
        #expect(!draft.canSave)
        #expect(draft.validationMessage == "Enter an amount greater than zero.")

        draft.amountText = ""
        #expect(!draft.canSave)
        #expect(draft.validationMessage == nil)

        draft.amountText = "not an amount"
        #expect(draft.amountMinor == nil)
    }

    @Test("Editing a draft starts from the stored expense values")
    func draftFromExpense() {
        let kes = CurrencyCatalog.currency(for: "KES")
        let expense = SharedExpense(
            workspaceID: UUID(),
            amountMinor: 12_500,
            currencyCode: "KES",
            occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
            payee: "Bahari Grill",
            note: "Dinner",
            status: .pending
        )

        let draft = WorkspaceExpenseDraft(expense: expense, currency: kes)

        #expect(draft.amountMinor == 12_500)
        #expect(draft.payee == "Bahari Grill")
        #expect(draft.note == "Dinner")
        #expect(draft.status == .pending)
    }
}
