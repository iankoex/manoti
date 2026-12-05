//
//  WorkspaceService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData

public enum WorkspaceError: Error, Equatable {
    case emptyWorkspaceName
    case invalidAmount
    case workspaceNotFound
    case expenseNotFound
    case tagNotFound
    case emptyTagName
    case duplicateTagName
    case membershipAlreadyExists
}

extension WorkspaceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
            case .emptyWorkspaceName:
                return "Give the workspace a name."
            case .invalidAmount:
                return "Enter an amount greater than zero."
            case .workspaceNotFound:
                return "That workspace is no longer available."
            case .expenseNotFound:
                return "That shared expense is no longer available."
            case .tagNotFound:
                return "That workspace tag is no longer available."
            case .emptyTagName:
                return "Give the tag a name."
            case .duplicateTagName:
                return "This workspace already has a tag with that name."
            case .membershipAlreadyExists:
                return "That person is already a participant in this workspace."
        }
    }
}

/// Local workspace persistence. The service never reads the personal ledger or the personal
/// CloudKit store; it only operates on the separate workspace context handed to it.
@Observable
public final class WorkspaceService: Loggable {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    // MARK: - Workspace

    @discardableResult
    public func createWorkspace(
        id: UUID = UUID(),
        name: String,
        kind: WorkspaceKind = .trip,
        currencyCode: String = CurrencyCatalog.defaultCurrency.code,
        startDate: Date? = nil,
        endDate: Date? = nil,
        ownerParticipantID: UUID,
        ownerDisplayName: String,
        now: Date = Date()
    ) throws -> Workspace {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw WorkspaceError.emptyWorkspaceName
        }

        let displayName = ownerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let currency = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let workspace = Workspace(
            id: id,
            name: trimmedName,
            kind: kind,
            currencyCode: currency.isEmpty ? CurrencyCatalog.defaultCurrency.code : currency,
            startDate: startDate,
            endDate: endDate,
            ownerParticipantID: ownerParticipantID,
            ownerDisplayName: displayName,
            createdAt: now,
            updatedAt: now
        )
        context.insert(workspace)

        let owner = WorkspaceMembership(
            workspaceID: workspace.id,
            participantID: ownerParticipantID,
            displayName: displayName,
            role: .owner,
            permission: .readWrite,
            acceptance: .accepted,
            isCurrentUser: true,
            dateAdded: now
        )
        context.insert(owner)

        insertActivity(
            workspaceID: workspace.id,
            kind: .workspaceCreated,
            actorParticipantID: ownerParticipantID,
            actorDisplayName: displayName,
            summary: "Created \(trimmedName)",
            occurredAt: now
        )

        try save()
        return workspace
    }

    public func workspace(id: UUID) throws -> Workspace? {
        var descriptor = FetchDescriptor<Workspace>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    public func workspaces() throws -> [Workspace] {
        try context.fetch(
            FetchDescriptor<Workspace>(
                sortBy: [SortDescriptor(\Workspace.updatedAt, order: .reverse)]
            )
        )
    }

    public func updateWorkspace(
        _ workspace: Workspace,
        name: String? = nil,
        currencyCode: String? = nil,
        lifecycle: WorkspaceLifecycle? = nil,
        lastSyncedAt: Date? = nil,
        pendingUploadCount: Int? = nil,
        lastSyncError: String? = nil,
        now: Date = Date()
    ) throws {
        if let name {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw WorkspaceError.emptyWorkspaceName
            }
            workspace.name = trimmed
        }

        if let currencyCode {
            let trimmed = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !trimmed.isEmpty else {
                throw WorkspaceError.emptyWorkspaceName
            }
            workspace.currencyCode = trimmed
        }

        if let lifecycle {
            workspace.lifecycle = lifecycle
        }

        if let lastSyncedAt {
            workspace.lastSyncedAt = lastSyncedAt
        }

        if let pendingUploadCount {
            workspace.pendingUploadCount = max(0, pendingUploadCount)
        }

        if let lastSyncError {
            workspace.lastSyncError = lastSyncError
        }

        workspace.updatedAt = now
        try save()
    }

    /// Records the CloudKit share metadata for an owned workspace. Share fields are never
    /// uploaded as workspace record data; they describe where the share lives.
    public func configureShare(
        _ workspace: Workspace,
        zoneName: String,
        zoneOwnerName: String,
        shareRecordName: String,
        shareURLString: String,
        role: WorkspaceRole? = nil,
        lifecycle: WorkspaceLifecycle? = nil,
        now: Date = Date()
    ) throws {
        workspace.zoneName = zoneName
        workspace.zoneOwnerName = zoneOwnerName
        workspace.shareRecordName = shareRecordName
        workspace.shareURLString = shareURLString
        if let role {
            workspace.role = role
        }
        if let lifecycle {
            workspace.lifecycle = lifecycle
        }
        workspace.updatedAt = now
        try save()
    }

    /// Clears share metadata without deleting the local workspace. Used by stop-sharing and
    /// when a participant loses access.
    public func clearShare(
        _ workspace: Workspace,
        lifecycle: WorkspaceLifecycle? = nil,
        now: Date = Date()
    ) throws {
        workspace.zoneName = ""
        workspace.zoneOwnerName = ""
        workspace.shareRecordName = ""
        workspace.shareURLString = ""
        workspace.pendingUploadCount = 0
        workspace.lastSyncError = ""
        if let lifecycle {
            workspace.lifecycle = lifecycle
        }
        workspace.updatedAt = now
        try save()
    }

    /// Imports an accepted share into the local workspace store. The CloudKit owner is not
    /// necessarily present in the workspace record yet, so only the current participant's
    /// membership is created here; `SharingCentreService` refreshes the participant list.
    @discardableResult
    public func importSharedWorkspace(
        id: UUID,
        name: String,
        kind: WorkspaceKind = .trip,
        currencyCode: String = CurrencyCatalog.defaultCurrency.code,
        ownerParticipantID: UUID,
        ownerDisplayName: String,
        role: WorkspaceRole,
        permission: WorkspaceSharePermission,
        zoneName: String,
        zoneOwnerName: String,
        shareRecordName: String,
        shareURLString: String,
        participantID: UUID,
        participantDisplayName: String,
        acceptance: WorkspaceAcceptance = .accepted,
        now: Date = Date()
    ) throws -> Workspace {
        if let existing = try workspace(id: id) {
            try configureShare(
                existing,
                zoneName: zoneName,
                zoneOwnerName: zoneOwnerName,
                shareRecordName: shareRecordName,
                shareURLString: shareURLString,
                role: role,
                lifecycle: .active,
                now: now
            )

            if try memberships(workspaceID: id).contains(where: \.isCurrentUser) == false {
                try addMembership(
                    workspaceID: id,
                    participantID: participantID,
                    displayName: participantDisplayName,
                    role: role,
                    permission: permission,
                    acceptance: acceptance,
                    isCurrentUser: true,
                    now: now
                )
            }

            return existing
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let workspace = Workspace(
            id: id,
            name: trimmedName.isEmpty ? "Shared workspace" : trimmedName,
            kind: kind,
            currencyCode: currencyCode,
            lifecycle: .active,
            role: role,
            ownerParticipantID: ownerParticipantID,
            ownerDisplayName: ownerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
            zoneName: zoneName,
            zoneOwnerName: zoneOwnerName,
            shareRecordName: shareRecordName,
            shareURLString: shareURLString,
            createdAt: now,
            updatedAt: now
        )
        context.insert(workspace)

        let membership = WorkspaceMembership(
            workspaceID: workspace.id,
            participantID: participantID,
            userRecordName: "",
            displayName: participantDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
            role: role,
            permission: permission,
            acceptance: acceptance,
            isCurrentUser: true,
            dateAdded: now
        )
        context.insert(membership)

        insertActivity(
            workspaceID: workspace.id,
            kind: .membershipAdded,
            actorParticipantID: participantID,
            actorDisplayName: membership.displayName,
            summary: "Joined \(workspace.name)",
            occurredAt: now
        )

        try save()
        return workspace
    }

    /// Deletes every child explicitly. Workspace models have no cascade relationships by
    /// design, so deletion order is owned here rather than by SwiftData.
    public func deleteWorkspace(_ workspace: Workspace) throws {
        let workspaceID = workspace.id

        for membership in try context.fetch(FetchDescriptor<WorkspaceMembership>())
        where membership.workspaceID == workspaceID {
            context.delete(membership)
        }

        for expense in try context.fetch(FetchDescriptor<SharedExpense>())
        where expense.workspaceID == workspaceID {
            context.delete(expense)
        }

        for tag in try context.fetch(FetchDescriptor<WorkspaceTag>())
        where tag.workspaceID == workspaceID {
            context.delete(tag)
        }

        for activity in try context.fetch(FetchDescriptor<WorkspaceActivity>())
        where activity.workspaceID == workspaceID {
            context.delete(activity)
        }

        for entry in try context.fetch(FetchDescriptor<WorkspaceOutboxEntry>())
        where entry.workspaceID == workspaceID {
            context.delete(entry)
        }

        context.delete(workspace)
        try save()
    }

    // MARK: - Memberships

    @discardableResult
    public func addMembership(
        workspaceID: UUID,
        participantID: UUID,
        userRecordName: String = "",
        displayName: String,
        role: WorkspaceRole,
        permission: WorkspaceSharePermission = .readOnly,
        acceptance: WorkspaceAcceptance = .accepted,
        isCurrentUser: Bool = false,
        now: Date = Date()
    ) throws -> WorkspaceMembership {
        guard try workspace(id: workspaceID) != nil else {
            throw WorkspaceError.workspaceNotFound
        }

        if try memberships(workspaceID: workspaceID).contains(where: { $0.participantID == participantID }) {
            throw WorkspaceError.membershipAlreadyExists
        }

        let membership = WorkspaceMembership(
            workspaceID: workspaceID,
            participantID: participantID,
            userRecordName: userRecordName,
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            role: role,
            permission: permission,
            acceptance: acceptance,
            isCurrentUser: isCurrentUser,
            dateAdded: now
        )
        context.insert(membership)

        insertActivity(
            workspaceID: workspaceID,
            kind: .membershipAdded,
            actorParticipantID: participantID,
            actorDisplayName: membership.displayName,
            summary: "Added \(membership.displayName) as \(role.displayName.lowercased())",
            occurredAt: now
        )

        try save()
        return membership
    }

    public func memberships(workspaceID: UUID) throws -> [WorkspaceMembership] {
        let workspaceID = workspaceID
        return try context.fetch(
            FetchDescriptor<WorkspaceMembership>(
                predicate: #Predicate { $0.workspaceID == workspaceID },
                sortBy: [SortDescriptor(\WorkspaceMembership.dateAdded)]
            )
        )
    }

    public func updateMembership(
        _ membership: WorkspaceMembership,
        displayName: String? = nil,
        role: WorkspaceRole? = nil,
        permission: WorkspaceSharePermission? = nil,
        acceptance: WorkspaceAcceptance? = nil,
        now: Date = Date()
    ) throws {
        if let displayName {
            membership.displayName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let role {
            membership.role = role
        }
        if let permission {
            membership.permission = permission
        }
        if let acceptance {
            membership.acceptance = acceptance
        }

        if let workspace = try workspace(id: membership.workspaceID) {
            workspace.updatedAt = now
        }

        try save()
    }

    public func removeMembership(_ membership: WorkspaceMembership, now: Date = Date()) throws {
        insertActivity(
            workspaceID: membership.workspaceID,
            kind: .membershipRemoved,
            actorParticipantID: membership.participantID,
            actorDisplayName: membership.displayName,
            summary: "Removed \(membership.displayName)",
            occurredAt: now
        )
        context.delete(membership)
        try save()
    }

    // MARK: - Expenses

    @discardableResult
    public func createExpense(
        workspaceID: UUID,
        amountMinor: Int64,
        currencyCode: String? = nil,
        convertedAmountMinor: Int64? = nil,
        conversionRateScaled: Int64? = nil,
        conversionRateDate: Date? = nil,
        occurredAt: Date = Date(),
        payee: String,
        note: String = "",
        tagID: UUID? = nil,
        payerParticipantID: UUID? = nil,
        payerDisplayName: String = "",
        beneficiaryParticipantIDs: [UUID] = [],
        status: WorkspaceExpenseStatus = .confirmed,
        source: WorkspaceExpenseSource = .manual,
        sourceReferenceHash: String = "",
        dedupeKey: String? = nil,
        createdByParticipantID: UUID? = nil,
        createdByDisplayName: String = "",
        localLedgerEntryID: UUID? = nil,
        conflictState: WorkspaceConflictState = .none,
        conflictSnapshotJSON: String = "",
        now: Date = Date()
    ) throws -> SharedExpense {
        guard amountMinor > 0 else {
            throw WorkspaceError.invalidAmount
        }

        guard let workspace = try workspace(id: workspaceID) else {
            throw WorkspaceError.workspaceNotFound
        }

        let resolvedCurrency = (currencyCode ?? workspace.currencyCode)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        if let tagID, try tags(workspaceID: workspaceID).contains(where: { $0.id == tagID }) == false {
            throw WorkspaceError.tagNotFound
        }
        let resolvedPayee = payee.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedDedupeKey =
            dedupeKey
            ?? WorkspaceDuplicateDetector.dedupeKey(
                amountMinor: amountMinor,
                currencyCode: resolvedCurrency,
                occurredAt: occurredAt,
                payee: resolvedPayee,
                referenceHash: sourceReferenceHash
            )

        let expense = SharedExpense(
            workspaceID: workspaceID,
            amountMinor: amountMinor,
            currencyCode: resolvedCurrency,
            convertedAmountMinor: convertedAmountMinor,
            conversionRateScaled: conversionRateScaled,
            conversionRateDate: conversionRateDate,
            occurredAt: occurredAt,
            payee: resolvedPayee,
            note: resolvedNote,
            tagID: tagID,
            payerParticipantID: payerParticipantID,
            payerDisplayName: payerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
            beneficiaryParticipantIDs: beneficiaryParticipantIDs,
            status: status,
            source: source,
            sourceReferenceHash: sourceReferenceHash,
            dedupeKey: resolvedDedupeKey,
            createdByParticipantID: createdByParticipantID,
            createdByDisplayName: createdByDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: now,
            updatedAt: now,
            localLedgerEntryID: localLedgerEntryID,
            syncState: .pendingUpload,
            conflictState: conflictState,
            conflictSnapshotJSON: conflictSnapshotJSON
        )
        context.insert(expense)

        workspace.pendingUploadCount += 1
        workspace.updatedAt = now

        insertActivity(
            workspaceID: workspaceID,
            kind: .expenseAdded,
            actorParticipantID: createdByParticipantID,
            actorDisplayName: createdByDisplayName,
            summary: "Added \(resolvedPayee.isEmpty ? "an expense" : resolvedPayee)",
            expenseID: expense.id,
            occurredAt: now
        )

        try save()
        return expense
    }

    public func updateExpense(
        _ expense: SharedExpense,
        amountMinor: Int64,
        currencyCode: String,
        occurredAt: Date,
        payee: String,
        note: String,
        tagID: UUID?,
        payerParticipantID: UUID?,
        payerDisplayName: String,
        beneficiaryParticipantIDs: [UUID],
        status: WorkspaceExpenseStatus,
        updatedByParticipantID: UUID,
        updatedByDisplayName: String,
        now: Date = Date()
    ) throws {
        guard amountMinor > 0 else {
            throw WorkspaceError.invalidAmount
        }

        let resolvedCurrency = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let tagID, try tags(workspaceID: expense.workspaceID).contains(where: { $0.id == tagID }) == false {
            throw WorkspaceError.tagNotFound
        }

        let conversionChanged = expense.amountMinor != amountMinor || expense.currencyCode != resolvedCurrency
        expense.amountMinor = amountMinor
        expense.currencyCode = resolvedCurrency

        if conversionChanged {
            expense.convertedAmountMinor = nil
            expense.conversionRateScaled = nil
            expense.conversionRateDate = nil
        }
        expense.occurredAt = occurredAt
        expense.payee = payee.trimmingCharacters(in: .whitespacesAndNewlines)
        expense.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        expense.tagID = tagID
        expense.payerParticipantID = payerParticipantID
        expense.payerDisplayName = payerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        expense.beneficiaryParticipantIDs = beneficiaryParticipantIDs
        expense.status = status
        expense.updatedByParticipantID = updatedByParticipantID
        expense.updatedByDisplayName = updatedByDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        expense.updatedAt = now
        expense.syncState = .pendingUpload

        if let workspace = try workspace(id: expense.workspaceID) {
            workspace.pendingUploadCount += 1
            workspace.updatedAt = now
        }

        insertActivity(
            workspaceID: expense.workspaceID,
            kind: .expenseUpdated,
            actorParticipantID: updatedByParticipantID,
            actorDisplayName: updatedByDisplayName,
            summary: "Updated \(expense.payee.isEmpty ? "an expense" : expense.payee)",
            expenseID: expense.id,
            occurredAt: now
        )

        try save()
    }

    public func softDeleteExpense(
        _ expense: SharedExpense,
        deletedByParticipantID: UUID,
        deletedByDisplayName: String,
        now: Date = Date()
    ) throws {
        guard !expense.isSoftDeleted else {
            return
        }

        expense.isSoftDeleted = true
        expense.deletedAt = now
        expense.status = .removed
        expense.updatedByParticipantID = deletedByParticipantID
        expense.updatedByDisplayName = deletedByDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        expense.updatedAt = now
        expense.syncState = .pendingUpload

        if let workspace = try workspace(id: expense.workspaceID) {
            workspace.pendingUploadCount += 1
            workspace.updatedAt = now
        }

        insertActivity(
            workspaceID: expense.workspaceID,
            kind: .expenseDeleted,
            actorParticipantID: deletedByParticipantID,
            actorDisplayName: deletedByDisplayName,
            summary: "Removed \(expense.payee.isEmpty ? "an expense" : expense.payee)",
            expenseID: expense.id,
            occurredAt: now
        )

        try save()
    }

    public func expenses(workspaceID: UUID, includeDeleted: Bool = false) throws -> [SharedExpense] {
        let workspaceID = workspaceID
        let expenses = try context.fetch(
            FetchDescriptor<SharedExpense>(
                predicate: #Predicate { $0.workspaceID == workspaceID },
                sortBy: [
                    SortDescriptor(\SharedExpense.occurredAt, order: .reverse),
                    SortDescriptor(\SharedExpense.id),
                ]
            )
        )

        return includeDeleted ? expenses : expenses.filter(\.isVisible)
    }

    public func expense(id: UUID) throws -> SharedExpense? {
        var descriptor = FetchDescriptor<SharedExpense>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    // MARK: - Totals

    public func totals(workspaceID: UUID, displayCurrencyCode: String) throws -> WorkspaceTotals {
        let currency = displayCurrencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let visible = try expenses(workspaceID: workspaceID)

        var totalMinor: Int64 = 0
        var byCurrency: [String: Int64] = [:]
        var missing: Set<String> = []
        var pendingCount = 0
        var count = 0

        for expense in visible where expense.status.countsInTotals {
            count += 1
            if expense.status == .pending {
                pendingCount += 1
            }

            byCurrency[expense.currencyCode, default: 0] += expense.amountMinor

            if expense.currencyCode == currency {
                totalMinor += expense.amountMinor
            } else if let convertedAmountMinor = expense.convertedAmountMinor {
                totalMinor += convertedAmountMinor
            } else {
                missing.insert(expense.currencyCode)
                totalMinor += expense.amountMinor
            }
        }

        return WorkspaceTotals(
            currencyCode: currency,
            totalMinor: totalMinor,
            expenseCount: count,
            pendingCount: pendingCount,
            byCurrency: byCurrency,
            missingRates: missing.sorted()
        )
    }

    // MARK: - Tags

    @discardableResult
    public func createTag(
        workspaceID: UUID,
        name: String,
        colorHex: String = "#2F80ED",
        symbolName: String = "tag",
        now: Date = Date()
    ) throws -> WorkspaceTag {
        guard try workspace(id: workspaceID) != nil else {
            throw WorkspaceError.workspaceNotFound
        }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WorkspaceError.emptyTagName
        }

        if try tags(workspaceID: workspaceID).contains(where: {
            $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }) {
            throw WorkspaceError.duplicateTagName
        }

        let tag = WorkspaceTag(
            workspaceID: workspaceID,
            name: trimmed,
            colorHex: colorHex,
            symbolName: symbolName,
            createdAt: now,
            updatedAt: now
        )
        context.insert(tag)

        insertActivity(
            workspaceID: workspaceID,
            kind: .tagAdded,
            summary: "Added tag \(trimmed)",
            occurredAt: now
        )

        try save()
        return tag
    }

    public func tags(workspaceID: UUID) throws -> [WorkspaceTag] {
        let workspaceID = workspaceID
        return try context.fetch(
            FetchDescriptor<WorkspaceTag>(
                predicate: #Predicate { $0.workspaceID == workspaceID },
                sortBy: [SortDescriptor(\WorkspaceTag.name)]
            )
        )
    }

    /// Deleting a tag clears the scalar tagID on every expense first. No inverse
    /// relationship exists to do this implicitly.
    public func deleteTag(_ tag: WorkspaceTag, now: Date = Date()) throws {
        for expense in try context.fetch(FetchDescriptor<SharedExpense>())
        where expense.tagID == tag.id {
            expense.tagID = nil
            expense.updatedAt = now
        }

        insertActivity(
            workspaceID: tag.workspaceID,
            kind: .tagDeleted,
            summary: "Deleted tag \(tag.name)",
            occurredAt: now
        )

        context.delete(tag)
        try save()
    }

    // MARK: - Activity

    public func activity(workspaceID: UUID) throws -> [WorkspaceActivity] {
        let workspaceID = workspaceID
        return try context.fetch(
            FetchDescriptor<WorkspaceActivity>(
                predicate: #Predicate { $0.workspaceID == workspaceID },
                sortBy: [SortDescriptor(\WorkspaceActivity.occurredAt, order: .reverse)]
            )
        )
    }

    @discardableResult
    public func recordActivity(
        workspaceID: UUID,
        kind: WorkspaceActivityKind,
        actorParticipantID: UUID? = nil,
        actorDisplayName: String = "",
        summary: String,
        expenseID: UUID? = nil,
        metadataJSON: String = "",
        now: Date = Date()
    ) throws -> WorkspaceActivity {
        let activity = insertActivity(
            workspaceID: workspaceID,
            kind: kind,
            actorParticipantID: actorParticipantID,
            actorDisplayName: actorDisplayName,
            summary: summary,
            expenseID: expenseID,
            metadataJSON: metadataJSON,
            occurredAt: now
        )
        try save()
        return activity
    }

    // MARK: - Outbox

    @discardableResult
    public func enqueueOutbox(
        workspaceID: UUID,
        recordType: String,
        recordID: UUID,
        operation: WorkspaceOutboxOperation,
        payloadJSON: String = "",
        idempotencyKey: String? = nil,
        now: Date = Date()
    ) throws -> WorkspaceOutboxEntry {
        let key =
            idempotencyKey
            ?? WorkspaceDuplicateDetector.idempotencyKey(
                workspaceID: workspaceID,
                recordID: recordID,
                operation: operation
            )

        if let existing = try context.fetch(FetchDescriptor<WorkspaceOutboxEntry>()).first(where: {
            $0.workspaceID == workspaceID && $0.idempotencyKey == key
        }) {
            return existing
        }

        let entry = WorkspaceOutboxEntry(
            workspaceID: workspaceID,
            recordType: recordType,
            recordID: recordID,
            operation: operation,
            payloadJSON: payloadJSON,
            idempotencyKey: key,
            createdAt: now
        )
        context.insert(entry)
        try save()
        return entry
    }

    public func outbox(workspaceID: UUID) throws -> [WorkspaceOutboxEntry] {
        let workspaceID = workspaceID
        return try context.fetch(
            FetchDescriptor<WorkspaceOutboxEntry>(
                predicate: #Predicate { $0.workspaceID == workspaceID },
                sortBy: [SortDescriptor(\WorkspaceOutboxEntry.createdAt)]
            )
        )
    }

    public func removeOutboxEntry(_ entry: WorkspaceOutboxEntry) throws {
        context.delete(entry)
        try save()
    }

    // MARK: - Helpers

    @discardableResult
    private func insertActivity(
        workspaceID: UUID,
        kind: WorkspaceActivityKind,
        actorParticipantID: UUID? = nil,
        actorDisplayName: String = "",
        summary: String,
        expenseID: UUID? = nil,
        metadataJSON: String = "",
        occurredAt: Date
    ) -> WorkspaceActivity {
        let activity = WorkspaceActivity(
            workspaceID: workspaceID,
            kind: kind,
            actorParticipantID: actorParticipantID,
            actorDisplayName: actorDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
            summary: summary,
            expenseID: expenseID,
            metadataJSON: metadataJSON,
            occurredAt: occurredAt
        )
        context.insert(activity)
        return activity
    }

    private func save() throws {
        try context.save()
        ManotiNotifications.postDataChanged()
    }
}
