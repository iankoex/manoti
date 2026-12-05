//
//  SharingCentreServiceTests.swift
//  ManotiTests
//

import CloudKit
import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Sharing centre service")
struct SharingCentreServiceTests {
    private struct Fixtures {
        let container: ModelContainer
        let context: ModelContext
        let workspaceService: WorkspaceService
        let identity: WorkspaceIdentityStore
        let transport: FakeSharingTransport
        let service: SharingCentreService
    }

    private func makeFixtures(
        availability: SharingAvailability = .available
    ) throws -> Fixtures {
        let container = try WorkspaceStore.makeContainer(inMemory: true)
        let context = ModelContext(container)
        let workspaceService = WorkspaceService(context: context)
        let defaults = UserDefaults(suiteName: "SharingCentreServiceTests.\(UUID().uuidString)")!
        let identity = WorkspaceIdentityStore(defaults: defaults)
        let transport = FakeSharingTransport()
        transport.availabilityValue = availability
        let service = SharingCentreService(
            workspaceService: workspaceService,
            identityStore: identity,
            transport: transport,
            context: context,
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )

        return Fixtures(
            container: container,
            context: context,
            workspaceService: workspaceService,
            identity: identity,
            transport: transport,
            service: service
        )
    }

    private func createOwnedWorkspace(
        _ fixtures: Fixtures,
        name: String = "Kilifi trip"
    ) throws -> Workspace {
        try fixtures.workspaceService.createWorkspace(
            name: name,
            currencyCode: "KES",
            ownerParticipantID: fixtures.identity.participantID,
            ownerDisplayName: fixtures.identity.resolvedDisplayName
        )
    }

    private func makeZoneID(for workspaceID: UUID) -> CKRecordZone.ID {
        CKRecordZone.ID(
            zoneName: WorkspaceRecordMapper.zoneName(forWorkspace: workspaceID),
            ownerName: "owner-zone"
        )
    }

    @Test("Unavailable iCloud keeps local workspaces usable and blocks sharing")
    func unavailableTransport() async throws {
        let fixtures = try makeFixtures(availability: .unavailable(.iCloudAccountRequired))
        let workspace = try createOwnedWorkspace(fixtures)

        await fixtures.service.refreshAvailability()

        #expect(!fixtures.service.isAvailable)
        #expect(fixtures.service.availability == .unavailable(.iCloudAccountRequired))
        #expect(try fixtures.service.ownedWorkspaces().map(\.id) == [workspace.id])
        #expect(try fixtures.service.joinedWorkspaces().isEmpty)
        #expect(fixtures.service.unavailableExplanation == SharingUnavailableReason.iCloudAccountRequired.explanation)

        do {
            _ = try await fixtures.service.createShare(for: workspace)
            Issue.record("Expected the unavailable transport to reject share creation")
        } catch let error as SharingTransportError {
            #expect(error == .unavailable(.iCloudAccountRequired))
        }
    }

    @Test("Creating a share configures the workspace and uploads all workspace record types")
    func createShareAndUpload() async throws {
        let fixtures = try makeFixtures()
        let workspace = try createOwnedWorkspace(fixtures)
        let tag = try fixtures.workspaceService.createTag(workspaceID: workspace.id, name: "Food")
        let expense = try fixtures.workspaceService.createExpense(
            workspaceID: workspace.id,
            amountMinor: 12_500,
            payee: "Bahari Grill",
            tagID: tag.id,
            createdByParticipantID: fixtures.identity.participantID,
            createdByDisplayName: fixtures.identity.resolvedDisplayName
        )
        _ = try fixtures.workspaceService.createTag(workspaceID: workspace.id, name: "Transport")

        await fixtures.service.refreshAvailability()
        let share = try await fixtures.service.createShare(for: workspace)

        #expect(share.recordID.zoneID.zoneName == WorkspaceRecordMapper.zoneName(forWorkspace: workspace.id))
        #expect(workspace.zoneName == WorkspaceRecordMapper.zoneName(forWorkspace: workspace.id))
        #expect(workspace.shareRecordName == CKRecordNameZoneWideShare)
        #expect(workspace.lifecycle == .active)
        #expect(workspace.pendingUploadCount == 0)
        #expect(workspace.lastSyncError.isEmpty)
        #expect(workspace.lastSyncedAt != nil)
        #expect(expense.syncState == .synced)

        let uploaded = try #require(fixtures.transport.uploadedRecords[workspace.id])
        let types = Set(uploaded.map(\.recordType))
        #expect(types.contains(WorkspaceRecordMapper.workspaceRecordType))
        #expect(types.contains(WorkspaceRecordMapper.expenseRecordType))
        #expect(types.contains(WorkspaceRecordMapper.tagRecordType))
        #expect(types.contains(WorkspaceRecordMapper.activityRecordType))

        for record in uploaded {
            #expect(Set(record.allKeys()).isDisjoint(with: WorkspaceRecordMapper.forbiddenFieldNames))
        }

        let memberships = try fixtures.workspaceService.memberships(workspaceID: workspace.id)
        #expect(memberships.contains { $0.isCurrentUser && $0.acceptance == .accepted })
        #expect(fixtures.service.syncSummary(for: workspace).state == .synced)
    }

    @Test("An accepted invitation imports the shared workspace and its records")
    func importAcceptedShare() async throws {
        let fixtures = try makeFixtures()
        let remoteID = UUID(uuidString: "EEEEEEEE-EEEE-EEEE-EEEE-EEEEEEEEEEEE")!
        let ownerID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let zoneID = makeZoneID(for: remoteID)

        let remoteWorkspace = Workspace(
            id: remoteID,
            name: "Family trip",
            kind: .trip,
            currencyCode: "KES",
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina",
            updatedAt: Date(timeIntervalSince1970: 1_799_900_000)
        )
        let remoteTag = WorkspaceTag(workspaceID: remoteID, name: "Food")
        let remoteExpense = SharedExpense(
            workspaceID: remoteID,
            amountMinor: 4_200,
            currencyCode: "KES",
            payee: "Snack",
            tagID: remoteTag.id,
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina"
        )
        let remoteActivity = WorkspaceActivity(
            workspaceID: remoteID,
            kind: .expenseAdded,
            actorParticipantID: ownerID,
            actorDisplayName: "Amina",
            summary: "Added Snack",
            expenseID: remoteExpense.id
        )

        fixtures.transport.changesByWorkspace[remoteID] = SharingZoneChanges(
            records: [
                WorkspaceRecordMapper.record(for: remoteWorkspace, zoneID: zoneID),
                WorkspaceRecordMapper.record(for: remoteTag, zoneID: zoneID),
                WorkspaceRecordMapper.record(for: remoteExpense, zoneID: zoneID),
                WorkspaceRecordMapper.record(for: remoteActivity, zoneID: zoneID),
            ]
        )
        fixtures.transport.participantsByWorkspace[remoteID] = [
            SharingParticipant(
                id: "owner-opaque",
                displayName: "Amina",
                role: .owner,
                permission: .readWrite,
                acceptance: .accepted,
                isCurrentUser: false
            ),
            SharingParticipant(
                id: fixtures.identity.participantID.uuidString,
                displayName: fixtures.identity.resolvedDisplayName,
                role: .collaborator,
                permission: .readWrite,
                acceptance: .accepted,
                isCurrentUser: true
            ),
        ]

        await fixtures.service.refreshAvailability()
        let workspace = try await fixtures.service.importAcceptedShare(
            zoneName: zoneID.zoneName,
            zoneOwnerName: zoneID.ownerName,
            shareRecordName: CKRecordNameZoneWideShare,
            shareURL: URL(string: "https://example.invalid/family"),
            title: "Family trip",
            role: .collaborator,
            permission: .readWrite,
            ownerDisplayName: "Amina",
            ownerParticipantID: ownerID
        )

        #expect(workspace.id == remoteID)
        #expect(workspace.name == "Family trip")
        #expect(workspace.role == .collaborator)
        #expect(workspace.zoneName == zoneID.zoneName)
        #expect(workspace.zoneOwnerName == zoneID.ownerName)
        #expect(workspace.shareURLString == "https://example.invalid/family")
        #expect(try fixtures.service.joinedWorkspaces().map(\.id) == [remoteID])

        let expenses = try fixtures.workspaceService.expenses(workspaceID: remoteID)
        #expect(expenses.count == 1)
        #expect(expenses.first?.payee == "Snack")
        #expect(expenses.first?.syncState == .synced)

        #expect(try fixtures.workspaceService.tags(workspaceID: remoteID).count == 1)
        #expect(try fixtures.workspaceService.activity(workspaceID: remoteID).contains { $0.summary == "Added Snack" })

        let memberships = try fixtures.workspaceService.memberships(workspaceID: remoteID)
        #expect(memberships.contains { $0.isCurrentUser && $0.acceptance == .accepted })
        #expect(memberships.contains { $0.role == .owner && $0.displayName == "Amina" })
        #expect(fixtures.service.lastAcceptedWorkspaceID == remoteID)
    }

    @Test("Participant refresh updates roles, acceptance, and removes departed people")
    func refreshParticipants() async throws {
        let fixtures = try makeFixtures()
        let workspace = try createOwnedWorkspace(fixtures)
        await fixtures.service.refreshAvailability()
        _ = try await fixtures.service.createShare(for: workspace)

        fixtures.transport.participantsByWorkspace[workspace.id] = [
            SharingParticipant(
                id: "remote-owner",
                displayName: "Amina",
                role: .owner,
                permission: .readWrite,
                acceptance: .accepted,
                isCurrentUser: true
            ),
            SharingParticipant(
                id: "remote-viewer",
                displayName: "Bilal",
                role: .viewer,
                permission: .readOnly,
                acceptance: .pending,
                isCurrentUser: false
            ),
        ]

        try await fixtures.service.refreshParticipants(for: workspace)

        let memberships = try fixtures.workspaceService.memberships(workspaceID: workspace.id)
        #expect(
            memberships.contains {
                $0.displayName == "Bilal" && $0.acceptance == .pending && $0.permission == .readOnly
            })

        fixtures.transport.participantsByWorkspace[workspace.id] = [
            SharingParticipant(
                id: "remote-owner",
                displayName: "Amina",
                role: .owner,
                permission: .readWrite,
                acceptance: .accepted,
                isCurrentUser: true
            )
        ]

        try await fixtures.service.refreshParticipants(for: workspace)

        let afterDeparture = try fixtures.workspaceService.memberships(workspaceID: workspace.id)
        #expect(!afterDeparture.contains { $0.displayName == "Bilal" })
    }

    @Test("Stopping sharing clears share metadata but keeps local records")
    func stopSharing() async throws {
        let fixtures = try makeFixtures()
        let workspace = try createOwnedWorkspace(fixtures)
        _ = try fixtures.workspaceService.createExpense(
            workspaceID: workspace.id,
            amountMinor: 1_000,
            payee: "Snack"
        )

        await fixtures.service.refreshAvailability()
        _ = try await fixtures.service.createShare(for: workspace)

        try await fixtures.service.stopSharing(workspace: workspace)

        #expect(fixtures.transport.stoppedWorkspaceIDs == [workspace.id])
        #expect(workspace.lifecycle == .sharingStopped)
        #expect(workspace.zoneName.isEmpty)
        #expect(workspace.shareRecordName.isEmpty)
        #expect(workspace.shareURLString.isEmpty)
        #expect(try fixtures.workspaceService.expenses(workspaceID: workspace.id).count == 1)
    }

    @Test("A participant leaves by removing the local workspace after CloudKit revokes access")
    func leaveWorkspace() async throws {
        let fixtures = try makeFixtures()
        let remoteID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!
        let zoneID = makeZoneID(for: remoteID)

        let workspace = try fixtures.workspaceService.importSharedWorkspace(
            id: remoteID,
            name: "Family trip",
            ownerParticipantID: UUID(),
            ownerDisplayName: "Amina",
            role: .collaborator,
            permission: .readWrite,
            zoneName: zoneID.zoneName,
            zoneOwnerName: zoneID.ownerName,
            shareRecordName: CKRecordNameZoneWideShare,
            shareURLString: "",
            participantID: fixtures.identity.participantID,
            participantDisplayName: fixtures.identity.resolvedDisplayName
        )

        await fixtures.service.refreshAvailability()
        try await fixtures.service.leave(workspace: workspace)

        #expect(fixtures.transport.leftWorkspaceIDs == [remoteID])
        #expect(try fixtures.workspaceService.workspace(id: remoteID) == nil)
    }

    @Test("The owner can remove a participant and the membership disappears")
    func removeParticipant() async throws {
        let fixtures = try makeFixtures()
        let workspace = try createOwnedWorkspace(fixtures)
        await fixtures.service.refreshAvailability()
        _ = try await fixtures.service.createShare(for: workspace)

        let membership = try fixtures.workspaceService.addMembership(
            workspaceID: workspace.id,
            participantID: UUID(),
            userRecordName: "remote-bilal",
            displayName: "Bilal",
            role: .collaborator,
            permission: .readWrite,
            acceptance: .accepted
        )

        try await fixtures.service.removeParticipant(membership, from: workspace)

        #expect(fixtures.transport.removedParticipantIDs == ["remote-bilal"])
        #expect(
            !(try fixtures.workspaceService.memberships(workspaceID: workspace.id).contains { $0.id == membership.id }))
    }

    @Test("A participant whose share disappears marks the local workspace deleted")
    func revokedParticipantAccess() async throws {
        let fixtures = try makeFixtures()
        let remoteID = UUID(uuidString: "ABCDEF00-0000-0000-0000-000000000000")!
        let zoneID = makeZoneID(for: remoteID)

        let workspace = try fixtures.workspaceService.importSharedWorkspace(
            id: remoteID,
            name: "Family trip",
            ownerParticipantID: UUID(),
            ownerDisplayName: "Amina",
            role: .collaborator,
            permission: .readWrite,
            zoneName: zoneID.zoneName,
            zoneOwnerName: zoneID.ownerName,
            shareRecordName: CKRecordNameZoneWideShare,
            shareURLString: "",
            participantID: fixtures.identity.participantID,
            participantDisplayName: fixtures.identity.resolvedDisplayName
        )

        await fixtures.service.refreshAvailability()
        fixtures.transport.error = .zoneUnavailable

        do {
            try await fixtures.service.refresh(workspace: workspace)
            Issue.record("Expected the revoked share to fail")
        } catch let error as SharingTransportError {
            #expect(error == .zoneUnavailable)
        }

        #expect(workspace.lifecycle == .deleted)
        #expect(try fixtures.service.joinedWorkspaces().isEmpty)
    }

    @Test("Transport failures surface a typed error and a failed sync state")
    func transportFailure() async throws {
        let fixtures = try makeFixtures()
        let workspace = try createOwnedWorkspace(fixtures)

        await fixtures.service.refreshAvailability()
        fixtures.transport.error = .quotaExceeded

        do {
            _ = try await fixtures.service.createShare(for: workspace)
            Issue.record("Expected quotaExceeded")
        } catch let error as SharingTransportError {
            #expect(error == .quotaExceeded)
        }

        #expect(!workspace.lastSyncError.isEmpty)
        #expect(fixtures.service.syncSummary(for: workspace).state == .failed)
        #expect(fixtures.service.lastError == SharingTransportError.quotaExceeded.localizedDescription)
    }
}

// MARK: - Fake transport

@MainActor
private final class FakeSharingTransport: SharingTransport {
    let containerIdentifier = "iCloud.com.iankoex.manoti.test"

    var availabilityValue: SharingAvailability = .available
    var error: SharingTransportError?

    var uploadedRecords: [UUID: [CKRecord]] = [:]
    var changesByWorkspace: [UUID: SharingZoneChanges] = [:]
    var participantsByWorkspace: [UUID: [SharingParticipant]] = [:]
    var stoppedWorkspaceIDs: [UUID] = []
    var leftWorkspaceIDs: [UUID] = []
    var removedParticipantIDs: [String] = []

    private var sharesByWorkspace: [UUID: CKShare] = [:]

    func availability() async -> SharingAvailability {
        availabilityValue
    }

    func createShare(for workspace: Workspace) async throws -> CKShare {
        if let error {
            throw error
        }

        if let existing = sharesByWorkspace[workspace.id] {
            return existing
        }

        let zoneID = CKRecordZone.ID(
            zoneName: WorkspaceRecordMapper.zoneName(forWorkspace: workspace.id),
            ownerName: CKCurrentUserDefaultName
        )
        let share = CKShare(recordZoneID: zoneID)
        share[CKShare.SystemFieldKey.title] = workspace.name
        sharesByWorkspace[workspace.id] = share

        if participantsByWorkspace[workspace.id] == nil {
            participantsByWorkspace[workspace.id] = [
                SharingParticipant(
                    id: "owner-participant",
                    displayName: workspace.ownerDisplayName,
                    role: .owner,
                    permission: .readWrite,
                    acceptance: .accepted,
                    isCurrentUser: true
                )
            ]
        }

        return share
    }

    func fetchShare(for workspace: Workspace) async throws -> CKShare {
        if let error {
            throw error
        }

        if let share = sharesByWorkspace[workspace.id] {
            return share
        }

        return try await createShare(for: workspace)
    }

    func fetchParticipants(for workspace: Workspace) async throws -> [SharingParticipant] {
        if let error {
            throw error
        }

        return participantsByWorkspace[workspace.id] ?? []
    }

    func upload(records: [CKRecord], to workspace: Workspace) async throws {
        if let error {
            throw error
        }

        uploadedRecords[workspace.id] = records
    }

    func fetchChanges(for workspace: Workspace) async throws -> SharingZoneChanges {
        if let error {
            throw error
        }

        return changesByWorkspace[workspace.id] ?? SharingZoneChanges(records: [])
    }

    func acceptShare(_ metadata: CKShare.Metadata) async throws -> CKShare {
        if let error {
            throw error
        }

        throw SharingTransportError.invalidShare
    }

    func stopSharing(for workspace: Workspace) async throws {
        if let error {
            throw error
        }

        stoppedWorkspaceIDs.append(workspace.id)
    }

    func leaveShare(for workspace: Workspace) async throws {
        if let error {
            throw error
        }

        leftWorkspaceIDs.append(workspace.id)
    }

    func removeParticipant(participantID: String, from workspace: Workspace) async throws {
        if let error {
            throw error
        }

        removedParticipantIDs.append(participantID)
    }

    func installSharedDatabaseSubscription() async throws {
        if let error {
            throw error
        }
    }
}
