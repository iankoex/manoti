//
//  WorkspaceRecordMapper.swift
//  AppServices
//

import AppModels
import CloudKit
import CryptoKit
import Foundation

/// Explicit, field-by-field mapping between the workspace store and custom CKRecords.
///
/// This is an allowlist, not a reflection-based encoder. Local-only fields such as
/// `localLedgerEntryID`, conflict snapshots, share metadata, and transport bookkeeping never
/// leave the device. Values that are not named here have no CKRecord field at all.
nonisolated public enum WorkspaceRecordMapper {
    public static let workspaceRecordType = "Workspace"
    public static let expenseRecordType = "SharedExpense"
    public static let tagRecordType = "WorkspaceTag"
    public static let activityRecordType = "WorkspaceActivity"

    public static let workspaceRecordPrefix = "workspace-"
    public static let expenseRecordPrefix = "expense-"
    public static let tagRecordPrefix = "tag-"
    public static let activityRecordPrefix = "activity-"

    /// Every CKRecord field the transport is allowed to write, grouped by record type.
    ///
    /// Tests assert that a produced record contains only these keys. Keep additions here
    /// intentional and privacy-reviewed.
    public static let allowedFieldNames: [String: Set<String>] = [
        workspaceRecordType: [
            "name",
            "kindRaw",
            "currencyCode",
            "startDate",
            "endDate",
            "lifecycleRaw",
            "ownerParticipantID",
            "ownerDisplayName",
            "createdAt",
            "updatedAt",
            "schemaVersion",
        ],
        expenseRecordType: [
            "workspaceID",
            "amountMinor",
            "currencyCode",
            "convertedAmountMinor",
            "conversionRateScaled",
            "conversionRateDate",
            "occurredAt",
            "payee",
            "note",
            "tagID",
            "payerParticipantID",
            "payerDisplayName",
            "beneficiaryParticipantIDsJSON",
            "statusRaw",
            "isSoftDeleted",
            "deletedAt",
            "sourceRaw",
            "sourceReferenceHash",
            "dedupeKey",
            "createdByParticipantID",
            "createdByDisplayName",
            "createdAt",
            "updatedByParticipantID",
            "updatedByDisplayName",
            "updatedAt",
        ],
        tagRecordType: [
            "workspaceID",
            "name",
            "colorHex",
            "symbolName",
            "createdAt",
            "updatedAt",
        ],
        activityRecordType: [
            "workspaceID",
            "kindRaw",
            "actorParticipantID",
            "actorDisplayName",
            "summary",
            "expenseID",
            "metadataJSON",
            "occurredAt",
        ],
    ]

    /// Fields that must never be serialised, even if a future model adds them.
    ///
    /// The first group is local-only. The second group names personal-ledger concepts that
    /// a workspace record must never carry. The mapper does not read either group.
    public static let forbiddenFieldNames: Set<String> = [
        "localLedgerEntryID",
        "conflictStateRaw",
        "conflictSnapshotJSON",
        "lastSyncedAt",
        "pendingUploadCount",
        "lastSyncError",
        "syncStateRaw",
        "roleRaw",
        "zoneName",
        "zoneOwnerName",
        "shareRecordName",
        "shareURLString",
        "rawMessage",
        "messageSender",
        "externalRef",
        "counterpartRef",
        "confirmationRef",
        "confirmationSender",
        "confirmationText",
        "ingestPayee",
        "ingestFingerprint",
        "dedupeHash",
        "balanceAfterMinor",
        "account",
        "accountID",
        "accountIdentifier",
        "accountIdentifiers",
        "tags",
        "merchantMemory",
        "merchantAlias",
        "rules",
        "lines",
    ]

    // MARK: - Names and IDs

    public static func zoneName(forWorkspace id: UUID) -> String {
        "workspace-\(id.uuidString.lowercased())"
    }

    public static func workspaceID(fromZoneName name: String) -> UUID? {
        guard name.lowercased().hasPrefix(workspaceRecordPrefix) else {
            return nil
        }

        return UUID(uuidString: String(name.dropFirst(workspaceRecordPrefix.count)))
    }

    public static func recordName(forWorkspace id: UUID) -> String {
        "\(workspaceRecordPrefix)\(id.uuidString)"
    }

    public static func recordName(forExpense id: UUID) -> String {
        "\(expenseRecordPrefix)\(id.uuidString)"
    }

    public static func recordName(forTag id: UUID) -> String {
        "\(tagRecordPrefix)\(id.uuidString)"
    }

    public static func recordName(forActivity id: UUID) -> String {
        "\(activityRecordPrefix)\(id.uuidString)"
    }

    public static func workspaceID(fromRecordName name: String) -> UUID? {
        modelID(fromRecordName: name, prefix: workspaceRecordPrefix)
    }

    public static func expenseID(fromRecordName name: String) -> UUID? {
        modelID(fromRecordName: name, prefix: expenseRecordPrefix)
    }

    public static func tagID(fromRecordName name: String) -> UUID? {
        modelID(fromRecordName: name, prefix: tagRecordPrefix)
    }

    public static func activityID(fromRecordName name: String) -> UUID? {
        modelID(fromRecordName: name, prefix: activityRecordPrefix)
    }

    public static func modelID(fromRecordName name: String, prefix: String) -> UUID? {
        guard name.lowercased().hasPrefix(prefix.lowercased()) else {
            return nil
        }

        return UUID(uuidString: String(name.dropFirst(prefix.count)))
    }

    public static func workspaceRecordID(for id: UUID, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: recordName(forWorkspace: id), zoneID: zoneID)
    }

    public static func expenseRecordID(for id: UUID, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: recordName(forExpense: id), zoneID: zoneID)
    }

    public static func tagRecordID(for id: UUID, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: recordName(forTag: id), zoneID: zoneID)
    }

    public static func activityRecordID(for id: UUID, zoneID: CKRecordZone.ID) -> CKRecord.ID {
        CKRecord.ID(recordName: recordName(forActivity: id), zoneID: zoneID)
    }

    /// CloudKit participant IDs are opaque strings. A workspace membership still needs a
    /// stable UUID foreign key, so hash the opaque ID once and keep the original string in
    /// `userRecordName`.
    public static func stableParticipantUUID(from participantID: String) -> UUID {
        let digest = SHA256.hash(data: Data(participantID.utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80

        return UUID(
            uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3],
                bytes[4], bytes[5], bytes[6], bytes[7],
                bytes[8], bytes[9], bytes[10], bytes[11],
                bytes[12], bytes[13], bytes[14], bytes[15]
            )
        )
    }

    // MARK: - Workspace

    public static func record(for workspace: Workspace, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(
            recordType: workspaceRecordType,
            recordID: workspaceRecordID(for: workspace.id, zoneID: zoneID)
        )
        record["name"] = workspace.name
        record["kindRaw"] = workspace.kindRaw
        record["currencyCode"] = workspace.currencyCode
        set(record, "startDate", workspace.startDate)
        set(record, "endDate", workspace.endDate)
        record["lifecycleRaw"] = workspace.lifecycleRaw
        record["ownerParticipantID"] = workspace.ownerParticipantID.uuidString
        record["ownerDisplayName"] = workspace.ownerDisplayName
        record["createdAt"] = workspace.createdAt
        record["updatedAt"] = workspace.updatedAt
        record["schemaVersion"] = NSNumber(value: workspace.schemaVersion)
        return record
    }

    @discardableResult
    public static func apply(_ record: CKRecord, to workspace: Workspace) -> Bool {
        guard record.recordType == workspaceRecordType,
            workspaceID(fromRecordName: record.recordID.recordName) == workspace.id
        else {
            return false
        }

        workspace.name = string(record, "name") ?? workspace.name
        workspace.kindRaw = string(record, "kindRaw") ?? workspace.kindRaw
        workspace.currencyCode = (string(record, "currencyCode") ?? workspace.currencyCode).uppercased()
        workspace.startDate = date(record, "startDate")
        workspace.endDate = date(record, "endDate")
        workspace.lifecycleRaw = string(record, "lifecycleRaw") ?? workspace.lifecycleRaw
        if let ownerID = string(record, "ownerParticipantID").flatMap(UUID.init(uuidString:)) {
            workspace.ownerParticipantID = ownerID
        }
        workspace.ownerDisplayName = string(record, "ownerDisplayName") ?? workspace.ownerDisplayName
        workspace.createdAt = date(record, "createdAt") ?? workspace.createdAt
        workspace.updatedAt = date(record, "updatedAt") ?? workspace.updatedAt
        if let version = int64(record, "schemaVersion") {
            workspace.schemaVersion = Int(version)
        }

        return true
    }

    public static func makeWorkspace(from record: CKRecord) -> Workspace? {
        guard record.recordType == workspaceRecordType,
            let id = workspaceID(fromRecordName: record.recordID.recordName)
        else {
            return nil
        }

        let workspace = Workspace(
            id: id,
            name: string(record, "name") ?? "Shared workspace",
            kind: WorkspaceKind(rawValue: string(record, "kindRaw") ?? "") ?? .trip,
            currencyCode: string(record, "currencyCode") ?? CurrencyCatalog.defaultCurrency.code,
            startDate: date(record, "startDate"),
            endDate: date(record, "endDate"),
            lifecycle: WorkspaceLifecycle(rawValue: string(record, "lifecycleRaw") ?? "") ?? .active,
            role: .viewer,
            ownerParticipantID: string(record, "ownerParticipantID").flatMap(UUID.init(uuidString:)) ?? UUID(),
            ownerDisplayName: string(record, "ownerDisplayName") ?? "",
            createdAt: date(record, "createdAt") ?? Date(),
            updatedAt: date(record, "updatedAt") ?? Date()
        )
        if let version = int64(record, "schemaVersion") {
            workspace.schemaVersion = Int(version)
        }
        return workspace
    }

    public static func updatedAt(in record: CKRecord) -> Date? {
        date(record, "updatedAt") ?? date(record, "occurredAt")
    }

    // MARK: - Expense

    public static func record(for expense: SharedExpense, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(
            recordType: expenseRecordType,
            recordID: expenseRecordID(for: expense.id, zoneID: zoneID)
        )
        record["workspaceID"] = expense.workspaceID.uuidString
        record["amountMinor"] = NSNumber(value: expense.amountMinor)
        record["currencyCode"] = expense.currencyCode
        set(record, "convertedAmountMinor", expense.convertedAmountMinor)
        set(record, "conversionRateScaled", expense.conversionRateScaled)
        set(record, "conversionRateDate", expense.conversionRateDate)
        record["occurredAt"] = expense.occurredAt
        record["payee"] = expense.payee
        record["note"] = expense.note
        set(record, "tagID", expense.tagID?.uuidString)
        set(record, "payerParticipantID", expense.payerParticipantID?.uuidString)
        record["payerDisplayName"] = expense.payerDisplayName
        record["beneficiaryParticipantIDsJSON"] = expense.beneficiaryParticipantIDsJSON
        record["statusRaw"] = expense.statusRaw
        record["isSoftDeleted"] = NSNumber(value: expense.isSoftDeleted)
        set(record, "deletedAt", expense.deletedAt)
        record["sourceRaw"] = expense.sourceRaw
        record["sourceReferenceHash"] = expense.sourceReferenceHash
        record["dedupeKey"] = expense.dedupeKey
        set(record, "createdByParticipantID", expense.createdByParticipantID?.uuidString)
        record["createdByDisplayName"] = expense.createdByDisplayName
        record["createdAt"] = expense.createdAt
        set(record, "updatedByParticipantID", expense.updatedByParticipantID?.uuidString)
        record["updatedByDisplayName"] = expense.updatedByDisplayName
        record["updatedAt"] = expense.updatedAt
        return record
    }

    @discardableResult
    public static func apply(_ record: CKRecord, to expense: SharedExpense) -> Bool {
        guard record.recordType == expenseRecordType,
            expenseID(fromRecordName: record.recordID.recordName) == expense.id
        else {
            return false
        }

        expense.workspaceID = string(record, "workspaceID").flatMap(UUID.init(uuidString:)) ?? expense.workspaceID
        expense.amountMinor = int64(record, "amountMinor") ?? expense.amountMinor
        expense.currencyCode = (string(record, "currencyCode") ?? expense.currencyCode).uppercased()
        expense.convertedAmountMinor = int64(record, "convertedAmountMinor")
        expense.conversionRateScaled = int64(record, "conversionRateScaled")
        expense.conversionRateDate = date(record, "conversionRateDate")
        expense.occurredAt = date(record, "occurredAt") ?? expense.occurredAt
        expense.payee = string(record, "payee") ?? expense.payee
        expense.note = string(record, "note") ?? expense.note
        expense.tagID = string(record, "tagID").flatMap(UUID.init(uuidString:))
        expense.payerParticipantID = string(record, "payerParticipantID").flatMap(UUID.init(uuidString:))
        expense.payerDisplayName = string(record, "payerDisplayName") ?? expense.payerDisplayName
        expense.beneficiaryParticipantIDsJSON =
            string(record, "beneficiaryParticipantIDsJSON") ?? expense.beneficiaryParticipantIDsJSON
        expense.statusRaw = string(record, "statusRaw") ?? expense.statusRaw
        expense.isSoftDeleted = bool(record, "isSoftDeleted") ?? expense.isSoftDeleted
        expense.deletedAt = date(record, "deletedAt")
        expense.sourceRaw = string(record, "sourceRaw") ?? expense.sourceRaw
        expense.sourceReferenceHash =
            string(record, "sourceReferenceHash") ?? expense.sourceReferenceHash
        expense.dedupeKey = string(record, "dedupeKey") ?? expense.dedupeKey
        expense.createdByParticipantID = string(record, "createdByParticipantID").flatMap(UUID.init(uuidString:))
        expense.createdByDisplayName =
            string(record, "createdByDisplayName") ?? expense.createdByDisplayName
        expense.createdAt = date(record, "createdAt") ?? expense.createdAt
        expense.updatedByParticipantID = string(record, "updatedByParticipantID").flatMap(UUID.init(uuidString:))
        expense.updatedByDisplayName =
            string(record, "updatedByDisplayName") ?? expense.updatedByDisplayName
        expense.updatedAt = date(record, "updatedAt") ?? expense.updatedAt
        return true
    }

    public static func makeExpense(from record: CKRecord) -> SharedExpense? {
        guard record.recordType == expenseRecordType,
            let id = expenseID(fromRecordName: record.recordID.recordName),
            let workspaceID = string(record, "workspaceID").flatMap(UUID.init(uuidString:))
        else {
            return nil
        }

        let expense = SharedExpense(
            id: id,
            workspaceID: workspaceID,
            amountMinor: int64(record, "amountMinor") ?? 0,
            currencyCode: string(record, "currencyCode") ?? CurrencyCatalog.defaultCurrency.code,
            convertedAmountMinor: int64(record, "convertedAmountMinor"),
            conversionRateScaled: int64(record, "conversionRateScaled"),
            conversionRateDate: date(record, "conversionRateDate"),
            occurredAt: date(record, "occurredAt") ?? Date(),
            payee: string(record, "payee") ?? "",
            note: string(record, "note") ?? "",
            tagID: string(record, "tagID").flatMap(UUID.init(uuidString:)),
            payerParticipantID: string(record, "payerParticipantID").flatMap(UUID.init(uuidString:)),
            payerDisplayName: string(record, "payerDisplayName") ?? "",
            beneficiaryParticipantIDs: [],
            status: WorkspaceExpenseStatus(rawValue: string(record, "statusRaw") ?? "") ?? .confirmed,
            isSoftDeleted: bool(record, "isSoftDeleted") ?? false,
            deletedAt: date(record, "deletedAt"),
            source: WorkspaceExpenseSource(rawValue: string(record, "sourceRaw") ?? "") ?? .manual,
            sourceReferenceHash: string(record, "sourceReferenceHash") ?? "",
            dedupeKey: string(record, "dedupeKey") ?? "",
            createdByParticipantID: string(record, "createdByParticipantID").flatMap(UUID.init(uuidString:)),
            createdByDisplayName: string(record, "createdByDisplayName") ?? "",
            createdAt: date(record, "createdAt") ?? Date(),
            updatedByParticipantID: string(record, "updatedByParticipantID").flatMap(UUID.init(uuidString:)),
            updatedByDisplayName: string(record, "updatedByDisplayName") ?? "",
            updatedAt: date(record, "updatedAt") ?? Date()
        )
        // Beneficiaries are stored as a JSON string in both places, so copy it verbatim after
        // the initializer encodes the empty default. The sanitiser handles malformed JSON.
        expense.beneficiaryParticipantIDsJSON =
            string(record, "beneficiaryParticipantIDsJSON") ?? expense.beneficiaryParticipantIDsJSON
        return expense
    }

    // MARK: - Tag

    public static func record(for tag: WorkspaceTag, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(
            recordType: tagRecordType,
            recordID: tagRecordID(for: tag.id, zoneID: zoneID)
        )
        record["workspaceID"] = tag.workspaceID.uuidString
        record["name"] = tag.name
        record["colorHex"] = tag.colorHex
        record["symbolName"] = tag.symbolName
        record["createdAt"] = tag.createdAt
        record["updatedAt"] = tag.updatedAt
        return record
    }

    @discardableResult
    public static func apply(_ record: CKRecord, to tag: WorkspaceTag) -> Bool {
        guard record.recordType == tagRecordType,
            tagID(fromRecordName: record.recordID.recordName) == tag.id
        else {
            return false
        }

        tag.workspaceID = string(record, "workspaceID").flatMap(UUID.init(uuidString:)) ?? tag.workspaceID
        tag.name = string(record, "name") ?? tag.name
        tag.colorHex = string(record, "colorHex") ?? tag.colorHex
        tag.symbolName = string(record, "symbolName") ?? tag.symbolName
        tag.createdAt = date(record, "createdAt") ?? tag.createdAt
        tag.updatedAt = date(record, "updatedAt") ?? tag.updatedAt
        return true
    }

    public static func makeTag(from record: CKRecord) -> WorkspaceTag? {
        guard record.recordType == tagRecordType,
            let id = tagID(fromRecordName: record.recordID.recordName),
            let workspaceID = string(record, "workspaceID").flatMap(UUID.init(uuidString:))
        else {
            return nil
        }

        return WorkspaceTag(
            id: id,
            workspaceID: workspaceID,
            name: string(record, "name") ?? "",
            colorHex: string(record, "colorHex") ?? "#2F80ED",
            symbolName: string(record, "symbolName") ?? "tag",
            createdAt: date(record, "createdAt") ?? Date(),
            updatedAt: date(record, "updatedAt") ?? Date()
        )
    }

    // MARK: - Activity

    public static func record(for activity: WorkspaceActivity, zoneID: CKRecordZone.ID) -> CKRecord {
        let record = CKRecord(
            recordType: activityRecordType,
            recordID: activityRecordID(for: activity.id, zoneID: zoneID)
        )
        record["workspaceID"] = activity.workspaceID.uuidString
        record["kindRaw"] = activity.kindRaw
        set(record, "actorParticipantID", activity.actorParticipantID?.uuidString)
        record["actorDisplayName"] = activity.actorDisplayName
        record["summary"] = activity.summary
        set(record, "expenseID", activity.expenseID?.uuidString)
        record["metadataJSON"] = activity.metadataJSON
        record["occurredAt"] = activity.occurredAt
        return record
    }

    @discardableResult
    public static func apply(_ record: CKRecord, to activity: WorkspaceActivity) -> Bool {
        guard record.recordType == activityRecordType,
            activityID(fromRecordName: record.recordID.recordName) == activity.id
        else {
            return false
        }

        activity.workspaceID = string(record, "workspaceID").flatMap(UUID.init(uuidString:)) ?? activity.workspaceID
        activity.kindRaw = string(record, "kindRaw") ?? activity.kindRaw
        activity.actorParticipantID = string(record, "actorParticipantID").flatMap(UUID.init(uuidString:))
        activity.actorDisplayName = string(record, "actorDisplayName") ?? activity.actorDisplayName
        activity.summary = string(record, "summary") ?? activity.summary
        activity.expenseID = string(record, "expenseID").flatMap(UUID.init(uuidString:))
        activity.metadataJSON = string(record, "metadataJSON") ?? activity.metadataJSON
        activity.occurredAt = date(record, "occurredAt") ?? activity.occurredAt
        return true
    }

    public static func makeActivity(from record: CKRecord) -> WorkspaceActivity? {
        guard record.recordType == activityRecordType,
            let id = activityID(fromRecordName: record.recordID.recordName),
            let workspaceID = string(record, "workspaceID").flatMap(UUID.init(uuidString:))
        else {
            return nil
        }

        return WorkspaceActivity(
            id: id,
            workspaceID: workspaceID,
            kind: WorkspaceActivityKind(rawValue: string(record, "kindRaw") ?? "") ?? .workspaceUpdated,
            actorParticipantID: string(record, "actorParticipantID").flatMap(UUID.init(uuidString:)),
            actorDisplayName: string(record, "actorDisplayName") ?? "",
            summary: string(record, "summary") ?? "",
            expenseID: string(record, "expenseID").flatMap(UUID.init(uuidString:)),
            metadataJSON: string(record, "metadataJSON") ?? "",
            occurredAt: date(record, "occurredAt") ?? Date()
        )
    }

    // MARK: - Value helpers

    private static func set(_ record: CKRecord, _ key: String, _ value: String?) {
        if let value {
            record[key] = value
        } else {
            record.setObject(nil, forKey: key)
        }
    }

    private static func set(_ record: CKRecord, _ key: String, _ value: Int64?) {
        if let value {
            record[key] = NSNumber(value: value)
        } else {
            record.setObject(nil, forKey: key)
        }
    }

    private static func set(_ record: CKRecord, _ key: String, _ value: Date?) {
        if let value {
            record[key] = value
        } else {
            record.setObject(nil, forKey: key)
        }
    }

    private static func string(_ record: CKRecord, _ key: String) -> String? {
        record[key] as? String
    }

    private static func int64(_ record: CKRecord, _ key: String) -> Int64? {
        (record[key] as? NSNumber)?.int64Value
    }

    private static func bool(_ record: CKRecord, _ key: String) -> Bool? {
        (record[key] as? NSNumber)?.boolValue
    }

    private static func date(_ record: CKRecord, _ key: String) -> Date? {
        record[key] as? Date
    }
}
