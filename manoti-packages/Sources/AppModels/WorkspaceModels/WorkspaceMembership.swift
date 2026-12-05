//
//  WorkspaceMembership.swift
//  AppModels
//

import Foundation
import SwiftData

/// A participant in a workspace. workspaceID is a scalar foreign key, not a SwiftData
/// relationship, so a membership can become a standalone CKRecord later.
@Model
public final class WorkspaceMembership {
    public var id: UUID = UUID()
    public var workspaceID: UUID = UUID()
    public var participantID: UUID = UUID()
    /// The CloudKit participant identity, kept as a string for CKShare mapping.
    public var userRecordName: String = ""
    public var displayName: String = ""
    public var roleRaw: String = WorkspaceRole.collaborator.rawValue
    public var permissionRaw: String = WorkspaceSharePermission.readOnly.rawValue
    public var acceptanceRaw: String = WorkspaceAcceptance.accepted.rawValue
    public var isCurrentUser: Bool = false
    public var dateAdded: Date = Date()

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        participantID: UUID,
        userRecordName: String = "",
        displayName: String = "",
        role: WorkspaceRole = .collaborator,
        permission: WorkspaceSharePermission = .readOnly,
        acceptance: WorkspaceAcceptance = .accepted,
        isCurrentUser: Bool = false,
        dateAdded: Date = Date()
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.participantID = participantID
        self.userRecordName = userRecordName
        self.displayName = displayName
        self.roleRaw = role.rawValue
        self.permissionRaw = permission.rawValue
        self.acceptanceRaw = acceptance.rawValue
        self.isCurrentUser = isCurrentUser
        self.dateAdded = dateAdded
    }

    public var role: WorkspaceRole {
        get { WorkspaceRole(rawValue: roleRaw) ?? .viewer }
        set { roleRaw = newValue.rawValue }
    }

    public var permission: WorkspaceSharePermission {
        get { WorkspaceSharePermission(rawValue: permissionRaw) ?? .readOnly }
        set { permissionRaw = newValue.rawValue }
    }

    public var acceptance: WorkspaceAcceptance {
        get { WorkspaceAcceptance(rawValue: acceptanceRaw) ?? .pending }
        set { acceptanceRaw = newValue.rawValue }
    }
}
