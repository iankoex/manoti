//
//  SharingTransport.swift
//  AppServices
//

import AppModels
import CloudKit
import Foundation

/// The CloudKit operations the Sharing Centre needs. The protocol exists so the service can
/// be tested without an iCloud account and so a future transport can replace CloudKit
/// without touching the local workspace store.
@MainActor
public protocol SharingTransport: AnyObject {
    var containerIdentifier: String { get }

    func availability() async -> SharingAvailability

    /// Creates a zone-wide share for an owned workspace, or returns the existing share.
    func createShare(for workspace: Workspace) async throws -> CKShare

    /// Fetches the share for an owned or joined workspace.
    func fetchShare(for workspace: Workspace) async throws -> CKShare

    /// Fetches participants as opaque IDs plus display names. Email, phone, and lookup info
    /// are never returned.
    func fetchParticipants(for workspace: Workspace) async throws -> [SharingParticipant]

    /// Uploads mapper-produced records to the workspace zone.
    func upload(records: [CKRecord], to workspace: Workspace) async throws

    /// Fetches zone changes since the persisted token, falling back to a full fetch when the
    /// token is missing or expired.
    func fetchChanges(for workspace: Workspace) async throws -> SharingZoneChanges

    /// Accepts a CKShare invitation and returns the accepted share.
    func acceptShare(_ metadata: CKShare.Metadata) async throws -> CKShare

    /// Revokes access by deleting the share. Local workspace data is untouched.
    func stopSharing(for workspace: Workspace) async throws

    /// Removes the current participant from the shared database.
    func leaveShare(for workspace: Workspace) async throws

    /// Removes another participant. Only the share owner may call this.
    func removeParticipant(participantID: String, from workspace: Workspace) async throws

    /// Installs the shared-database change subscription used to wake the app for imports.
    func installSharedDatabaseSubscription() async throws
}
