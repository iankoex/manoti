//
//  WorkspaceStore.swift
//  AppModels
//

import Foundation
import SwiftData

/// Builds the workspace container from its own SQLite file, with CloudKit disabled.
///
/// SwiftData on this OS has no shared-database/CKShare support, so shared records must not
/// join the personal CloudKit container. The workspace store is local-only for now; the
/// future transport will read and write CKRecords directly.
public enum WorkspaceStore {
    public static let databaseFileName = "workspace.store"

    public static var databaseDirectoryURL: URL {
        let base =
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return
            base
            .appendingPathComponent("Manoti", isDirectory: true)
            .appendingPathComponent("Workspace", isDirectory: true)
    }

    public static var databaseURL: URL {
        databaseDirectoryURL.appendingPathComponent(databaseFileName)
    }

    public static func makeContainer(inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema(WorkspaceSchema.models)

        if inMemory {
            let configuration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
            return try ModelContainer(for: schema, configurations: [configuration])
        }

        let directory = databaseDirectoryURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = try excludeFromBackup(at: directory)

        let configuration = ModelConfiguration(
            schema: schema,
            url: databaseURL,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    /// Workspace rows can be rebuilt from CloudKit later, so they must not consume the
    /// user's device backup. Excluding the directory covers the SQLite file and its
    /// write-ahead companions.
    @discardableResult
    public static func excludeFromBackup(at url: URL) throws -> URL {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try mutableURL.setResourceValues(values)
        return mutableURL
    }
}
