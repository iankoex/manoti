//
//  SharingTransportTypes.swift
//  AppServices
//

import AppModels
import CloudKit
import Foundation

/// Whether the CloudKit sharing transport can be used right now.
///
/// Local workspaces remain fully usable when sharing is unavailable; the Sharing Centre uses
/// this value only to enable or explain the sharing actions.
nonisolated public enum SharingAvailability: Equatable, Sendable {
    case available
    case unavailable(SharingUnavailableReason)

    public var isAvailable: Bool {
        self == .available
    }

    /// A short, user-facing reason suitable for a disabled-action footer.
    public var explanation: String? {
        guard case .unavailable(let reason) = self else {
            return nil
        }

        return reason.explanation
    }
}

nonisolated public enum SharingUnavailableReason: Equatable, Sendable {
    case notChecked
    case iCloudAccountRequired
    case iCloudRestricted
    case iCloudTemporarilyUnavailable
    case iCloudStatusUnknown
    case network
    case transportNotConfigured
    case failed(String)

    public var explanation: String {
        switch self {
            case .notChecked:
                return "Checking whether iCloud sharing is available."
            case .iCloudAccountRequired:
                return "Sign in to iCloud in the Settings app to share a workspace."
            case .iCloudRestricted:
                return "iCloud is restricted on this device, so workspaces stay on this device."
            case .iCloudTemporarilyUnavailable:
                return "iCloud is temporarily unavailable. Try again in a moment."
            case .iCloudStatusUnknown:
                return "Manoti could not determine whether iCloud is available."
            case .network:
                return "Connect to the internet to invite people or sync a shared workspace."
            case .transportNotConfigured:
                return "Sharing is not available in this build."
            case .failed(let message):
                return message
        }
    }
}

/// Typed failures from the sharing transport.
///
/// CloudKit errors are deliberately collapsed into a small set so the UI can explain the
/// problem without leaking a raw NSError. No public-link error case exists: Manoti never
/// creates a public share.
nonisolated public enum SharingTransportError: Error, Equatable, Sendable {
    case unavailable(SharingUnavailableReason)
    case networkUnavailable
    case quotaExceeded
    case shareUnavailable
    case shareNotFound
    case notShareOwner
    case participantNotFound
    case invalidShare
    case permissionDenied
    case zoneUnavailable
    case unknown(String)
}

extension SharingTransportError: LocalizedError {
    public var errorDescription: String? {
        switch self {
            case .unavailable(let reason):
                return reason.explanation
            case .networkUnavailable:
                return "Connect to the internet and try again."
            case .quotaExceeded:
                return "Your iCloud storage is full. Free up space before sharing this workspace."
            case .shareUnavailable:
                return "This workspace could not be shared. Try again later."
            case .shareNotFound:
                return "This workspace is not shared yet."
            case .notShareOwner:
                return "Only the owner can manage who has access."
            case .participantNotFound:
                return "That participant is no longer in the share."
            case .invalidShare:
                return "This invitation is not a Manoti workspace."
            case .permissionDenied:
                return "iCloud did not allow this sharing action."
            case .zoneUnavailable:
                return "The shared workspace is no longer available in iCloud."
            case .unknown(let message):
                return message
        }
    }
}

/// A participant as exposed to the local workspace store.
///
/// `id` is CloudKit's opaque participant ID. No email address, phone number, or lookup info
/// is ever read or stored.
nonisolated public struct SharingParticipant: Identifiable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let role: WorkspaceRole
    public let permission: WorkspaceSharePermission
    public let acceptance: WorkspaceAcceptance
    public let isCurrentUser: Bool

    public init(
        id: String,
        displayName: String,
        role: WorkspaceRole,
        permission: WorkspaceSharePermission,
        acceptance: WorkspaceAcceptance,
        isCurrentUser: Bool
    ) {
        self.id = id
        self.displayName = displayName
        self.role = role
        self.permission = permission
        self.acceptance = acceptance
        self.isCurrentUser = isCurrentUser
    }
}

/// The records and deletions returned by a zone fetch.
nonisolated public struct SharingZoneChanges: Sendable {
    public let records: [CKRecord]
    public let deletedRecordIDs: [CKRecord.ID]

    public init(records: [CKRecord], deletedRecordIDs: [CKRecord.ID] = []) {
        self.records = records
        self.deletedRecordIDs = deletedRecordIDs
    }

    public var isEmpty: Bool {
        records.isEmpty && deletedRecordIDs.isEmpty
    }
}
