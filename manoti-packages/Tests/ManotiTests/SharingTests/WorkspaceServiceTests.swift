//
//  WorkspaceServiceTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Workspace service")
struct WorkspaceServiceTests {
    private struct Fixtures {
        let service: WorkspaceService
        let context: ModelContext
    }

    private func makeFixtures() throws -> Fixtures {
        let container = try WorkspaceStore.makeContainer(inMemory: true)
        let context = ModelContext(container)
        return Fixtures(service: WorkspaceService(context: context), context: context)
    }

    private let ownerID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let collaboratorID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!

    @Test("Creating a workspace adds the owner membership")
    func createWorkspace() throws {
        let fixtures = try makeFixtures()

        let workspace = try fixtures.service.createWorkspace(
            name: "  Kilifi trip  ",
            kind: .trip,
            currencyCode: "kes",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )

        #expect(workspace.name == "Kilifi trip")
        #expect(workspace.currencyCode == "KES")
        #expect(workspace.kind == .trip)
        #expect(workspace.lifecycle == .active)
        #expect(workspace.role == .owner)
        #expect(workspace.ownerParticipantID == ownerID)
        #expect(workspace.ownerDisplayName == "Amina")
        #expect(workspace.schemaVersion == Workspace.currentSchemaVersion)

        let memberships = try fixtures.service.memberships(workspaceID: workspace.id)
        #expect(memberships.count == 1)
        #expect(memberships.first?.participantID == ownerID)
        #expect(memberships.first?.role == .owner)
        #expect(memberships.first?.isCurrentUser == true)
    }

    @Test("Workspace names must not be empty")
    func emptyName() throws {
        let fixtures = try makeFixtures()

        #expect(throws: WorkspaceError.emptyWorkspaceName) {
            try fixtures.service.createWorkspace(
                name: "   ",
                ownerParticipantID: ownerID,
                ownerDisplayName: "Amina"
            )
        }
    }

    @Test("Expenses are workspace-scoped and totals ignore deleted records")
    func expensesAndTotals() throws {
        let fixtures = try makeFixtures()
        let workspace = try fixtures.service.createWorkspace(
            name: "Kilifi trip",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )
        let other = try fixtures.service.createWorkspace(
            name: "Nairobi dinner",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )

        let dinner = try fixtures.service.createExpense(
            workspaceID: workspace.id,
            amountMinor: 12_500,
            payee: "Bahari Grill",
            payerParticipantID: ownerID,
            payerDisplayName: "Amina",
            beneficiaryParticipantIDs: [ownerID, collaboratorID],
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )
        _ = try fixtures.service.createExpense(
            workspaceID: workspace.id,
            amountMinor: 3_000,
            payee: "Tuk tuk",
            status: .pending,
            createdByParticipantID: collaboratorID,
            createdByDisplayName: "Bilal"
        )
        let removed = try fixtures.service.createExpense(
            workspaceID: workspace.id,
            amountMinor: 99_000,
            payee: "Cancelled boat",
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )
        _ = try fixtures.service.createExpense(
            workspaceID: other.id,
            amountMinor: 50_000,
            payee: "Other workspace",
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )

        try fixtures.service.softDeleteExpense(
            removed,
            deletedByParticipantID: ownerID,
            deletedByDisplayName: "Amina"
        )

        let visible = try fixtures.service.expenses(workspaceID: workspace.id)
        #expect(visible.count == 2)
        #expect(Set(visible.map(\.payee)) == ["Bahari Grill", "Tuk tuk"])
        #expect(dinner.syncState == .pendingUpload)

        let all = try fixtures.service.expenses(workspaceID: workspace.id, includeDeleted: true)
        #expect(all.count == 3)
        #expect(all.contains { $0.id == removed.id && $0.status == .removed })

        let totals = try fixtures.service.totals(workspaceID: workspace.id, displayCurrencyCode: "KES")
        #expect(totals.totalMinor == 15_500)
        #expect(totals.expenseCount == 2)
        #expect(totals.pendingCount == 1)
        #expect(totals.byCurrency == ["KES": 15_500])
        #expect(totals.missingRates.isEmpty)

        let activity = try fixtures.service.activity(workspaceID: workspace.id)
        #expect(activity.contains { $0.kind == .expenseDeleted })
    }

    @Test("A foreign-currency expense reports a missing conversion instead of guessing")
    func missingConversion() throws {
        let fixtures = try makeFixtures()
        let workspace = try fixtures.service.createWorkspace(
            name: "Dubai trip",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )

        _ = try fixtures.service.createExpense(
            workspaceID: workspace.id,
            amountMinor: 10_000,
            currencyCode: "AED",
            payee: "Taxi",
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )

        let totals = try fixtures.service.totals(workspaceID: workspace.id, displayCurrencyCode: "KES")
        #expect(totals.byCurrency == ["AED": 10_000])
        #expect(totals.totalMinor == 10_000)
        #expect(totals.missingRates == ["AED"])

        let converted = try fixtures.service.createExpense(
            workspaceID: workspace.id,
            amountMinor: 20_000,
            currencyCode: "AED",
            convertedAmountMinor: 700_000,
            conversionRateScaled: 350_000_000,
            conversionRateDate: Date(timeIntervalSince1970: 1_700_000_000),
            payee: "Hotel",
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )
        #expect(converted.convertedAmountMinor == 700_000)

        let updated = try fixtures.service.totals(workspaceID: workspace.id, displayCurrencyCode: "KES")
        #expect(updated.totalMinor == 710_000)
        #expect(updated.missingRates == ["AED"])
    }

    @Test("Expense amounts must be positive")
    func invalidAmount() throws {
        let fixtures = try makeFixtures()
        let workspace = try fixtures.service.createWorkspace(
            name: "Kilifi trip",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )

        #expect(throws: WorkspaceError.invalidAmount) {
            try fixtures.service.createExpense(
                workspaceID: workspace.id,
                amountMinor: 0,
                payee: "Nothing",
                createdByParticipantID: ownerID,
                createdByDisplayName: "Amina"
            )
        }
    }

    @Test("Updating an expense records attribution and a pending upload")
    func updateExpense() throws {
        let fixtures = try makeFixtures()
        let workspace = try fixtures.service.createWorkspace(
            name: "Kilifi trip",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )
        let expense = try fixtures.service.createExpense(
            workspaceID: workspace.id,
            amountMinor: 12_500,
            payee: "Bahari Grill",
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )

        try fixtures.service.updateExpense(
            expense,
            amountMinor: 13_500,
            currencyCode: "KES",
            occurredAt: expense.occurredAt,
            payee: "Bahari Grill & Bar",
            note: "Corrected receipt",
            tagID: nil,
            payerParticipantID: ownerID,
            payerDisplayName: "Amina",
            beneficiaryParticipantIDs: [ownerID],
            status: .corrected,
            updatedByParticipantID: collaboratorID,
            updatedByDisplayName: "Bilal"
        )

        #expect(expense.amountMinor == 13_500)
        #expect(expense.payee == "Bahari Grill & Bar")
        #expect(expense.note == "Corrected receipt")
        #expect(expense.status == .corrected)
        #expect(expense.updatedByParticipantID == collaboratorID)
        #expect(expense.updatedByDisplayName == "Bilal")
        #expect(expense.syncState == .pendingUpload)
        #expect(expense.beneficiaryParticipantIDs == [ownerID])

        let activity = try fixtures.service.activity(workspaceID: workspace.id)
        #expect(activity.contains { $0.kind == .expenseUpdated })
    }

    @Test("Tags belong to one workspace and deletion clears expense links")
    func tags() throws {
        let fixtures = try makeFixtures()
        let first = try fixtures.service.createWorkspace(
            name: "Kilifi trip",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )
        let second = try fixtures.service.createWorkspace(
            name: "Nairobi dinner",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )

        let food = try fixtures.service.createTag(workspaceID: first.id, name: "Food")
        let otherFood = try fixtures.service.createTag(workspaceID: second.id, name: "Food")
        #expect(food.id != otherFood.id)

        #expect(throws: WorkspaceError.duplicateTagName) {
            try fixtures.service.createTag(workspaceID: first.id, name: "food")
        }

        let expense = try fixtures.service.createExpense(
            workspaceID: first.id,
            amountMinor: 1_000,
            payee: "Snack",
            tagID: food.id,
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )
        #expect(expense.tagID == food.id)
        #expect(try fixtures.service.tags(workspaceID: first.id).count == 1)
        #expect(try fixtures.service.tags(workspaceID: second.id).count == 1)

        try fixtures.service.deleteTag(food)
        #expect(expense.tagID == nil)
        #expect(try fixtures.service.tags(workspaceID: first.id).isEmpty)
    }

    @Test("The outbox entry is idempotent for the same key")
    func outboxIdempotency() throws {
        let fixtures = try makeFixtures()
        let workspace = try fixtures.service.createWorkspace(
            name: "Kilifi trip",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )
        let expense = try fixtures.service.createExpense(
            workspaceID: workspace.id,
            amountMinor: 1_000,
            payee: "Snack",
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )

        let first = try fixtures.service.enqueueOutbox(
            workspaceID: workspace.id,
            recordType: "SharedExpense",
            recordID: expense.id,
            operation: .create,
            payloadJSON: "{}",
            idempotencyKey: "expense-create-\(expense.id)"
        )
        let second = try fixtures.service.enqueueOutbox(
            workspaceID: workspace.id,
            recordType: "SharedExpense",
            recordID: expense.id,
            operation: .create,
            payloadJSON: "{}",
            idempotencyKey: "expense-create-\(expense.id)"
        )

        #expect(first.id == second.id)
        #expect(try fixtures.service.outbox(workspaceID: workspace.id).count == 1)

        let automatic = try fixtures.service.enqueueOutbox(
            workspaceID: workspace.id,
            recordType: "SharedExpense",
            recordID: expense.id,
            operation: .update,
            payloadJSON: "{}"
        )
        let automaticAgain = try fixtures.service.enqueueOutbox(
            workspaceID: workspace.id,
            recordType: "SharedExpense",
            recordID: expense.id,
            operation: .update,
            payloadJSON: "{}"
        )
        #expect(automatic.id == automaticAgain.id)
        #expect(try fixtures.service.outbox(workspaceID: workspace.id).count == 2)
    }

    @Test("Deleting a workspace removes every child record explicitly")
    func deleteWorkspace() throws {
        let fixtures = try makeFixtures()
        let workspace = try fixtures.service.createWorkspace(
            name: "Kilifi trip",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )
        let tag = try fixtures.service.createTag(workspaceID: workspace.id, name: "Food")
        let expense = try fixtures.service.createExpense(
            workspaceID: workspace.id,
            amountMinor: 1_000,
            payee: "Snack",
            tagID: tag.id,
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )
        _ = try fixtures.service.enqueueOutbox(
            workspaceID: workspace.id,
            recordType: "SharedExpense",
            recordID: expense.id,
            operation: .create,
            payloadJSON: "{}"
        )

        try fixtures.service.deleteWorkspace(workspace)

        #expect(try fixtures.context.fetch(FetchDescriptor<Workspace>()).isEmpty)
        #expect(try fixtures.context.fetch(FetchDescriptor<WorkspaceMembership>()).isEmpty)
        #expect(try fixtures.context.fetch(FetchDescriptor<SharedExpense>()).isEmpty)
        #expect(try fixtures.context.fetch(FetchDescriptor<WorkspaceTag>()).isEmpty)
        #expect(try fixtures.context.fetch(FetchDescriptor<WorkspaceActivity>()).isEmpty)
        #expect(try fixtures.context.fetch(FetchDescriptor<WorkspaceOutboxEntry>()).isEmpty)
    }
}
