//
//  WorkspaceOutboxEntry.swift
//  AppModels
//

import Foundation
import SwiftData

/// A local queue item for the future CloudKit transport. Nothing in this layer uploads;
/// the entry exists so offline work and retries can be modelled safely.
@Model
public final class WorkspaceOutboxEntry {
    public var id: UUID = UUID()
    public var workspaceID: UUID = UUID()
    public var recordType: String = ""
    public var recordID: UUID = UUID()
    public var operationRaw: String = WorkspaceOutboxOperation.create.rawValue
    public var payloadJSON: String = ""
    public var idempotencyKey: String = ""
    public var attemptCount: Int = 0
    public var createdAt: Date = Date()
    public var lastAttemptAt: Date?
    public var lastError: String = ""

    public init(
        id: UUID = UUID(),
        workspaceID: UUID,
        recordType: String,
        recordID: UUID,
        operation: WorkspaceOutboxOperation = .create,
        payloadJSON: String = "",
        idempotencyKey: String,
        attemptCount: Int = 0,
        createdAt: Date = Date(),
        lastAttemptAt: Date? = nil,
        lastError: String = ""
    ) {
        self.id = id
        self.workspaceID = workspaceID
        self.recordType = recordType
        self.recordID = recordID
        self.operationRaw = operation.rawValue
        self.payloadJSON = payloadJSON
        self.idempotencyKey = idempotencyKey
        self.attemptCount = attemptCount
        self.createdAt = createdAt
        self.lastAttemptAt = lastAttemptAt
        self.lastError = lastError
    }

    public var operation: WorkspaceOutboxOperation {
        get { WorkspaceOutboxOperation(rawValue: operationRaw) ?? .create }
        set { operationRaw = newValue.rawValue }
    }
}
