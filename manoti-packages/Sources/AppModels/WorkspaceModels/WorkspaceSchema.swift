//
//  WorkspaceSchema.swift
//  AppModels
//

import Foundation
import SwiftData

/// The workspace schema is deliberately separate from ManotiSchema. It must never be
/// added to the personal CloudKit container: shared records belong in the CloudKit shared
/// database, not mirrored into every participant's private database.
public enum WorkspaceSchema {
    public static let models: [any PersistentModel.Type] = [
        Workspace.self,
        WorkspaceMembership.self,
        SharedExpense.self,
        WorkspaceTag.self,
        WorkspaceActivity.self,
        WorkspaceOutboxEntry.self,
    ]
}
