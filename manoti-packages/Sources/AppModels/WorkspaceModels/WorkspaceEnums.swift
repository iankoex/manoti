//
//  WorkspaceEnums.swift
//  AppModels
//

import Foundation

/// What a shared space is for.
///
/// Every kind can hold the same shared expenses, tags and activity; the kind only changes
/// the label and icon used to present the space.
nonisolated public enum WorkspaceKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case trip
    case sharedAccount
    case householdBudget
    case goal
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .trip: "Trip"
            case .sharedAccount: "Shared account"
            case .householdBudget: "Budget"
            case .goal: "Goal"
            case .custom: "Custom"
        }
    }

    public var symbolName: String {
        switch self {
            case .trip: "airplane"
            case .sharedAccount: "building.columns"
            case .householdBudget: "chart.pie"
            case .goal: "target"
            case .custom: "rectangle.3.group"
        }
    }
}

/// The app-level role of the current user in a workspace. This is deliberately narrower
/// than CloudKit's read-only/read-write share permission.
nonisolated public enum WorkspaceRole: String, CaseIterable, Codable, Sendable, Identifiable {
    case owner
    case collaborator
    case viewer

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .owner: "Owner"
            case .collaborator: "Collaborator"
            case .viewer: "Viewer"
        }
    }
}

nonisolated public enum WorkspaceLifecycle: String, CaseIterable, Codable, Sendable, Identifiable {
    case active
    case archived
    case sharingStopped
    case deleted

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .active: "Active"
            case .archived: "Archived"
            case .sharingStopped: "Sharing stopped"
            case .deleted: "Deleted"
        }
    }
}

nonisolated public enum WorkspaceExpenseStatus: String, CaseIterable, Codable, Sendable, Identifiable {
    case pending
    case confirmed
    case corrected
    case removed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .pending: "Pending"
            case .confirmed: "Confirmed"
            case .corrected: "Corrected"
            case .removed: "Removed"
        }
    }

    /// Removed records stay in the store so a participant's work is recoverable.
    public var countsInTotals: Bool {
        self == .pending || self == .confirmed || self == .corrected
    }
}

nonisolated public enum WorkspaceExpenseSource: String, CaseIterable, Codable, Sendable, Identifiable {
    case manual
    case personalLedger
    case imported

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .manual: "Added in workspace"
            case .personalLedger: "Published from personal ledger"
            case .imported: "Imported"
        }
    }
}

nonisolated public enum WorkspaceActivityKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case workspaceCreated
    case workspaceUpdated
    case membershipAdded
    case membershipRemoved
    case expenseAdded
    case expenseUpdated
    case expenseDeleted
    case tagAdded
    case tagDeleted
    case sharingStopped

    public var id: String { rawValue }
}

nonisolated public enum WorkspaceSyncState: String, CaseIterable, Codable, Sendable, Identifiable {
    case pendingUpload
    case synced
    case failed
    case conflict

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .pendingUpload: "Waiting to sync"
            case .synced: "Synced"
            case .failed: "Sync failed"
            case .conflict: "Needs review"
        }
    }
}

nonisolated public enum WorkspaceConflictState: String, CaseIterable, Codable, Sendable, Identifiable {
    case none
    case possibleDuplicate
    case concurrentEdit
    case needsReview

    public var id: String { rawValue }
}

/// The CloudKit participant permission. The app's role model is narrower; a read-write
/// share does not grant a viewer app-level edit rights.
nonisolated public enum WorkspaceSharePermission: String, CaseIterable, Codable, Sendable, Identifiable {
    case readOnly
    case readWrite

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
            case .readOnly: "Can view"
            case .readWrite: "Can edit"
        }
    }
}

nonisolated public enum WorkspaceAcceptance: String, CaseIterable, Codable, Sendable, Identifiable {
    case pending
    case accepted
    case declined
    case removed
    case left

    public var id: String { rawValue }
}

nonisolated public enum WorkspaceOutboxOperation: String, CaseIterable, Codable, Sendable, Identifiable {
    case create
    case update
    case delete

    public var id: String { rawValue }
}
