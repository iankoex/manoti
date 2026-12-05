//
//  WorkspaceSchemaStoreTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels

@MainActor
@Suite("Workspace schema and store")
struct WorkspaceSchemaStoreTests {
    @Test("The workspace schema lists every workspace model")
    func schemaContents() {
        let expected: [any PersistentModel.Type] = [
            Workspace.self,
            WorkspaceMembership.self,
            SharedExpense.self,
            WorkspaceTag.self,
            WorkspaceActivity.self,
            WorkspaceOutboxEntry.self,
        ]

        #expect(WorkspaceSchema.models.count == expected.count)
        for type in expected {
            #expect(WorkspaceSchema.models.contains { $0 == type })
        }
    }

    @Test("An in-memory workspace container persists workspace records")
    func inMemoryRoundTrip() throws {
        let container = try WorkspaceStore.makeContainer(inMemory: true)
        let context = ModelContext(container)

        let workspace = Workspace(name: "Kilifi trip", kind: .trip, currencyCode: "KES")
        context.insert(workspace)

        let expense = SharedExpense(
            workspaceID: workspace.id,
            amountMinor: 12_500,
            currencyCode: "KES",
            occurredAt: Date(timeIntervalSince1970: 1_700_000_000),
            payee: "Bahari Grill"
        )
        context.insert(expense)
        try context.save()

        let workspaces = try context.fetch(FetchDescriptor<Workspace>())
        let expenses = try context.fetch(FetchDescriptor<SharedExpense>())

        #expect(workspaces.count == 1)
        #expect(workspaces.first?.name == "Kilifi trip")
        #expect(expenses.count == 1)
        #expect(expenses.first?.payee == "Bahari Grill")
    }

    @Test("The production workspace store lives in its own directory")
    func databaseLocation() {
        #expect(WorkspaceStore.databaseURL.lastPathComponent == "workspace.store")
        #expect(WorkspaceStore.databaseURL.deletingLastPathComponent().lastPathComponent == "Workspace")
    }

    @Test("The workspace directory is excluded from device backups")
    func backupExclusion() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkspaceStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let excluded = try WorkspaceStore.excludeFromBackup(at: directory)
        let values = try excluded.resourceValues(forKeys: [.isExcludedFromBackupKey])

        #expect(values.isExcludedFromBackup == true)
    }
}
