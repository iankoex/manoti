//
//  CloudKitSharingTransport.swift
//  AppServices
//

import AppModels
import CloudKit
import Foundation

/// The production CloudKit transport.
///
/// Each workspace gets one custom zone named `workspace-<uuid>` and one zone-wide CKShare
/// whose record name is `CKRecordNameZoneWideShare`. The owner writes through the private
/// database; an accepted participant reads and writes through the shared database. Shares
/// are invitation-only (`publicPermission == .none`).
@MainActor
public final class CloudKitSharingTransport: SharingTransport {
    public static let sharedSubscriptionID = "manoti-shared-database-changes"
    private static let sharedSubscriptionDefaultsKey = "manoti.sharing.sharedSubscription.v1"
    private static let changeTokenDefaultsPrefix = "manoti.sharing.changeToken."

    public let containerIdentifier: String

    private let container: CKContainer
    private let defaults: UserDefaults

    public init(
        containerIdentifier: String = AppStore.cloudKitContainerID,
        container: CKContainer? = nil,
        defaults: UserDefaults = .standard
    ) {
        self.containerIdentifier = containerIdentifier
        self.container = container ?? CKContainer(identifier: containerIdentifier)
        self.defaults = defaults
    }

    private var privateDatabase: CKDatabase {
        container.privateCloudDatabase
    }

    private var sharedDatabase: CKDatabase {
        container.sharedCloudDatabase
    }

    // MARK: - Availability

    public func availability() async -> SharingAvailability {
        do {
            switch try await container.accountStatus() {
                case .available:
                    return .available
                case .noAccount:
                    return .unavailable(.iCloudAccountRequired)
                case .restricted:
                    return .unavailable(.iCloudRestricted)
                case .temporarilyUnavailable:
                    return .unavailable(.iCloudTemporarilyUnavailable)
                case .couldNotDetermine:
                    return .unavailable(.iCloudStatusUnknown)
                @unknown default:
                    return .unavailable(.iCloudStatusUnknown)
            }
        } catch let error as CKError {
            switch error.code {
                case .networkUnavailable, .networkFailure:
                    return .unavailable(.network)
                case .notAuthenticated:
                    return .unavailable(.iCloudAccountRequired)
                case .managedAccountRestricted:
                    return .unavailable(.iCloudRestricted)
                case .accountTemporarilyUnavailable:
                    return .unavailable(.iCloudTemporarilyUnavailable)
                default:
                    return .unavailable(.failed(error.localizedDescription))
            }
        } catch {
            return .unavailable(.failed(error.localizedDescription))
        }
    }

    // MARK: - Share lifecycle

    public func createShare(for workspace: Workspace) async throws -> CKShare {
        if !workspace.shareRecordName.isEmpty {
            do {
                return try await fetchShare(for: workspace)
            } catch let error as SharingTransportError
                where error == .shareNotFound || error == .zoneUnavailable
            {
                // Stale local metadata: fall through and create a fresh share in the zone.
            }
        }

        let zoneID = zoneID(for: workspace)
        let zone = CKRecordZone(zoneID: zoneID)

        do {
            let existingZones = try await privateDatabase.allRecordZones()
            if !existingZones.contains(where: { $0.zoneID == zoneID }) {
                _ = try await privateDatabase.save(zone)
            }
        } catch {
            throw Self.map(error)
        }

        let share = CKShare(recordZoneID: zoneID)
        share[CKShare.SystemFieldKey.title] = workspace.name
        // Invitation-only. Manoti never offers a public link for financial workspaces.
        share.publicPermission = .none

        do {
            guard let saved = try await privateDatabase.save(share) as? CKShare else {
                throw SharingTransportError.invalidShare
            }
            return saved
        } catch {
            throw Self.map(error)
        }
    }

    public func fetchShare(for workspace: Workspace) async throws -> CKShare {
        let recordID = CKRecord.ID(
            recordName: workspace.shareRecordName.isEmpty
                ? CKRecordNameZoneWideShare
                : workspace.shareRecordName,
            zoneID: zoneID(for: workspace)
        )

        do {
            guard let share = try await database(for: workspace).record(for: recordID) as? CKShare else {
                throw SharingTransportError.invalidShare
            }
            return share
        } catch {
            throw Self.map(error)
        }
    }

    public func fetchParticipants(for workspace: Workspace) async throws -> [SharingParticipant] {
        let share = try await fetchShare(for: workspace)
        return Self.participants(from: share)
    }

    public func acceptShare(_ metadata: CKShare.Metadata) async throws -> CKShare {
        do {
            return try await container.accept(metadata)
        } catch {
            throw Self.map(error)
        }
    }

    public func stopSharing(for workspace: Workspace) async throws {
        let shareID = CKRecord.ID(
            recordName: workspace.shareRecordName.isEmpty
                ? CKRecordNameZoneWideShare
                : workspace.shareRecordName,
            zoneID: zoneID(for: workspace)
        )

        do {
            _ = try await privateDatabase.deleteRecord(withID: shareID)
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            // Already revoked, or the zone never reached the server. Stopping is idempotent.
        } catch {
            throw Self.map(error)
        }
    }

    public func leaveShare(for workspace: Workspace) async throws {
        let shareID = CKRecord.ID(
            recordName: workspace.shareRecordName.isEmpty
                ? CKRecordNameZoneWideShare
                : workspace.shareRecordName,
            zoneID: zoneID(for: workspace)
        )

        do {
            _ = try await sharedDatabase.deleteRecord(withID: shareID)
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            // The owner already removed this participant or stopped sharing.
        } catch {
            throw Self.map(error)
        }
    }

    public func removeParticipant(participantID: String, from workspace: Workspace) async throws {
        let share = try await fetchShare(for: workspace)

        guard let participant = share.participants.first(where: { $0.participantID == participantID }) else {
            throw SharingTransportError.participantNotFound
        }

        share.removeParticipant(participant)

        do {
            _ = try await privateDatabase.save(share)
        } catch {
            throw Self.map(error)
        }
    }

    // MARK: - Records

    public func upload(records: [CKRecord], to workspace: Workspace) async throws {
        guard !records.isEmpty else {
            return
        }

        do {
            let result = try await database(for: workspace).modifyRecords(
                saving: records,
                deleting: [],
                savePolicy: .allKeys,
                atomically: false
            )

            for value in result.saveResults.values {
                if case .failure(let error) = value {
                    throw Self.map(error)
                }
            }
        } catch {
            throw Self.map(error)
        }
    }

    public func fetchChanges(for workspace: Workspace) async throws -> SharingZoneChanges {
        let zoneID = zoneID(for: workspace)
        let database = database(for: workspace)
        let tokenKey = changeTokenKey(for: zoneID)

        var records: [CKRecord] = []
        var deletions: [CKRecord.ID] = []
        var token = loadChangeToken(forKey: tokenKey)
        var useFullFetch = token == nil

        do {
            while true {
                let result = try await database.recordZoneChanges(
                    inZoneWith: zoneID,
                    since: useFullFetch ? nil : token
                )

                for value in result.modificationResultsByID.values {
                    if case .success(let modification) = value {
                        records.append(modification.record)
                    }
                }

                deletions.append(contentsOf: result.deletions.map(\.recordID))
                token = result.changeToken
                useFullFetch = false

                if !result.moreComing {
                    break
                }
            }

            if let token {
                saveChangeToken(token, forKey: tokenKey)
            }

            return SharingZoneChanges(records: records, deletedRecordIDs: deletions)
        } catch let error as CKError where error.code == .changeTokenExpired {
            // The server invalidated the saved token. Retry from the beginning.
            do {
                var retriedRecords: [CKRecord] = []
                var retriedDeletions: [CKRecord.ID] = []
                var retriedToken: CKServerChangeToken?
                var firstPage = true

                while true {
                    let result = try await database.recordZoneChanges(
                        inZoneWith: zoneID,
                        since: firstPage ? nil : retriedToken
                    )
                    firstPage = false

                    for value in result.modificationResultsByID.values {
                        if case .success(let modification) = value {
                            retriedRecords.append(modification.record)
                        }
                    }
                    retriedDeletions.append(contentsOf: result.deletions.map(\.recordID))
                    retriedToken = result.changeToken

                    if !result.moreComing {
                        break
                    }
                }

                if let retriedToken {
                    saveChangeToken(retriedToken, forKey: tokenKey)
                }

                return SharingZoneChanges(
                    records: retriedRecords,
                    deletedRecordIDs: retriedDeletions
                )
            } catch {
                throw Self.map(error)
            }
        } catch {
            throw Self.map(error)
        }
    }

    public func installSharedDatabaseSubscription() async throws {
        guard !defaults.bool(forKey: Self.sharedSubscriptionDefaultsKey) else {
            return
        }

        let subscription = CKDatabaseSubscription(subscriptionID: Self.sharedSubscriptionID)
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info

        do {
            _ = try await sharedDatabase.save(subscription)
            defaults.set(true, forKey: Self.sharedSubscriptionDefaultsKey)
        } catch {
            throw Self.map(error)
        }
    }

    // MARK: - Mapping

    public static func participants(from share: CKShare) -> [SharingParticipant] {
        let currentUserID = share.currentUserParticipant?.participantID

        return share.participants.map { participant in
            let role: WorkspaceRole
            if participant.role == .owner {
                role = .owner
            } else {
                role = participant.permission == .readWrite ? .collaborator : .viewer
            }

            let permission: WorkspaceSharePermission =
                participant.permission == .readWrite ? .readWrite : .readOnly

            let acceptance: WorkspaceAcceptance
            switch participant.acceptanceStatus {
                case .accepted:
                    acceptance = .accepted
                case .pending:
                    acceptance = .pending
                case .removed:
                    acceptance = .removed
                case .unknown:
                    acceptance = .pending
                @unknown default:
                    acceptance = .pending
            }

            return SharingParticipant(
                id: participant.participantID,
                displayName: displayName(for: participant),
                role: role,
                permission: permission,
                acceptance: acceptance,
                isCurrentUser: participant.participantID == currentUserID
            )
        }
    }

    private static func displayName(for participant: CKShare.Participant) -> String {
        if let formatted = participant.userIdentity.nameComponents?.formatted(),
            !formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return formatted
        }

        return participant.role == .owner ? "Owner" : "Participant"
    }

    // MARK: - Database and zone helpers

    private func database(for workspace: Workspace) -> CKDatabase {
        workspace.role == .owner ? privateDatabase : sharedDatabase
    }

    private func zoneID(for workspace: Workspace) -> CKRecordZone.ID {
        CKRecordZone.ID(
            zoneName: workspace.zoneName.isEmpty
                ? WorkspaceRecordMapper.zoneName(forWorkspace: workspace.id)
                : workspace.zoneName,
            ownerName: workspace.zoneOwnerName.isEmpty
                ? CKCurrentUserDefaultName
                : workspace.zoneOwnerName
        )
    }

    private func changeTokenKey(for zoneID: CKRecordZone.ID) -> String {
        Self.changeTokenDefaultsPrefix + zoneID.zoneName + "." + zoneID.ownerName
    }

    private func loadChangeToken(forKey key: String) -> CKServerChangeToken? {
        guard let data = defaults.data(forKey: key) else {
            return nil
        }

        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    private func saveChangeToken(_ token: CKServerChangeToken, forKey key: String) {
        guard
            let data = try? NSKeyedArchiver.archivedData(
                withRootObject: token,
                requiringSecureCoding: true
            )
        else {
            return
        }

        defaults.set(data, forKey: key)
    }

    // MARK: - Error mapping

    public static func map(_ error: Error) -> SharingTransportError {
        if let sharingError = error as? SharingTransportError {
            return sharingError
        }

        guard let cloudKitError = error as? CKError else {
            return .unknown(error.localizedDescription)
        }

        switch cloudKitError.code {
            case .networkUnavailable, .networkFailure:
                return .networkUnavailable
            case .notAuthenticated:
                return .unavailable(.iCloudAccountRequired)
            case .quotaExceeded:
                return .quotaExceeded
            case .managedAccountRestricted:
                return .unavailable(.iCloudRestricted)
            case .accountTemporarilyUnavailable:
                return .unavailable(.iCloudTemporarilyUnavailable)
            case .zoneNotFound, .userDeletedZone:
                return .zoneUnavailable
            case .unknownItem:
                return .shareNotFound
            case .permissionFailure:
                return .permissionDenied
            case .tooManyParticipants, .alreadyShared:
                return .shareUnavailable
            default:
                return .unknown(cloudKitError.localizedDescription)
        }
    }
}
