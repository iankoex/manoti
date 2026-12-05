//
//  UserNotificationCentering.swift
//  AppServices
//

import Foundation
import UserNotifications

/// A domain view of the system notification authorization and presentation settings.
///
/// The app should never treat its own switch as proof that iOS will show a banner. This value
/// is read from `UNNotificationSettings` every time the Notifications screen appears or the app
/// returns from iOS Settings.
nonisolated public struct NotificationAuthorizationState: Sendable, Equatable {
    public enum Status: String, Sendable, Equatable {
        case notDetermined
        case denied
        case authorized
        case provisional
        case ephemeral

        public var isAuthorized: Bool {
            self == .authorized || self == .provisional || self == .ephemeral
        }

        public var displayName: String {
            switch self {
                case .notDetermined: "Not requested"
                case .denied: "Denied"
                case .authorized: "Allowed"
                case .provisional: "Quiet delivery"
                case .ephemeral: "Temporary access"
            }
        }
    }

    public enum PreviewSetting: String, Sendable, Equatable {
        case always
        case whenAuthenticated
        case never
        case notSupported

        public var displayName: String {
            switch self {
                case .always: "Always"
                case .whenAuthenticated: "When unlocked"
                case .never: "Never"
                case .notSupported: "Not supported"
            }
        }
    }

    public var status: Status
    public var alertsEnabled: Bool
    public var soundsEnabled: Bool
    public var badgesEnabled: Bool
    public var notificationCenterEnabled: Bool
    public var lockScreenEnabled: Bool
    public var previews: PreviewSetting

    public init(
        status: Status = .notDetermined,
        alertsEnabled: Bool = false,
        soundsEnabled: Bool = false,
        badgesEnabled: Bool = false,
        notificationCenterEnabled: Bool = false,
        lockScreenEnabled: Bool = false,
        previews: PreviewSetting = .notSupported
    ) {
        self.status = status
        self.alertsEnabled = alertsEnabled
        self.soundsEnabled = soundsEnabled
        self.badgesEnabled = badgesEnabled
        self.notificationCenterEnabled = notificationCenterEnabled
        self.lockScreenEnabled = lockScreenEnabled
        self.previews = previews
    }

    public static let unknown = NotificationAuthorizationState()

    public var isAuthorized: Bool { status.isAuthorized }
}

/// A route a notification tap leaves behind for `ContentView` to consume.
nonisolated public enum ManotiNotificationRoute {
    public static let pendingRouteKey = "manoti.pendingRoute"
    public static let userInfoKey = "manoti.route"
    public static let home = "home"
    public static let inbox = "inbox"
    public static let review = "review"
    public static let entryPrefix = "entry:"

    public static func entry(_ entryID: UUID) -> String {
        entryPrefix + entryID.uuidString
    }
}

/// The small slice of `UNUserNotificationCenter` the service needs. A fake lets tests verify
/// scheduling without touching the system notification daemon.
nonisolated public protocol UserNotificationCentering {
    func requestAuthorization() async -> Bool
    func authorizationState() async -> NotificationAuthorizationState
    func add(_ request: UNNotificationRequest) async throws
    func pendingIdentifiers() async -> [String]
    func removePending(identifiers: [String]?)
    func deliveredIdentifiers() async -> [String]
    func removeDelivered(identifiers: [String]?)
}

extension UserNotificationCentering {
    /// Compatibility shim for callers that only need the authorization status.
    public func authorizationStatus() async -> UNAuthorizationStatus {
        switch await authorizationState().status {
            case .notDetermined: .notDetermined
            case .denied: .denied
            case .authorized: .authorized
            case .provisional: .provisional
            case .ephemeral:
                #if os(iOS)
                .ephemeral
                #else
                .notDetermined
                #endif
            @unknown default: .notDetermined
        }
    }
}
