//
//  SharedExpense.swift
//  AppModels
//

import Foundation
import SwiftData

/// A deliberately published expense. It never owns or mirrors a personal LedgerEntry;
/// localLedgerEntryID is a local-only pointer the publishing participant keeps on their
/// own device. All other cross-record links are scalar UUIDs or JSON strings.
@Model
public final class SharedExpense {
    /// Fields that must never be serialised into a CKRecord or shown to other participants.
    public static let localOnlyFieldNames = ["localLedgerEntryID"]

    public var id: UUID = UUID()
    public var workspaceID: UUID = UUID()
    public var amountMinor: Int64 = 0
    public var currencyCode: String = CurrencyCatalog.defaultCurrency.code
    /// The display-currency amount captured when this record was created or reviewed.
    public var convertedAmountMinor: Int64?
    /// Rate stored as a scaled integer (rate x 10^8) to avoid floating-point drift.
    public var conversionRateScaled: Int64?
    public var conversionRateDate: Date?
    public var occurredAt: Date = Date()
    public var payee: String = ""
    public var note: String = ""
    public var tagID: UUID?
    public var payerParticipantID: UUID?
    public var payerDisplayName: String = ""
    /// JSON array of participant UUID strings. Parsed through beneficiaryParticipantIDs.
    public var beneficiaryParticipantIDsJSON: String = "[]"
    public var statusRaw: String = WorkspaceExpenseStatus.confirmed.rawValue
    public var isSoftDeleted: Bool = false
    public var deletedAt: Date?
    public var sourceRaw: String = WorkspaceExpenseSource.manual.rawValue
    /// A hash supplied by the publisher. The raw reference is never stored here.
    public var sourceReferenceHash: String = ""
    public var dedupeKey: String = ""
    public var createdByParticipantID: UUID?
    public var createdByDisplayName: String = ""
    public var createdAt: Date = Date()
    public var updatedByParticipantID: UUID?
    public var updatedByDisplayName: String = ""
    public var updatedAt: Date = Date()
    /// Local-only link back to the publisher's personal ledger entry.
    public var localLedgerEntryID: UUID?
    public var syncStateRaw: String = WorkspaceSyncState.pendingUpload.rawValue
    public var conflictStateRaw: String = WorkspaceConflictState.none.rawValue
    /// JSON snapshot used to preserve both sides of a conflict for review.
    public var conflictSnapshotJSON: String = ""
    public var lastSyncedAt: Date?

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        amountMinor: Int64,
        currencyCode: String = CurrencyCatalog.defaultCurrency.code,
        convertedAmountMinor: Int64? = nil,
        conversionRateScaled: Int64? = nil,
        conversionRateDate: Date? = nil,
        occurredAt: Date = Date(),
        payee: String = "",
        note: String = "",
        tagID: UUID? = nil,
        payerParticipantID: UUID? = nil,
        payerDisplayName: String = "",
        beneficiaryParticipantIDs: [UUID] = [],
        status: WorkspaceExpenseStatus = .confirmed,
        isSoftDeleted: Bool = false,
        deletedAt: Date? = nil,
        source: WorkspaceExpenseSource = .manual,
        sourceReferenceHash: String = "",
        dedupeKey: String = "",
        createdByParticipantID: UUID? = nil,
        createdByDisplayName: String = "",
        createdAt: Date = Date(),
        updatedByParticipantID: UUID? = nil,
        updatedByDisplayName: String = "",
        updatedAt: Date = Date(),
        localLedgerEntryID: UUID? = nil,
        syncState: WorkspaceSyncState = .pendingUpload,
        conflictState: WorkspaceConflictState = .none,
        conflictSnapshotJSON: String = "",
        lastSyncedAt: Date? = nil
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode.uppercased()
        self.convertedAmountMinor = convertedAmountMinor
        self.conversionRateScaled = conversionRateScaled
        self.conversionRateDate = conversionRateDate
        self.occurredAt = occurredAt
        self.payee = payee
        self.note = note
        self.tagID = tagID
        self.payerParticipantID = payerParticipantID
        self.payerDisplayName = payerDisplayName
        self.beneficiaryParticipantIDsJSON = WorkspaceJSONCoding.encodeUUIDs(beneficiaryParticipantIDs)
        self.statusRaw = status.rawValue
        self.isSoftDeleted = isSoftDeleted
        self.deletedAt = deletedAt
        self.sourceRaw = source.rawValue
        self.sourceReferenceHash = sourceReferenceHash
        self.dedupeKey = dedupeKey
        self.createdByParticipantID = createdByParticipantID
        self.createdByDisplayName = createdByDisplayName
        self.createdAt = createdAt
        self.updatedByParticipantID = updatedByParticipantID
        self.updatedByDisplayName = updatedByDisplayName
        self.updatedAt = updatedAt
        self.localLedgerEntryID = localLedgerEntryID
        self.syncStateRaw = syncState.rawValue
        self.conflictStateRaw = conflictState.rawValue
        self.conflictSnapshotJSON = conflictSnapshotJSON
        self.lastSyncedAt = lastSyncedAt
    }

    public var status: WorkspaceExpenseStatus {
        get { WorkspaceExpenseStatus(rawValue: statusRaw) ?? .confirmed }
        set { statusRaw = newValue.rawValue }
    }

    public var source: WorkspaceExpenseSource {
        get { WorkspaceExpenseSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    public var syncState: WorkspaceSyncState {
        get { WorkspaceSyncState(rawValue: syncStateRaw) ?? .pendingUpload }
        set { syncStateRaw = newValue.rawValue }
    }

    public var conflictState: WorkspaceConflictState {
        get { WorkspaceConflictState(rawValue: conflictStateRaw) ?? .none }
        set { conflictStateRaw = newValue.rawValue }
    }

    public var beneficiaryParticipantIDs: [UUID] {
        get { WorkspaceJSONCoding.decodeUUIDs(beneficiaryParticipantIDsJSON) }
        set { beneficiaryParticipantIDsJSON = WorkspaceJSONCoding.encodeUUIDs(newValue) }
    }

    public var isVisible: Bool {
        !isSoftDeleted && status != .removed
    }
}
