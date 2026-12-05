//
//  WorkspacePermissionPolicyTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Workspace permission policy")
struct WorkspacePermissionPolicyTests {
    private let ownerID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let collaboratorID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let viewerID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!

    @Test("Owner can do everything")
    func owner() {
        let policy = WorkspacePermissionPolicy(role: .owner)

        #expect(policy.canView)
        #expect(policy.canAddRecords)
        #expect(policy.canEditOwnRecords)
        #expect(policy.canEditRecords(createdBy: collaboratorID, currentParticipantID: ownerID))
        #expect(policy.canInvite)
        #expect(policy.canManageWorkspace)
        #expect(policy.canRemoveParticipants)
    }

    @Test("Collaborator adds records and edits only their own")
    func collaborator() {
        let policy = WorkspacePermissionPolicy(role: .collaborator)

        #expect(policy.canView)
        #expect(policy.canAddRecords)
        #expect(policy.canEditOwnRecords)
        #expect(policy.canEditRecords(createdBy: collaboratorID, currentParticipantID: collaboratorID))
        #expect(!policy.canEditRecords(createdBy: ownerID, currentParticipantID: collaboratorID))
        #expect(!policy.canInvite)
        #expect(!policy.canManageWorkspace)
        #expect(!policy.canRemoveParticipants)
    }

    @Test("Viewer is read-only")
    func viewer() {
        let policy = WorkspacePermissionPolicy(role: .viewer)

        #expect(policy.canView)
        #expect(!policy.canAddRecords)
        #expect(!policy.canEditOwnRecords)
        #expect(!policy.canEditRecords(createdBy: viewerID, currentParticipantID: viewerID))
        #expect(!policy.canInvite)
        #expect(!policy.canManageWorkspace)
        #expect(!policy.canRemoveParticipants)
    }

    @Test("An unknown creator cannot be edited by a collaborator")
    func unknownCreator() {
        let policy = WorkspacePermissionPolicy(role: .collaborator)

        #expect(!policy.canEditRecords(createdBy: nil, currentParticipantID: collaboratorID))
    }

    @Test("A read-write CloudKit share still maps to a viewer policy when the role says viewer")
    func cloudKitReadWriteIsBroaderThanAppPolicy() {
        let policy = WorkspacePermissionPolicy(role: .viewer, sharePermission: .readWrite)

        #expect(policy.cloudKitPermission == .readWrite)
        #expect(!policy.canAddRecords)
        #expect(!policy.canEditOwnRecords)
        #expect(!policy.canManageWorkspace)
        #expect(WorkspacePermissionPolicy.storageBoundaryNote.contains("readWrite"))
    }
}
