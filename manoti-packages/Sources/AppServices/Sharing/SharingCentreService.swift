//
//  SharingCentreService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import CloudKit
import Foundation
import Observation
import SwiftData

nonisolated public struct WorkspaceSyncSummary: Equatable, Sendable {
    public let workspaceID: UUID
    public let state: WorkspaceSyncState
    public let lastSyncedAt: Date?
    public let pendingUploadCount: Int
    public let participantCount: Int
    public let errorMessage: String?

    public init(
        workspaceID: UUID,
        state: WorkspaceSyncState,
        lastSyncedAt: Date?,
        pendingUploadCount: Int,
        participantCount: Int,
        errorMessage: String?
    ) {
        self.workspaceID = workspaceID
        self.state = state
        self.lastSyncedAt = lastSyncedAt
        self.pendingUploadCount = pendingUploadCount
        self.participantCount = participantCount
        self.errorMessage = errorMessage
    }
}

/// The owner-facing and participant-facing sharing orchestration layer.
///
/// Local workspace reads and writes do not depend on CloudKit. Every sharing action checks
/// availability first and fails with a typed error instead of pretending a share exists.
@Observable
@MainActor
public final class SharingCentreService {
    public let containerIdentifier: String

    public private(set) var availability: SharingAvailability = .unavailable(.notChecked)
    public private(set) var isRefreshing = false
    public private(set) var lastRefreshAt: Date?
    public private(set) var lastError: String?
    public private(set) var lastAcceptedWorkspaceID: UUID?
    public private(set) var syncSummaries: [UUID: WorkspaceSyncSummary] = [:]

    private let workspaceService: WorkspaceService
    private let identityStore: WorkspaceIdentityStore
    private let transport: SharingTransport
    private let context: ModelContext
    private let now: @Sendable () -> Date

    public init(
        workspaceService: WorkspaceService,
        identityStore: WorkspaceIdentityStore,
        transport: SharingTransport,
        context: ModelContext,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.workspaceService = workspaceService
        self.identityStore = identityStore
        self.transport = transport
        self.context = context
        self.now = now
        self.containerIdentifier = transport.containerIdentifier
    }

    // MARK: - Availability

    public var isAvailable: Bool {
        availability.isAvailable
    }

    public var unavailableExplanation: String? {
        availability.explanation
    }

    public func refreshAvailability() async {
        let next = await transport.availability()
        availability = next

        if next.isAvailable {
            do {
                try await transport.installSharedDatabaseSubscription()
            } catch {
                // The subscription only improves background delivery. A failure must not
                // disable sharing, and the next launch retries it.
            }
        }

        if !next.isAvailable {
            lastError = next.explanation
        }
    }

    // MARK: - Lists

    public func ownedWorkspaces() throws -> [Workspace] {
        try workspaceService.workspaces().filter {
            $0.role == .owner && $0.lifecycle != .deleted
        }
    }

    /// Accepted workspaces owned by someone else. A pending or declined invitation is not a
    /// joined workspace and is not shown under "Shared with me".
    public func joinedWorkspaces() throws -> [Workspace] {
        try workspaceService.workspaces().filter { workspace in
            guard workspace.role != .owner,
                workspace.lifecycle == .active,
                !workspace.shareRecordName.isEmpty
            else {
                return false
            }

            return try isCurrentUserAccepted(in: workspace)
        }
    }

    public func visibleWorkspaces() throws -> [Workspace] {
        try ownedWorkspaces() + joinedWorkspaces()
    }

    public func isCurrentUserAccepted(in workspace: Workspace) throws -> Bool {
        try workspaceService.memberships(workspaceID: workspace.id).contains {
            $0.isCurrentUser && $0.acceptance == .accepted
        }
    }

    // MARK: - Refresh and sync

    public func refreshAll() async {
        guard !isRefreshing else {
            return
        }

        await refreshAvailability()
        guard isAvailable else {
            return
        }

        isRefreshing = true
        defer {
            isRefreshing = false
            lastRefreshAt = now()
        }

        var firstError: String?

        do {
            for workspace in try visibleWorkspaces() where !workspace.shareRecordName.isEmpty {
                do {
                    try await refresh(workspace: workspace)
                } catch {
                    if firstError == nil {
                        firstError = error.localizedDescription
                    }
                }
            }
        } catch {
            firstError = error.localizedDescription
        }

        lastError = firstError
    }

    public func refreshJoinedWorkspaces() async {
        guard !isRefreshing else {
            return
        }

        isRefreshing = true
        defer {
            isRefreshing = false
            lastRefreshAt = now()
        }

        do {
            for workspace in try joinedWorkspaces() {
                try? await refresh(workspace: workspace)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func refresh(workspace: Workspace) async throws {
        try await requireAvailable()
        guard !workspace.shareRecordName.isEmpty else {
            throw SharingTransportError.shareNotFound
        }

        isRefreshing = true
        defer { isRefreshing = false }

        do {
            // Merge remote changes first so a stale local snapshot cannot overwrite a
            // participant's newer record. Only locally pending records are uploaded after.
            if !workspace.zoneName.isEmpty {
                let changes = try await transport.fetchChanges(for: workspace)
                try apply(changes, to: workspace)
            }

            try await uploadLocalChanges(for: workspace)
            try await refreshParticipants(for: workspace)
            markSynced(workspace)
            lastError = nil
        } catch {
            let mapped = Self.map(error)
            recordSyncError(mapped, for: workspace)

            if workspace.role != .owner,
                mapped == .zoneUnavailable || mapped == .shareNotFound
            {
                // The owner stopped sharing, deleted the zone, or removed this participant.
                workspace.lifecycle = .deleted
                try? context.save()
            }

            throw mapped
        }
    }

    public func syncNow(workspace: Workspace) async throws {
        try await refresh(workspace: workspace)
    }

    public func refreshParticipants(for workspace: Workspace) async throws {
        let participants = try await transport.fetchParticipants(for: workspace)
        try apply(participants: participants, to: workspace)
    }

    // MARK: - Owner actions

    /// Creates (or returns) the invitation-only share and uploads the current workspace.
    /// The returned CKShare is safe to hand to `UICloudSharingController`.
    public func createShare(for workspace: Workspace) async throws -> CKShare {
        try await requireAvailable()
        guard workspace.role == .owner else {
            throw SharingTransportError.notShareOwner
        }

        isRefreshing = true
        defer { isRefreshing = false }

        do {
            let share = try await transport.createShare(for: workspace)
            let zoneID = share.recordID.zoneID
            try workspaceService.configureShare(
                workspace,
                zoneName: zoneID.zoneName,
                zoneOwnerName: zoneID.ownerName,
                shareRecordName: share.recordID.recordName,
                shareURLString: share.url?.absoluteString ?? "",
                role: .owner,
                lifecycle: .active,
                now: now()
            )

            try await uploadLocalChanges(for: workspace)
            try await refreshParticipants(for: workspace)
            markSynced(workspace)
            lastError = nil
            return share
        } catch {
            let mapped = Self.map(error)
            recordSyncError(mapped, for: workspace)
            throw mapped
        }
    }

    public func fetchShare(for workspace: Workspace) async throws -> CKShare {
        try await requireAvailable()
        return try await transport.fetchShare(for: workspace)
    }

    public func stopSharing(workspace: Workspace) async throws {
        try await requireAvailable()
        guard workspace.role == .owner else {
            throw SharingTransportError.notShareOwner
        }

        do {
            try await transport.stopSharing(for: workspace)
            try workspaceService.clearShare(workspace, lifecycle: .sharingStopped, now: now())
            try workspaceService.recordActivity(
                workspaceID: workspace.id,
                kind: .sharingStopped,
                actorParticipantID: identityStore.participantID,
                actorDisplayName: identityStore.resolvedDisplayName,
                summary: "Stopped sharing \(workspace.name)",
                now: now()
            )
            updateSummary(for: workspace)
            lastError = nil
        } catch {
            let mapped = Self.map(error)
            recordSyncError(mapped, for: workspace)
            throw mapped
        }
    }

    public func removeParticipant(
        _ membership: WorkspaceMembership,
        from workspace: Workspace
    ) async throws {
        try await requireAvailable()
        guard workspace.role == .owner else {
            throw SharingTransportError.notShareOwner
        }
        guard !membership.userRecordName.isEmpty else {
            throw SharingTransportError.participantNotFound
        }

        do {
            try await transport.removeParticipant(
                participantID: membership.userRecordName,
                from: workspace
            )
            try workspaceService.removeMembership(membership, now: now())
            try await refreshParticipants(for: workspace)
            updateSummary(for: workspace)
            lastError = nil
        } catch {
            let mapped = Self.map(error)
            recordSyncError(mapped, for: workspace)
            throw mapped
        }
    }

    // MARK: - Participant actions

    public func leave(workspace: Workspace) async throws {
        try await requireAvailable()
        guard workspace.role != .owner else {
            throw SharingTransportError.notShareOwner
        }

        do {
            try await transport.leaveShare(for: workspace)
            try workspaceService.deleteWorkspace(workspace)
            syncSummaries[workspace.id] = nil
            lastError = nil
        } catch {
            let mapped = Self.map(error)
            recordSyncError(mapped, for: workspace)
            throw mapped
        }
    }

    /// Accepts a CloudKit invitation and imports the shared workspace into the local store.
    @discardableResult
    public func acceptShare(_ metadata: CKShare.Metadata) async throws -> Workspace {
        try await requireAvailable()

        do {
            let share = try await transport.acceptShare(metadata)
            let zoneID = share.recordID.zoneID
            let permission: WorkspaceSharePermission =
                metadata.participantPermission == .readWrite ? .readWrite : .readOnly
            let role: WorkspaceRole
            if metadata.participantRole == .owner {
                role = .owner
            } else {
                role = permission == .readWrite ? .collaborator : .viewer
            }

            let ownerDisplayName = metadata.ownerIdentity.nameComponents?.formatted() ?? "Owner"
            let ownerParticipantID =
                metadata.ownerIdentity.userRecordID.map {
                    WorkspaceRecordMapper.stableParticipantUUID(from: $0.recordName)
                } ?? UUID()

            return try await importAcceptedShare(
                zoneName: zoneID.zoneName,
                zoneOwnerName: zoneID.ownerName,
                shareRecordName: share.recordID.recordName,
                shareURL: share.url,
                title: share[CKShare.SystemFieldKey.title] as? String,
                role: role,
                permission: permission,
                ownerDisplayName: ownerDisplayName,
                ownerParticipantID: ownerParticipantID
            )
        } catch {
            let mapped = Self.map(error)
            lastError = mapped.localizedDescription
            throw mapped
        }
    }

    /// The testable half of acceptance: the caller supplies the values CloudKit metadata
    /// would provide. `acceptShare(_:)` is a thin wrapper around this method.
    @discardableResult
    public func importAcceptedShare(
        zoneName: String,
        zoneOwnerName: String,
        shareRecordName: String,
        shareURL: URL?,
        title: String?,
        role: WorkspaceRole,
        permission: WorkspaceSharePermission,
        ownerDisplayName: String,
        ownerParticipantID: UUID
    ) async throws -> Workspace {
        try await requireAvailable()

        guard let workspaceID = WorkspaceRecordMapper.workspaceID(fromZoneName: zoneName) else {
            throw SharingTransportError.invalidShare
        }

        do {
            let workspace = try workspaceService.importSharedWorkspace(
                id: workspaceID,
                name: title ?? "Shared workspace",
                ownerParticipantID: ownerParticipantID,
                ownerDisplayName: ownerDisplayName,
                role: role,
                permission: permission,
                zoneName: zoneName,
                zoneOwnerName: zoneOwnerName,
                shareRecordName: shareRecordName,
                shareURLString: shareURL?.absoluteString ?? "",
                participantID: identityStore.participantID,
                participantDisplayName: identityStore.resolvedDisplayName,
                acceptance: .accepted,
                now: now()
            )

            // The first fetch can be empty while the owner is still uploading. Acceptance
            // must still succeed so the workspace appears under "Shared with me".
            do {
                let changes = try await transport.fetchChanges(for: workspace)
                try apply(changes, to: workspace)
            } catch {
                recordSyncError(Self.map(error), for: workspace)
            }

            try await refreshParticipants(for: workspace)
            markSynced(workspace)
            lastAcceptedWorkspaceID = workspace.id
            lastError = nil
            return workspace
        } catch {
            let mapped = Self.map(error)
            lastError = mapped.localizedDescription
            throw mapped
        }
    }

    // MARK: - Summaries

    public func syncSummary(for workspace: Workspace) -> WorkspaceSyncSummary {
        if let summary = syncSummaries[workspace.id] {
            return summary
        }

        return summary(for: workspace)
    }

    public func updateSummary(for workspace: Workspace) {
        syncSummaries[workspace.id] = summary(for: workspace)
    }

    private func summary(for workspace: Workspace) -> WorkspaceSyncSummary {
        let state: WorkspaceSyncState
        if !workspace.lastSyncError.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            state = .failed
        } else if workspace.pendingUploadCount > 0 {
            state = .pendingUpload
        } else {
            state = .synced
        }

        let participantCount = (try? workspaceService.memberships(workspaceID: workspace.id).count) ?? 0
        return WorkspaceSyncSummary(
            workspaceID: workspace.id,
            state: state,
            lastSyncedAt: workspace.lastSyncedAt,
            pendingUploadCount: workspace.pendingUploadCount,
            participantCount: participantCount,
            errorMessage: workspace.lastSyncError.isEmpty ? nil : workspace.lastSyncError
        )
    }

    // MARK: - Upload

    private func uploadLocalChanges(for workspace: Workspace) async throws {
        guard !workspace.zoneName.isEmpty else {
            throw SharingTransportError.shareNotFound
        }

        // Viewers can read the share but CloudKit will reject their writes. Do not queue a
        // doomed upload; their local store is only for display.
        guard workspace.role != .viewer else {
            return
        }

        let zoneID = CKRecordZone.ID(
            zoneName: workspace.zoneName,
            ownerName: workspace.zoneOwnerName.isEmpty
                ? CKCurrentUserDefaultName
                : workspace.zoneOwnerName
        )

        let expenses = try workspaceService.expenses(workspaceID: workspace.id, includeDeleted: true)
        let pendingExpenses = expenses.filter { $0.syncState == .pendingUpload }
        let tags = try workspaceService.tags(workspaceID: workspace.id)
        let activity = try workspaceService.activity(workspaceID: workspace.id)

        var records = [WorkspaceRecordMapper.record(for: workspace, zoneID: zoneID)]
        records.append(contentsOf: pendingExpenses.map { WorkspaceRecordMapper.record(for: $0, zoneID: zoneID) })
        records.append(contentsOf: tags.map { WorkspaceRecordMapper.record(for: $0, zoneID: zoneID) })
        records.append(contentsOf: activity.map { WorkspaceRecordMapper.record(for: $0, zoneID: zoneID) })

        try await transport.upload(records: records, to: workspace)

        let syncedAt = now()
        for expense in pendingExpenses {
            expense.syncState = .synced
            expense.lastSyncedAt = syncedAt
        }

        workspace.pendingUploadCount = 0
        workspace.lastSyncedAt = syncedAt
        workspace.lastSyncError = ""
        try context.save()
        ManotiNotifications.postDataChanged()
    }

    // MARK: - Download

    private func apply(_ changes: SharingZoneChanges, to workspace: Workspace) throws {
        let syncedAt = now()

        for record in changes.records {
            apply(record: record, to: workspace, syncedAt: syncedAt)
        }

        for recordID in changes.deletedRecordIDs {
            delete(recordID: recordID, from: workspace)
        }

        workspace.updatedAt = max(workspace.updatedAt, syncedAt)
        try context.save()
        ManotiNotifications.postDataChanged()
        updateSummary(for: workspace)
    }

    private func apply(record: CKRecord, to workspace: Workspace, syncedAt: Date) {
        switch record.recordType {
            case WorkspaceRecordMapper.workspaceRecordType:
                guard
                    WorkspaceRecordMapper.workspaceID(fromRecordName: record.recordID.recordName)
                        == workspace.id
                else {
                    return
                }

                let remoteUpdatedAt = WorkspaceRecordMapper.updatedAt(in: record) ?? .distantPast
                if workspace.pendingUploadCount > 0 && workspace.updatedAt > remoteUpdatedAt {
                    return
                }

                if WorkspaceRecordMapper.apply(record, to: workspace) {
                    workspace.lastSyncedAt = syncedAt
                    workspace.lastSyncError = ""
                }

            case WorkspaceRecordMapper.expenseRecordType:
                guard let id = WorkspaceRecordMapper.expenseID(fromRecordName: record.recordID.recordName) else {
                    return
                }

                let remoteUpdatedAt = WorkspaceRecordMapper.updatedAt(in: record) ?? .distantPast
                if let existing = try? context.fetch(FetchDescriptor<SharedExpense>()).first(where: { $0.id == id }) {
                    guard existing.workspaceID == workspace.id else {
                        return
                    }
                    if existing.syncState == .pendingUpload && existing.updatedAt > remoteUpdatedAt {
                        return
                    }
                    if WorkspaceRecordMapper.apply(record, to: existing) {
                        existing.syncState = .synced
                        existing.lastSyncedAt = syncedAt
                    }
                } else if let imported = WorkspaceRecordMapper.makeExpense(from: record),
                    imported.workspaceID == workspace.id
                {
                    imported.syncState = .synced
                    imported.lastSyncedAt = syncedAt
                    context.insert(imported)
                }

            case WorkspaceRecordMapper.tagRecordType:
                guard let id = WorkspaceRecordMapper.tagID(fromRecordName: record.recordID.recordName) else {
                    return
                }

                if let existing = try? context.fetch(FetchDescriptor<WorkspaceTag>()).first(where: { $0.id == id }) {
                    guard existing.workspaceID == workspace.id else {
                        return
                    }
                    WorkspaceRecordMapper.apply(record, to: existing)
                } else if let imported = WorkspaceRecordMapper.makeTag(from: record),
                    imported.workspaceID == workspace.id
                {
                    context.insert(imported)
                }

            case WorkspaceRecordMapper.activityRecordType:
                guard let id = WorkspaceRecordMapper.activityID(fromRecordName: record.recordID.recordName) else {
                    return
                }

                if (try? context.fetch(FetchDescriptor<WorkspaceActivity>()).contains(where: { $0.id == id })) == true {
                    return
                }

                if let imported = WorkspaceRecordMapper.makeActivity(from: record),
                    imported.workspaceID == workspace.id
                {
                    context.insert(imported)
                }

            default:
                return
        }
    }

    private func delete(recordID: CKRecord.ID, from workspace: Workspace) {
        let name = recordID.recordName

        if WorkspaceRecordMapper.workspaceID(fromRecordName: name) == workspace.id {
            workspace.lifecycle = .deleted
            return
        }

        if let id = WorkspaceRecordMapper.expenseID(fromRecordName: name),
            let expense = try? context.fetch(FetchDescriptor<SharedExpense>()).first(where: { $0.id == id }),
            expense.workspaceID == workspace.id
        {
            context.delete(expense)
            return
        }

        if let id = WorkspaceRecordMapper.tagID(fromRecordName: name),
            let tag = try? context.fetch(FetchDescriptor<WorkspaceTag>()).first(where: { $0.id == id }),
            tag.workspaceID == workspace.id
        {
            context.delete(tag)
            return
        }

        if let id = WorkspaceRecordMapper.activityID(fromRecordName: name),
            let activity = try? context.fetch(FetchDescriptor<WorkspaceActivity>()).first(where: { $0.id == id }),
            activity.workspaceID == workspace.id
        {
            context.delete(activity)
        }
    }

    // MARK: - Participants

    private func apply(participants: [SharingParticipant], to workspace: Workspace) throws {
        let existing = try workspaceService.memberships(workspaceID: workspace.id)
        let remoteIDs = Set(participants.map(\.id))

        for participant in participants {
            let participantUUID = WorkspaceRecordMapper.stableParticipantUUID(
                from: participant.id
            )

            let match =
                existing.first(where: { $0.userRecordName == participant.id })
                ?? existing.first(where: { participant.isCurrentUser && $0.isCurrentUser })
                ?? existing.first(where: { $0.participantID == participantUUID })

            if let match {
                match.userRecordName = participant.id
                match.displayName = participant.displayName
                match.role = participant.role
                match.permission = participant.permission
                match.acceptance = participant.acceptance
                match.isCurrentUser = participant.isCurrentUser

                if !participant.isCurrentUser {
                    match.participantID = participantUUID
                }
            } else {
                _ = try workspaceService.addMembership(
                    workspaceID: workspace.id,
                    participantID: participant.isCurrentUser
                        ? identityStore.participantID
                        : participantUUID,
                    userRecordName: participant.id,
                    displayName: participant.displayName,
                    role: participant.role,
                    permission: participant.permission,
                    acceptance: participant.acceptance,
                    isCurrentUser: participant.isCurrentUser,
                    now: now()
                )
            }

            if participant.isCurrentUser {
                workspace.role = participant.role
            }

            if participant.role == .owner {
                workspace.ownerDisplayName = participant.displayName
                if !participant.isCurrentUser {
                    workspace.ownerParticipantID = participantUUID
                }
            }
        }

        // Remove local copies of participants the owner has removed. The current user's
        // membership is kept until the share itself is gone.
        for membership in existing
        where !membership.isCurrentUser
            && !membership.userRecordName.isEmpty
            && !remoteIDs.contains(membership.userRecordName)
        {
            try workspaceService.removeMembership(membership, now: now())
        }

        try context.save()
        ManotiNotifications.postDataChanged()
        updateSummary(for: workspace)
    }

    // MARK: - Helpers

    private func requireAvailable() async throws {
        if case .unavailable = availability {
            await refreshAvailability()
        }

        guard case .available = availability else {
            if case .unavailable(let reason) = availability {
                throw SharingTransportError.unavailable(reason)
            }

            throw SharingTransportError.unavailable(.notChecked)
        }
    }

    private func markSynced(_ workspace: Workspace) {
        workspace.lastSyncedAt = now()
        workspace.lastSyncError = ""
        try? context.save()
        updateSummary(for: workspace)
    }

    private func recordSyncError(_ error: SharingTransportError, for workspace: Workspace) {
        let message = error.localizedDescription
        workspace.lastSyncError = message
        try? context.save()
        lastError = message
        updateSummary(for: workspace)
    }

    private static func map(_ error: Error) -> SharingTransportError {
        if let sharingError = error as? SharingTransportError {
            return sharingError
        }

        if let workspaceError = error as? WorkspaceError {
            return .unknown(workspaceError.localizedDescription)
        }

        return .unknown(error.localizedDescription)
    }
}
