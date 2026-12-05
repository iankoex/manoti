//
//  SharingRuntime.swift
//  AppServices
//

import AppModels
import CloudKit
import Foundation

/// A small bridge between UIKit scene/app lifecycle callbacks and the app's composition
/// root. AppRoot installs the service once; a share acceptance that arrives earlier is
/// buffered rather than dropped.
@MainActor
public final class SharingRuntime {
    public static let shared = SharingRuntime()

    public private(set) var lastError: String?
    public private(set) var lastAcceptedWorkspaceID: UUID?

    private var service: SharingCentreService?
    private var pendingMetadata: [CKShare.Metadata] = []
    private var isProcessing = false

    private init() {}

    public func configure(_ service: SharingCentreService) {
        self.service = service
        Task { await self.processPending() }
    }

    /// Called from the scene delegate or from `configurationForConnecting` for a cold launch.
    public func accept(_ metadata: CKShare.Metadata) {
        pendingMetadata.append(metadata)
        Task { await self.processPending() }
    }

    /// Routes a shared-database silent push to the participant sync path only.
    public func handleSharedDatabaseNotification() async {
        guard let service else {
            return
        }

        await service.refreshAvailability()
        guard service.isAvailable else {
            return
        }

        await service.refreshJoinedWorkspaces()
    }

    private func processPending() async {
        guard !isProcessing, let service else {
            return
        }

        isProcessing = true
        defer { isProcessing = false }

        while !pendingMetadata.isEmpty {
            let metadata = pendingMetadata.removeFirst()

            do {
                let workspace = try await service.acceptShare(metadata)
                lastAcceptedWorkspaceID = workspace.id
                lastError = nil
            } catch {
                lastError = error.localizedDescription
            }
        }
    }
}
