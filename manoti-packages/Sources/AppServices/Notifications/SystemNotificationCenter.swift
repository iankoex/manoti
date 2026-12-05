//
//  SystemNotificationCenter.swift
//  AppServices
//

import Foundation
import UserNotifications

nonisolated public enum NotificationSchedulingError: Error, Equatable, Sendable {
    case notAuthorized
}

/// Local-notification delivery through `UNUserNotificationCenter`. No remote or push path
/// exists anywhere in Manoti.
nonisolated public struct SystemNotificationCenter: UserNotificationCentering {
    private let center: UNUserNotificationCenter

    public init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    public func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    public func authorizationState() async -> NotificationAuthorizationState {
        let settings = await center.notificationSettings()

        let status: NotificationAuthorizationState.Status =
            switch settings.authorizationStatus {
                case .notDetermined: .notDetermined
                case .denied: .denied
                case .authorized: .authorized
                case .provisional: .provisional
                #if os(iOS)
                    case .ephemeral: .ephemeral
                #endif
                @unknown default: .notDetermined
            }

        #if os(iOS)
        let previews: NotificationAuthorizationState.PreviewSetting =
            switch settings.showPreviewsSetting {
                case .always: .always
                case .whenAuthenticated: .whenAuthenticated
                case .never: .never
                @unknown default: .notSupported
            }
        #else
        let previews: NotificationAuthorizationState.PreviewSetting = .notSupported
        #endif

        return NotificationAuthorizationState(
            status: status,
            alertsEnabled: settings.alertSetting == .enabled,
            soundsEnabled: settings.soundSetting == .enabled,
            badgesEnabled: settings.badgeSetting == .enabled,
            notificationCenterEnabled: settings.notificationCenterSetting == .enabled,
            lockScreenEnabled: settings.lockScreenSetting == .enabled,
            previews: previews
        )
    }

    public func add(_ request: UNNotificationRequest) async throws {
        let settings = await center.notificationSettings()

        switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                break
            default:
                throw NotificationSchedulingError.notAuthorized
        }

        try await center.add(request)
    }

    public func pendingIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    public func removePending(identifiers: [String]?) {
        if let identifiers {
            center.removePendingNotificationRequests(withIdentifiers: identifiers)
        } else {
            center.removeAllPendingNotificationRequests()
        }
    }

    public func deliveredIdentifiers() async -> [String] {
        await center.deliveredNotifications().map(\.request.identifier)
    }

    public func removeDelivered(identifiers: [String]?) {
        if let identifiers {
            center.removeDeliveredNotifications(withIdentifiers: identifiers)
        } else {
            center.removeAllDeliveredNotifications()
        }
    }
}
