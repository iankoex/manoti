//
//  WorkspaceRecordMapperTests.swift
//  ManotiTests
//

import CloudKit
import Foundation
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("Workspace record mapper")
struct WorkspaceRecordMapperTests {
    private let workspaceID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let ownerID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
    private let collaboratorID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
    private let expenseID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
    private let tagID = UUID(uuidString: "CCCCCCCC-CCCC-CCCC-CCCC-CCCCCCCCCCCC")!
    private let activityID = UUID(uuidString: "DDDDDDDD-DDDD-DDDD-DDDD-DDDDDDDDDDDD")!

    private var zoneID: CKRecordZone.ID {
        CKRecordZone.ID(
            zoneName: WorkspaceRecordMapper.zoneName(forWorkspace: workspaceID),
            ownerName: CKCurrentUserDefaultName
        )
    }

    private func makeWorkspace() -> Workspace {
        Workspace(
            id: workspaceID,
            name: "Kilifi trip",
            kind: .trip,
            currencyCode: "kes",
            startDate: Date(timeIntervalSince1970: 1_700_000_000),
            endDate: Date(timeIntervalSince1970: 1_700_500_000),
            lifecycle: .active,
            role: .owner,
            ownerParticipantID: ownerID,
            ownerDisplayName: "Amina",
            zoneName: "workspace-\(workspaceID.uuidString)",
            zoneOwnerName: CKCurrentUserDefaultName,
            shareRecordName: CKRecordNameZoneWideShare,
            shareURLString: "https://example.invalid/share",
            createdAt: Date(timeIntervalSince1970: 1_699_000_000),
            updatedAt: Date(timeIntervalSince1970: 1_699_500_000)
        )
    }

    private func makeExpense() -> SharedExpense {
        SharedExpense(
            id: expenseID,
            workspaceID: workspaceID,
            amountMinor: 12_500,
            currencyCode: "kes",
            convertedAmountMinor: 12_500,
            conversionRateScaled: 100_000_000,
            conversionRateDate: Date(timeIntervalSince1970: 1_699_400_000),
            occurredAt: Date(timeIntervalSince1970: 1_699_300_000),
            payee: "Bahari Grill",
            note: "Dinner",
            tagID: tagID,
            payerParticipantID: ownerID,
            payerDisplayName: "Amina",
            beneficiaryParticipantIDs: [ownerID, collaboratorID],
            status: .pending,
            isSoftDeleted: false,
            source: .personalLedger,
            sourceReferenceHash: "ref-hash",
            dedupeKey: "dedupe-key",
            createdByParticipantID: ownerID,
            createdByDisplayName: "Amina",
            createdAt: Date(timeIntervalSince1970: 1_699_300_000),
            updatedByParticipantID: collaboratorID,
            updatedByDisplayName: "Bilal",
            updatedAt: Date(timeIntervalSince1970: 1_699_350_000),
            localLedgerEntryID: UUID(),
            syncState: .pendingUpload,
            conflictState: .concurrentEdit,
            conflictSnapshotJSON: "{\"private\":true}"
        )
    }

    private func makeTag() -> WorkspaceTag {
        WorkspaceTag(
            id: tagID,
            workspaceID: workspaceID,
            name: "Food",
            colorHex: "#FF8800",
            symbolName: "fork.knife",
            createdAt: Date(timeIntervalSince1970: 1_699_200_000),
            updatedAt: Date(timeIntervalSince1970: 1_699_250_000)
        )
    }

    private func makeActivity() -> WorkspaceActivity {
        WorkspaceActivity(
            id: activityID,
            workspaceID: workspaceID,
            kind: .expenseAdded,
            actorParticipantID: ownerID,
            actorDisplayName: "Amina",
            summary: "Added Bahari Grill",
            expenseID: expenseID,
            metadataJSON: "{\"source\":\"manual\"}",
            occurredAt: Date(timeIntervalSince1970: 1_699_300_000)
        )
    }

    @Test("Every mapped record respects the allowlist and never carries forbidden fields")
    func allowlist() {
        let records = [
            WorkspaceRecordMapper.record(for: makeWorkspace(), zoneID: zoneID),
            WorkspaceRecordMapper.record(for: makeExpense(), zoneID: zoneID),
            WorkspaceRecordMapper.record(for: makeTag(), zoneID: zoneID),
            WorkspaceRecordMapper.record(for: makeActivity(), zoneID: zoneID),
        ]

        for record in records {
            let allowed = WorkspaceRecordMapper.allowedFieldNames[record.recordType] ?? []
            let keys = Set(record.allKeys())

            #expect(
                keys.isSubset(of: allowed), "Unexpected keys for \(record.recordType): \(keys.subtracting(allowed))")
            #expect(
                keys.isDisjoint(with: WorkspaceRecordMapper.forbiddenFieldNames),
                "Forbidden keys in \(record.recordType)")
        }
    }

    @Test("Workspace round-trips without role or share metadata")
    func workspaceRoundTrip() {
        let original = makeWorkspace()
        let record = WorkspaceRecordMapper.record(for: original, zoneID: zoneID)

        #expect(record.recordID.recordName == WorkspaceRecordMapper.recordName(forWorkspace: workspaceID))
        #expect(record.recordID.zoneID == zoneID)
        #expect(record["roleRaw"] == nil)
        #expect(record["zoneName"] == nil)
        #expect(record["shareRecordName"] == nil)
        #expect(record["shareURLString"] == nil)

        guard let imported = WorkspaceRecordMapper.makeWorkspace(from: record) else {
            Issue.record("Workspace record did not decode")
            return
        }

        #expect(imported.id == original.id)
        #expect(imported.name == original.name)
        #expect(imported.kind == original.kind)
        #expect(imported.currencyCode == "KES")
        #expect(imported.startDate == original.startDate)
        #expect(imported.endDate == original.endDate)
        #expect(imported.lifecycle == original.lifecycle)
        #expect(imported.ownerParticipantID == original.ownerParticipantID)
        #expect(imported.ownerDisplayName == original.ownerDisplayName)
        #expect(imported.createdAt == original.createdAt)
        #expect(imported.updatedAt == original.updatedAt)
        #expect(imported.schemaVersion == original.schemaVersion)
        // Role is the current device's relationship to the share, not shared record data.
        #expect(imported.role == .viewer)
    }

    @Test("Expense round-trips allowlisted values and drops local-only links and conflicts")
    func expenseRoundTrip() {
        let original = makeExpense()
        let record = WorkspaceRecordMapper.record(for: original, zoneID: zoneID)

        #expect(record["localLedgerEntryID"] == nil)
        #expect(record["conflictSnapshotJSON"] == nil)
        #expect(record["conflictStateRaw"] == nil)
        #expect(record["syncStateRaw"] == nil)

        guard let imported = WorkspaceRecordMapper.makeExpense(from: record) else {
            Issue.record("Expense record did not decode")
            return
        }

        #expect(imported.id == original.id)
        #expect(imported.workspaceID == original.workspaceID)
        #expect(imported.amountMinor == original.amountMinor)
        #expect(imported.currencyCode == "KES")
        #expect(imported.convertedAmountMinor == original.convertedAmountMinor)
        #expect(imported.conversionRateScaled == original.conversionRateScaled)
        #expect(imported.conversionRateDate == original.conversionRateDate)
        #expect(imported.occurredAt == original.occurredAt)
        #expect(imported.payee == original.payee)
        #expect(imported.note == original.note)
        #expect(imported.tagID == original.tagID)
        #expect(imported.payerParticipantID == original.payerParticipantID)
        #expect(imported.payerDisplayName == original.payerDisplayName)
        #expect(imported.beneficiaryParticipantIDs == original.beneficiaryParticipantIDs)
        #expect(imported.status == original.status)
        #expect(imported.source == original.source)
        #expect(imported.sourceReferenceHash == original.sourceReferenceHash)
        #expect(imported.dedupeKey == original.dedupeKey)
        #expect(imported.createdByParticipantID == original.createdByParticipantID)
        #expect(imported.createdByDisplayName == original.createdByDisplayName)
        #expect(imported.updatedByParticipantID == original.updatedByParticipantID)
        #expect(imported.updatedByDisplayName == original.updatedByDisplayName)
        #expect(imported.createdAt == original.createdAt)
        #expect(imported.updatedAt == original.updatedAt)
        #expect(imported.localLedgerEntryID == nil)
        #expect(imported.conflictSnapshotJSON.isEmpty)
        #expect(imported.conflictState == .none)
    }

    @Test("Tag and activity round-trip")
    func tagAndActivityRoundTrip() {
        let tagRecord = WorkspaceRecordMapper.record(for: makeTag(), zoneID: zoneID)
        let activityRecord = WorkspaceRecordMapper.record(for: makeActivity(), zoneID: zoneID)

        guard let tag = WorkspaceRecordMapper.makeTag(from: tagRecord),
            let activity = WorkspaceRecordMapper.makeActivity(from: activityRecord)
        else {
            Issue.record("Tag or activity record did not decode")
            return
        }

        #expect(tag.id == tagID)
        #expect(tag.workspaceID == workspaceID)
        #expect(tag.name == "Food")
        #expect(tag.colorHex == "#FF8800")
        #expect(tag.symbolName == "fork.knife")

        #expect(activity.id == activityID)
        #expect(activity.workspaceID == workspaceID)
        #expect(activity.kind == .expenseAdded)
        #expect(activity.actorParticipantID == ownerID)
        #expect(activity.actorDisplayName == "Amina")
        #expect(activity.summary == "Added Bahari Grill")
        #expect(activity.expenseID == expenseID)
        #expect(activity.metadataJSON == "{\"source\":\"manual\"}")
    }

    @Test("Record and zone names are stable and parse back to the model UUID")
    func stableNames() {
        #expect(
            WorkspaceRecordMapper.workspaceID(fromZoneName: WorkspaceRecordMapper.zoneName(forWorkspace: workspaceID))
                == workspaceID)
        #expect(
            WorkspaceRecordMapper.workspaceID(
                fromRecordName: WorkspaceRecordMapper.recordName(forWorkspace: workspaceID)) == workspaceID)
        #expect(
            WorkspaceRecordMapper.expenseID(fromRecordName: WorkspaceRecordMapper.recordName(forExpense: expenseID))
                == expenseID)
        #expect(WorkspaceRecordMapper.tagID(fromRecordName: WorkspaceRecordMapper.recordName(forTag: tagID)) == tagID)
        #expect(
            WorkspaceRecordMapper.activityID(fromRecordName: WorkspaceRecordMapper.recordName(forActivity: activityID))
                == activityID)
        #expect(WorkspaceRecordMapper.workspaceID(fromZoneName: "not-a-workspace") == nil)
    }

    @Test("Opaque participant IDs map to stable membership UUIDs")
    func stableParticipantIDs() {
        let first = WorkspaceRecordMapper.stableParticipantUUID(from: "_opaque-participant-id")
        let second = WorkspaceRecordMapper.stableParticipantUUID(from: "_opaque-participant-id")
        let other = WorkspaceRecordMapper.stableParticipantUUID(from: "_another-participant")

        #expect(first == second)
        #expect(first != other)
    }
}
