//
//  CloudSharingView.swift
//  SharingFeature
//

import CloudKit
import SwiftUI

/// Wraps a freshly saved CKShare for the system sharing sheet. A new presentation value is
/// created each time because `UICloudSharingController` expects the share it will manage.
public struct CloudSharePresentation: Identifiable {
    public let id = UUID()
    public let share: CKShare
    public let title: String

    public init(share: CKShare, title: String) {
        self.share = share
        self.title = title
    }
}

#if os(iOS)
import UIKit

public struct CloudSharingView: UIViewControllerRepresentable {
    private let share: CKShare
    private let container: CKContainer
    private let title: String
    private let onError: (String) -> Void
    private let onStoppedSharing: () -> Void

    public init(
        presentation: CloudSharePresentation,
        container: CKContainer,
        onError: @escaping (String) -> Void,
        onStoppedSharing: @escaping () -> Void
    ) {
        self.share = presentation.share
        self.container = container
        self.title = presentation.title
        self.onError = onError
        self.onStoppedSharing = onStoppedSharing
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(title: title, onError: onError, onStoppedSharing: onStoppedSharing)
    }

    public func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(share: share, container: container)
        controller.delegate = context.coordinator
        // Invitation-only: never offer a public link for financial workspace data.
        controller.availablePermissions = [.allowPrivate, .allowReadOnly, .allowReadWrite]
        return controller
    }

    public func updateUIViewController(_ uiViewController: UICloudSharingController, context: Context) {}

    public final class Coordinator: NSObject, UICloudSharingControllerDelegate {
        private let title: String
        private let onError: (String) -> Void
        private let onStoppedSharing: () -> Void

        init(title: String, onError: @escaping (String) -> Void, onStoppedSharing: @escaping () -> Void) {
            self.title = title
            self.onError = onError
            self.onStoppedSharing = onStoppedSharing
        }

        public func itemTitle(for csc: UICloudSharingController) -> String? {
            title
        }

        public func itemType(for csc: UICloudSharingController) -> String? {
            "Manoti workspace"
        }

        public func cloudSharingController(
            _ csc: UICloudSharingController,
            failedToSaveShareWithError error: Error
        ) {
            onError(error.localizedDescription)
        }

        public func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
            onStoppedSharing()
        }
    }
}
#else
public struct CloudSharingView: View {
    public init(
        presentation: CloudSharePresentation,
        container: CKContainer,
        onError: @escaping (String) -> Void,
        onStoppedSharing: @escaping () -> Void
    ) {}

    public var body: some View {
        EmptyView()
    }
}
#endif
