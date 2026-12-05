//
//  WorkspaceIdentityStore.swift
//  AppServices
//

import Foundation
import Observation

/// The local identity used when a person creates a workspace before iCloud sharing exists.
///
/// The participant UUID is generated once per installation and kept in UserDefaults. It is
/// deliberately local: the future CloudKit transport will replace it with a real
/// participant identity from CKShare. Until then every local workspace has exactly one
/// accepted owner membership with this identity.
@Observable
public final class WorkspaceIdentityStore {
    public static let participantIDDefaultsKey = "com.iankoex.manoti.sharing.participantID"
    public static let displayNameDefaultsKey = "com.iankoex.manoti.sharing.displayName"
    public static let defaultDisplayName = "Me"

    private let defaults: UserDefaults

    /// Stable for the lifetime of this installation unless the app's defaults are erased.
    public private(set) var participantID: UUID

    /// The name shown next to this person's contributions. Empty values resolve to "Me".
    public var displayName: String {
        didSet {
            defaults.set(displayName, forKey: Self.displayNameDefaultsKey)
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let storedID = defaults.string(forKey: Self.participantIDDefaultsKey),
            let id = UUID(uuidString: storedID)
        {
            participantID = id
        } else {
            let id = UUID()
            participantID = id
            defaults.set(id.uuidString, forKey: Self.participantIDDefaultsKey)
        }

        let storedName =
            defaults.string(forKey: Self.displayNameDefaultsKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        displayName = storedName.isEmpty ? Self.defaultDisplayName : storedName
    }

    /// A trimmed name suitable for attributing a workspace or expense.
    public var resolvedDisplayName: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultDisplayName : trimmed
    }
}
