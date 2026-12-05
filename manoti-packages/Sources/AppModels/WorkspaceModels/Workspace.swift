//
//  Workspace.swift
//  AppModels
//

import Foundation
import SwiftData

/// A shared space. Workspace records live in their own store and never in the personal
/// ManotiSchema / CloudKit private database.
@Model
public final class Workspace {
    public static let currentSchemaVersion = 1

    public var id: UUID = UUID()
    public var kindRaw: String = WorkspaceKind.trip.rawValue
    public var name: String = ""
    public var currencyCode: String = CurrencyCatalog.defaultCurrency.code
    public var startDate: Date?
    public var endDate: Date?
    public var lifecycleRaw: String = WorkspaceLifecycle.active.rawValue
    /// The current user's role in this workspace.
    public var roleRaw: String = WorkspaceRole.owner.rawValue
    public var ownerParticipantID: UUID = UUID()
    public var ownerDisplayName: String = ""
    public var zoneName: String = ""
    public var zoneOwnerName: String = ""
    public var shareRecordName: String = ""
    public var shareURLString: String = ""
    public var createdAt: Date = Date()
    public var updatedAt: Date = Date()
    public var lastSyncedAt: Date?
    public var pendingUploadCount: Int = 0
    public var lastSyncError: String = ""
    public var schemaVersion: Int = Workspace.currentSchemaVersion

    public init(
        id: UUID = UUID(),
        name: String,
        kind: WorkspaceKind = .trip,
        currencyCode: String = CurrencyCatalog.defaultCurrency.code,
        startDate: Date? = nil,
        endDate: Date? = nil,
        lifecycle: WorkspaceLifecycle = .active,
        role: WorkspaceRole = .owner,
        ownerParticipantID: UUID = UUID(),
        ownerDisplayName: String = "",
        zoneName: String = "",
        zoneOwnerName: String = "",
        shareRecordName: String = "",
        shareURLString: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.kindRaw = kind.rawValue
        self.currencyCode = currencyCode.uppercased()
        self.startDate = startDate
        self.endDate = endDate
        self.lifecycleRaw = lifecycle.rawValue
        self.roleRaw = role.rawValue
        self.ownerParticipantID = ownerParticipantID
        self.ownerDisplayName = ownerDisplayName
        self.zoneName = zoneName
        self.zoneOwnerName = zoneOwnerName
        self.shareRecordName = shareRecordName
        self.shareURLString = shareURLString
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.schemaVersion = Workspace.currentSchemaVersion
    }

    public var kind: WorkspaceKind {
        get { WorkspaceKind(rawValue: kindRaw) ?? .trip }
        set { kindRaw = newValue.rawValue }
    }

    public var lifecycle: WorkspaceLifecycle {
        get { WorkspaceLifecycle(rawValue: lifecycleRaw) ?? .active }
        set { lifecycleRaw = newValue.rawValue }
    }

    public var role: WorkspaceRole {
        get { WorkspaceRole(rawValue: roleRaw) ?? .viewer }
        set { roleRaw = newValue.rawValue }
    }

    public var isActive: Bool {
        lifecycle == .active
    }
}
