//
//  WorkspacePublishPrivacyTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Workspace publish privacy")
struct WorkspacePublishPrivacyTests {
    private let ownerID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let friendID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let occurredAt = Date(timeIntervalSince1970: 1_700_000_000)

    private struct Fixtures {
        let publisher: WorkspacePublishService
        let workspaceService: WorkspaceService
        let personalContext: ModelContext
        let workspaceContext: ModelContext
        let workspace: Workspace
    }

    private func makeFixtures() throws -> Fixtures {
        let personalContainer = try ModelContainerFactory.make(inMemory: true)
        let workspaceContainer = try WorkspaceStore.makeContainer(inMemory: true)
        let personalContext = ModelContext(personalContainer)
        let workspaceContext = ModelContext(workspaceContainer)
        let workspaceService = WorkspaceService(context: workspaceContext)
        let workspace = try workspaceService.createWorkspace(
            name: "Kilifi trip",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina"
        )

        return Fixtures(
            publisher: WorkspacePublishService(context: workspaceContext),
            workspaceService: workspaceService,
            personalContext: personalContext,
            workspaceContext: workspaceContext,
            workspace: workspace
        )
    }

    private func makePrivateEntry(in context: ModelContext) -> LedgerEntry {
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        context.insert(account)

        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 45_000,
            currencyCode: "KES",
            occurredAt: occurredAt,
            payee: "Naivas",
            note: "Weekly groceries",
            source: .message
        )
        entry.rawMessage = "M-PESA QKJ123 Confirmed. Ksh45,000.00 sent to Naivas."
        entry.messageSender = "M-PESA"
        entry.externalRef = "QKJ123"
        entry.counterpartRef = "254700000000"
        entry.confirmationRef = "CONF-42"
        entry.confirmationSender = "Naivas"
        entry.confirmationText = "Thank you for shopping"
        entry.balanceAfterMinor = 1_000_000
        entry.dedupeHash = "private-dedupe-hash"
        entry.ingestFingerprint = "private-ingest-fingerprint"
        entry.ingestPayee = "Naivas"
        entry.channelName = "M-Pesa"
        entry.account = account
        context.insert(entry)
        return entry
    }

    private func options(includeNote: Bool = false) -> WorkspacePublishOptions {
        WorkspacePublishOptions(
            includeNote: includeNote,
            payerParticipantID: ownerID,
            payerDisplayName: "Amina",
            beneficiaryParticipantIDs: [ownerID, friendID],
            tagID: nil,
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina",
            sourceReferenceHash: ""
        )
    }

    @Test("The preview contains only allowlisted fields")
    func previewAllowlist() throws {
        let fixtures = try makeFixtures()
        let entry = makePrivateEntry(in: fixtures.personalContext)
        try fixtures.personalContext.save()

        let preview = fixtures.publisher.preview(for: entry, options: options())

        #expect(preview.amountMinor == 45_000)
        #expect(preview.currencyCode == "KES")
        #expect(preview.occurredAt == occurredAt)
        #expect(preview.payee == "Naivas")
        #expect(preview.note.isEmpty)
        #expect(preview.payerDisplayName == "Amina")
        #expect(preview.beneficiaryParticipantIDs == [ownerID, friendID])
        #expect(preview.localLedgerEntryID == entry.id)
        #expect(preview.sharedFieldNames == WorkspacePublishPreview.defaultSharedFieldNames)

        for forbidden in WorkspacePublishPreview.forbiddenFieldNames {
            #expect(!preview.sharedFieldNames.contains(forbidden))
            #expect(preview.excludedFieldNames.contains(forbidden))
        }
    }

    @Test("Publishing copies only the allowlisted values")
    func publishCopiesAllowlist() throws {
        let fixtures = try makeFixtures()
        let entry = makePrivateEntry(in: fixtures.personalContext)
        try fixtures.personalContext.save()

        let shared = try fixtures.publisher.publish(
            entry,
            to: fixtures.workspace.id,
            options: options()
        )

        #expect(shared.workspaceID == fixtures.workspace.id)
        #expect(shared.amountMinor == 45_000)
        #expect(shared.currencyCode == "KES")
        #expect(shared.occurredAt == occurredAt)
        #expect(shared.payee == "Naivas")
        #expect(shared.note.isEmpty)
        #expect(shared.payerParticipantID == ownerID)
        #expect(shared.payerDisplayName == "Amina")
        #expect(shared.beneficiaryParticipantIDs == [ownerID, friendID])
        #expect(shared.source == .personalLedger)
        #expect(shared.localLedgerEntryID == entry.id)
        #expect(shared.sourceReferenceHash.isEmpty)
        #expect(shared.dedupeKey.hasPrefix("fallback:"))
        #expect(shared.status == .confirmed)
        #expect(shared.syncState == .pendingUpload)
        #expect(shared.createdByParticipantID == ownerID)
        #expect(shared.createdByDisplayName == "Amina")

        // The raw message, sender, refs and balance never leave the personal context.
        let description = String(describing: shared)
        #expect(!description.contains(entry.rawMessage))
        #expect(!description.contains(entry.messageSender))
        #expect(!description.contains(entry.externalRef))
        #expect(!description.contains(entry.counterpartRef))
        #expect(!description.contains(entry.confirmationRef))
        #expect(!description.contains(entry.confirmationText))
        #expect(!description.contains(entry.dedupeHash))
        #expect(!description.contains(entry.ingestFingerprint))
        #expect(shared.localLedgerEntryID == entry.id)
    }

    @Test("The note requires an explicit opt-in")
    func noteOptIn() throws {
        let fixtures = try makeFixtures()
        let entry = makePrivateEntry(in: fixtures.personalContext)
        try fixtures.personalContext.save()

        let preview = fixtures.publisher.preview(for: entry, options: options(includeNote: true))
        #expect(preview.note == "Weekly groceries")

        let shared = try fixtures.publisher.publish(
            entry,
            to: fixtures.workspace.id,
            options: options(includeNote: true)
        )
        #expect(shared.note == "Weekly groceries")
    }

    @Test("The local ledger link is never part of the shared preview")
    func localLinkStaysLocal() throws {
        let fixtures = try makeFixtures()
        let entry = makePrivateEntry(in: fixtures.personalContext)
        try fixtures.personalContext.save()

        let preview = fixtures.publisher.preview(for: entry, options: options())

        #expect(preview.localLedgerEntryID == entry.id)
        #expect(!WorkspacePublishPreview.defaultSharedFieldNames.contains("localLedgerEntryID"))
        #expect(WorkspacePublishPreview.localOnlyFieldNames.contains("localLedgerEntryID"))
    }

    @Test("Publishing twice with the same source is idempotent for duplicate detection")
    func duplicateDetectionAfterPublish() throws {
        let fixtures = try makeFixtures()
        let entry = makePrivateEntry(in: fixtures.personalContext)
        try fixtures.personalContext.save()

        let first = try fixtures.publisher.publish(entry, to: fixtures.workspace.id, options: options())
        let second = try fixtures.publisher.publish(entry, to: fixtures.workspace.id, options: options())

        #expect(first.dedupeKey == second.dedupeKey)

        let fingerprint = WorkspaceExpenseFingerprint(
            expenseID: second.id,
            amountMinor: second.amountMinor,
            currencyCode: second.currencyCode,
            occurredAt: second.occurredAt,
            payee: second.payee,
            referenceHash: second.sourceReferenceHash
        )
        let existing = WorkspaceExpenseFingerprint(
            expenseID: first.id,
            amountMinor: first.amountMinor,
            currencyCode: first.currencyCode,
            occurredAt: first.occurredAt,
            payee: first.payee,
            referenceHash: first.sourceReferenceHash
        )

        #expect(
            WorkspaceDuplicateDetector.check(fingerprint, against: [existing])
                == .duplicate(expenseID: first.id, match: .fallback)
        )
    }
}
