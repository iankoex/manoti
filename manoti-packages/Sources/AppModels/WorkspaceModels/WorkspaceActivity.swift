//
//  WorkspaceActivity.swift
//  AppModels
//

import Foundation
import SwiftData

/// An auditable important action. Activity is append-only in normal use; deleting a
/// workspace removes its activity explicitly.
@Model
public final class WorkspaceActivity {
    public var id: UUID = UUID()
    public var workspaceID: UUID = UUID()
    public var kindRaw: String = WorkspaceActivityKind.workspaceCreated.rawValue
    public var actorParticipantID: UUID?
    public var actorDisplayName: String = ""
    public var summary: String = ""
    public var expenseID: UUID?
    public var metadataJSON: String = ""
    public var occurredAt: Date = Date()

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        kind: WorkspaceActivityKind,
        actorParticipantID: UUID? = nil,
        actorDisplayName: String = "",
        summary: String = "",
        expenseID: UUID? = nil,
        metadataJSON: String = "",
        occurredAt: Date = Date()
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.kindRaw = kind.rawValue
        self.actorParticipantID = actorParticipantID
        self.actorDisplayName = actorDisplayName
        self.summary = summary
        self.expenseID = expenseID
        self.metadataJSON = metadataJSON
        self.occurredAt = occurredAt
    }

    public var kind: WorkspaceActivityKind {
        get { WorkspaceActivityKind(rawValue: kindRaw) ?? .workspaceUpdated }
        set { kindRaw = newValue.rawValue }
    }
}
