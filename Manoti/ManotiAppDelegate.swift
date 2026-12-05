//
//  ManotiAppDelegate.swift
//  Manoti
//

#if os(iOS)
import AppModels
import AppServices
import CloudKit
import SwiftData
import SwiftUI

/// Minimal scene delegate for CloudKit share acceptance.
///
/// SwiftUI still owns the window and its scene lifecycle. This delegate exists only because
/// Apple's scene-based share callback cannot be delivered to the app delegate.
@MainActor
final class ManotiSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        SharingRuntime.shared.accept(cloudKitShareMetadata)
    }
}

/// Handles CloudKit's silent push and installs the best-effort database subscription.
///
/// The subscription only covers changes synced from another device. It never replaces
/// local scheduling: Shortcut writes schedule their own notifications immediately.
final class ManotiAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Register here rather than in the composition root: a background App Intent can run
        // before `AppRoot` is constructed, and BackgroundTasks rejects handlers registered after
        // launch completes. Registration is idempotent, so AppRoot may still call it.
        if let container = AppStore.container() {
            AppBackgroundScheduler.register(container: container)
        }

        Task { await ManotiCloudSubscriptions.installIfNeeded() }
        Task { @MainActor in
            // The sharing transport also installs this when it becomes available; doing it
            // here covers a launch that happens before the Sharing Centre is opened.
            try? await CloudKitSharingTransport().installSharedDatabaseSubscription()
        }
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        // A cold launch from an invitation delivers metadata here.
        if let metadata = options.cloudKitShareMetadata {
            SharingRuntime.shared.accept(metadata)
        }

        // Apple's SwiftUI pattern: return a fresh configuration with only our delegate
        // class. Returning SwiftUI's existing configuration installs its internal scene
        // delegate twice and can recurse.
        let configuration = UISceneConfiguration(
            name: nil,
            sessionRole: connectingSceneSession.role
        )
        if connectingSceneSession.role == .windowApplication {
            configuration.delegateClass = ManotiSceneDelegate.self
        }
        return configuration
    }

    // Fallback for a share invitation accepted while the app is not running. Scene-based
    // apps can also receive this through their scene delegate, but Manoti must not replace
    // SwiftUI's scene delegate: doing so destroys the window. This callback plus the share
    // URL handling below is the supported non-destructive path.
    func application(
        _ application: UIApplication,
        userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata
    ) {
        SharingRuntime.shared.accept(cloudKitShareMetadata)
    }

    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        // Shared-database changes are participant workspace sync. Route them away from the
        // personal private-database maintenance pipeline.
        if let notification = CKNotification(fromRemoteNotificationDictionary: userInfo)
            as? CKDatabaseNotification,
            notification.databaseScope == .shared
        {
            Task { @MainActor in
                await SharingRuntime.shared.handleSharedDatabaseNotification()
                completionHandler(.newData)
            }
            return
        }

        Task { @MainActor in
            guard let container = AppStore.container() else {
                completionHandler(.noData)
                return
            }

            // A silent push can arrive while the app is inactive, so run the pipeline on a
            // private background context instead of the main one.
            await MaintenanceWorker(modelContainer: container)
                .runAfterWrite(promptForNotifications: false)
            completionHandler(.newData)
        }
    }
}

@MainActor
enum ManotiCloudSubscriptions {
    private static let installedKey = "manoti.cloudSubscription.v1"

    static func installIfNeeded() async {
        guard !UserDefaults.standard.bool(forKey: installedKey) else {
            return
        }

        let container = CKContainer(identifier: AppStore.cloudKitContainerID)
        let subscription = CKDatabaseSubscription(subscriptionID: "manoti-database-changes")
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info

        do {
            _ = try await container.privateCloudDatabase.save(subscription)
            UserDefaults.standard.set(true, forKey: installedKey)
        } catch {
            // No iCloud account, or a transient failure. Try again next launch.
        }
    }
}
#endif
