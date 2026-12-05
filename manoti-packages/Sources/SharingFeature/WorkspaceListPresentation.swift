//
//  WorkspaceListPresentation.swift
//  SharingFeature
//

import AppModels
import Foundation

/// A value snapshot of one workspace row.
///
/// Keeping the row independent of the SwiftData model makes grouping and status text
/// testable without a container or a view.
public struct WorkspaceListEntry: Identifiable, Equatable {
    public let id: UUID
    public let name: String
    public let kind: WorkspaceKind
    public let role: WorkspaceRole
    public let lifecycle: WorkspaceLifecycle
    public let participantCount: Int
    public let pendingUploadCount: Int
    public let hasSyncError: Bool
    public let isConnectedToShare: Bool

    public init(workspace: Workspace, participantCount: Int) {
        id = workspace.id
        name = workspace.name
        kind = workspace.kind
        role = workspace.role
        lifecycle = workspace.lifecycle
        self.participantCount = max(participantCount, 0)
        pendingUploadCount = max(workspace.pendingUploadCount, 0)
        hasSyncError = !workspace.lastSyncError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        isConnectedToShare = !workspace.shareRecordName.isEmpty || !workspace.zoneName.isEmpty
    }

    /// A workspace is shared only after a CKShare record exists.
    ///
    /// Until then the row must never imply that another person can see it.
    public var isLocalOnly: Bool {
        !isConnectedToShare
    }

    public var syncState: WorkspaceSyncState {
        if hasSyncError {
            return .failed
        }

        return pendingUploadCount > 0 ? .pendingUpload : .synced
    }

    public var syncLabel: String {
        isLocalOnly ? "Local only" : syncState.displayName
    }

    /// "Only you" is clearer than "1 participant" and makes it obvious that a local space
    /// has no one else in it yet.
    public var participantLabel: String {
        switch participantCount {
            case ...0, 1:
                return "Only you"
            case 2:
                return "You and 1 other"
            default:
                return "You and \(participantCount - 1) others"
        }
    }

    public var detailLabel: String {
        "\(kind.displayName) · \(role.displayName)"
    }

    public var accessibilityLabel: String {
        "\(name), \(kind.displayName), \(role.displayName), \(participantLabel), \(syncLabel)"
    }
}

/// User-facing labels shared by the Sharing Centre so they can be asserted in tests.
public enum SharingCentreCopy {
    public static let createdByYouTitle = "Created by you"
    public static let sharedWithYouTitle = "Shared with you"
    public static let newSpaceTitle = "New shared space"
    public static let createdByYouFooter =
        "Spaces you created. A space is shared only after you invite someone."
    public static let sharedWithYouFooter =
        "Accepted invitations appear here. Pending invitations are not shown until you accept them."
}

/// The two sections in the Sharing Centre.
///
/// Workspaces the current person created are shown under "Created by you"; anything another
/// person owns belongs under "Shared with you", even when access is not yet available.
public struct WorkspaceListSections: Equatable {
    public let createdByYou: [WorkspaceListEntry]
    public let sharedWithYou: [WorkspaceListEntry]

    public init(createdByYou: [WorkspaceListEntry], sharedWithYou: [WorkspaceListEntry]) {
        self.createdByYou = createdByYou
        self.sharedWithYou = sharedWithYou
    }

    public var isEmpty: Bool {
        createdByYou.isEmpty && sharedWithYou.isEmpty
    }

    public static func make(from entries: [WorkspaceListEntry]) -> WorkspaceListSections {
        WorkspaceListSections(
            createdByYou: entries.filter { $0.role == .owner },
            sharedWithYou: entries.filter { $0.role != .owner }
        )
    }
}

/// One optional starting point in the creation flow.
///
/// A suggestion chooses the workspace kind, icon and (for date-based spaces) a friendly date
/// range, but it never restricts what the space can contain.
public enum WorkspaceCreationSuggestion: String, CaseIterable, Identifiable, Sendable {
    case trip
    case dinnerOrEvent
    case householdOrProject
    case budget
    case goal
    case somethingElse

    public var id: String { rawValue }

    public var title: String {
        switch self {
            case .trip: "Trip"
            case .dinnerOrEvent: "Dinner or event"
            case .householdOrProject: "Household or project"
            case .budget: "Budget"
            case .goal: "Goal"
            case .somethingElse: "Something else"
        }
    }

    public var subtitle: String {
        switch self {
            case .trip: "Travel spending, dates and a shared total."
            case .dinnerOrEvent: "One-off costs with a group."
            case .householdOrProject: "Shared bills or a project fund."
            case .budget: "Plan and track a spending limit."
            case .goal: "Save toward something together."
            case .somethingElse: "Start blank and shape it as you go."
        }
    }

    public var kind: WorkspaceKind {
        switch self {
            case .trip: .trip
            case .dinnerOrEvent: .custom
            case .householdOrProject: .sharedAccount
            case .budget: .householdBudget
            case .goal: .goal
            case .somethingElse: .custom
        }
    }

    /// The workspace kind owns the persisted icon, so suggestion cards use the same symbol
    /// the created space will show in the Sharing Centre.
    public var symbolName: String {
        kind.symbolName
    }

    public var namePrompt: String {
        switch self {
            case .trip: "e.g. Zanzibar trip"
            case .dinnerOrEvent: "e.g. Friday dinner"
            case .householdOrProject: "e.g. Flat expenses"
            case .budget: "e.g. December budget"
            case .goal: "e.g. New sofa fund"
            case .somethingElse: "e.g. Weekend plans"
        }
    }

    public var suggestsDates: Bool {
        self == .trip || self == .dinnerOrEvent
    }

    /// A starting date range the creation screen can prefill.
    ///
    /// It is only a suggestion and the person can turn either date off.
    public func suggestedDates(
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> (start: Date, end: Date)? {
        guard suggestsDates else {
            return nil
        }

        switch self {
            case .trip:
                return (now, calendar.date(byAdding: .day, value: 7, to: now) ?? now)
            case .dinnerOrEvent:
                return (now, now)
            default:
                return nil
        }
    }
}
