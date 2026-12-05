//
//  WorkspacePermissionPolicy.swift
//  AppServices
//

import AppModels
import Foundation

/// The app-level permission matrix for a workspace.
///
/// CloudKit share permissions are only read-only or read-write. A read-write share is
/// broader than this policy: it lets a participant write any record in the share. The app
/// must therefore enforce ownership rules in its own commands and UI, and must never imply
/// that a viewer cannot physically write at the storage layer.
nonisolated public struct WorkspacePermissionPolicy: Equatable, Sendable {
    public static let storageBoundaryNote = """
        CloudKit readWrite permission is broader than the Manoti role policy. It permits writes     to any record in the share. Manoti enforces viewer read-only access and collaborator     own-record editing in its commands and UI; the app cannot narrow CloudKit itself.
        """

    public let role: WorkspaceRole
    public let sharePermission: WorkspaceSharePermission

    public init(
        role: WorkspaceRole,
        sharePermission: WorkspaceSharePermission = .readOnly
    ) {
        self.role = role
        self.sharePermission = sharePermission
    }

    public var canView: Bool {
        true
    }

    public var canAddRecords: Bool {
        role != .viewer
    }

    public var canEditOwnRecords: Bool {
        role != .viewer
    }

    /// Owners may correct any shared item. Collaborators may edit only records they created.
    /// Viewers may edit nothing.
    public func canEditRecords(createdBy participantID: UUID?, currentParticipantID: UUID) -> Bool {
        switch role {
            case .owner:
                return true
            case .collaborator:
                guard let participantID else {
                    return false
                }
                return participantID == currentParticipantID
            case .viewer:
                return false
        }
    }

    public var canInvite: Bool {
        role == .owner
    }

    public var canManageWorkspace: Bool {
        role == .owner
    }

    public var canRemoveParticipants: Bool {
        role == .owner
    }

    public var canDeleteWorkspace: Bool {
        role == .owner
    }

    public var cloudKitPermission: WorkspaceSharePermission {
        sharePermission
    }
}
