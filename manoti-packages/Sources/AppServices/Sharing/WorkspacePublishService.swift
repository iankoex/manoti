//
//  WorkspacePublishService.swift
//  AppServices
//

import AppModels
import Foundation
import Observation
import SwiftData

/// The fields a publisher may send to a workspace. This list is the single allowlist for
/// publishing: anything not named here remains in the personal ledger.
nonisolated public struct WorkspacePublishOptions: Equatable, Sendable {
    /// Notes can contain personal context, so they are excluded unless the person opts in.
    public var includeNote: Bool
    public var payerParticipantID: UUID?
    public var payerDisplayName: String
    public var beneficiaryParticipantIDs: [UUID]
    public var tagID: UUID?
    public var createdByParticipantID: UUID?
    public var createdByDisplayName: String
    /// A hash the caller explicitly chooses to publish for duplicate matching. The
    /// publisher never reads the personal entry's reference fields itself.
    public var sourceReferenceHash: String

    public init(
        includeNote: Bool = false,
        payerParticipantID: UUID? = nil,
        payerDisplayName: String = "",
        beneficiaryParticipantIDs: [UUID] = [],
        tagID: UUID? = nil,
        createdByParticipantID: UUID? = nil,
        createdByDisplayName: String = "",
        sourceReferenceHash: String = ""
    ) {
        self.includeNote = includeNote
        self.payerParticipantID = payerParticipantID
        self.payerDisplayName = payerDisplayName
        self.beneficiaryParticipantIDs = beneficiaryParticipantIDs
        self.tagID = tagID
        self.createdByParticipantID = createdByParticipantID
        self.createdByDisplayName = createdByDisplayName
        self.sourceReferenceHash = sourceReferenceHash
    }
}

/// A privacy review before publishing. It contains only allowlisted values, so it is safe
/// to render in a preview sheet or log at debug level.
nonisolated public struct WorkspacePublishPreview: Equatable, Sendable {
    public static let defaultSharedFieldNames = [
        "amountMinor",
        "currencyCode",
        "occurredAt",
        "payee",
        "note",
        "tagID",
        "payerParticipantID",
        "payerDisplayName",
        "beneficiaryParticipantIDs",
    ]

    /// The local ledger link exists only on the publisher's device.
    public static let localOnlyFieldNames = ["localLedgerEntryID"]

    public static let forbiddenFieldNames = [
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

    public let amountMinor: Int64
    public let currencyCode: String
    public let occurredAt: Date
    public let payee: String
    public let note: String
    public let tagID: UUID?
    public let payerParticipantID: UUID?
    public let payerDisplayName: String
    public let beneficiaryParticipantIDs: [UUID]
    public let localLedgerEntryID: UUID?

    public var sharedFieldNames: [String] {
        Self.defaultSharedFieldNames
    }

    public var excludedFieldNames: [String] {
        Self.forbiddenFieldNames + Self.localOnlyFieldNames
    }
}

/// Converts one personal LedgerEntry into a new workspace SharedExpense. It deliberately
/// reads only amount, currency, date, payee, and an explicitly opted-in note. Personal
/// messages, senders, references, accounts, tags and balances are never copied.
@Observable
public final class WorkspacePublishService {
    private let workspaceService: WorkspaceService

    public init(context: ModelContext) {
        self.workspaceService = WorkspaceService(context: context)
    }

    public func preview(
        for entry: LedgerEntry,
        options: WorkspacePublishOptions
    ) -> WorkspacePublishPreview {
        WorkspacePublishPreview(
            amountMinor: entry.amountMinor,
            currencyCode: entry.currencyCode,
            occurredAt: entry.occurredAt,
            payee: entry.payee.trimmingCharacters(in: .whitespacesAndNewlines),
            note: options.includeNote ? entry.note.trimmingCharacters(in: .whitespacesAndNewlines) : "",
            tagID: options.tagID,
            payerParticipantID: options.payerParticipantID,
            payerDisplayName: options.payerDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
            beneficiaryParticipantIDs: options.beneficiaryParticipantIDs,
            localLedgerEntryID: entry.id
        )
    }

    @discardableResult
    public func publish(
        _ entry: LedgerEntry,
        to workspaceID: UUID,
        options: WorkspacePublishOptions,
        now: Date = Date()
    ) throws -> SharedExpense {
        let preview = preview(for: entry, options: options)

        return try workspaceService.createExpense(
            workspaceID: workspaceID,
            amountMinor: preview.amountMinor,
            currencyCode: preview.currencyCode,
            occurredAt: preview.occurredAt,
            payee: preview.payee,
            note: preview.note,
            tagID: preview.tagID,
            payerParticipantID: preview.payerParticipantID,
            payerDisplayName: preview.payerDisplayName,
            beneficiaryParticipantIDs: preview.beneficiaryParticipantIDs,
            status: .confirmed,
            source: .personalLedger,
            sourceReferenceHash: options.sourceReferenceHash,
            createdByParticipantID: options.createdByParticipantID ?? preview.payerParticipantID,
            createdByDisplayName: options.createdByDisplayName.isEmpty
                ? preview.payerDisplayName
                : options.createdByDisplayName,
            localLedgerEntryID: entry.id,
            now: now
        )
    }
}
