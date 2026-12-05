//
//  SharingCentreView.swift
//  SharingFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

/// The Sharing Centre.
///
/// Workspaces are always usable locally; iCloud invitations and participant sync are
/// enabled only when the CloudKit transport reports availability.
public struct SharingCentreView: View {
    @Environment(WorkspaceService.self) private var workspaceService
    @Environment(SharingCentreService.self) private var sharingService

    @State private var workspaces: [Workspace] = []
    @State private var participantCounts: [UUID: Int] = [:]
    @State private var isCreating = false
    @State private var errorMessage: String?

    public init() {}

    public var body: some View {
        List {
            statusSection
            createdByYouSection
            sharedWithYouSection
        }
        .navigationTitle("Sharing")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if sharingService.isAvailable {
                    Button("Sync now", systemImage: "arrow.clockwise") {
                        syncAll()
                    }
                    .disabled(sharingService.isRefreshing)
                }

                Button(SharingCentreCopy.newSpaceTitle, systemImage: "plus") {
                    isCreating = true
                }
            }
        }
        .refreshable {
            await sharingService.refreshAvailability()
            await sharingService.refreshAll()
            reload()
        }
        .sheet(isPresented: $isCreating) {
            CreateWorkspaceView()
        }
        .alert(
            "Sharing problem",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onManotiDataChange { reload() }
        .task {
            await sharingService.refreshAvailability()
            reload()
        }
    }

    private var sections: WorkspaceListSections {
        WorkspaceListSections.make(
            from: workspaces.map {
                WorkspaceListEntry(
                    workspace: $0,
                    participantCount: participantCounts[$0.id] ?? 0
                )
            }
        )
    }

    private var statusSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(sharingService.isAvailable ? "iCloud sharing available" : "Local only — not shared")
                        .font(.subheadline.weight(.medium))
                    Text(statusDetail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: sharingService.isAvailable ? "icloud" : "iphone")
                    .foregroundStyle(.tint)
            }

            if sharingService.isAvailable, sharingService.isRefreshing {
                HStack(spacing: ManotiSpacing.small) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Syncing spaces…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text(statusFooter)
        }
    }

    private var statusDetail: String {
        if sharingService.isAvailable {
            return "Invite people from a space. Only items added to that space are shared."
        }

        if let explanation = sharingService.unavailableExplanation {
            return explanation
        }

        return "Spaces live only on this device until iCloud sharing is connected."
    }

    private var statusFooter: String {
        if sharingService.isAvailable {
            return "Participants see shared expenses, tags, totals and activity. Your personal ledger stays private."
        }

        return "Local spaces still work. Sharing actions stay disabled until iCloud is available."
    }

    private var createdByYouSection: some View {
        Section {
            if sections.createdByYou.isEmpty {
                emptyCreatedByYouState
            } else {
                ForEach(sections.createdByYou) { entry in
                    if let workspace = workspace(id: entry.id) {
                        NavigationLink {
                            WorkspaceDetailView(workspace: workspace)
                        } label: {
                            row(entry)
                        }
                    }
                }
            }
        } header: {
            Text(SharingCentreCopy.createdByYouTitle)
        } footer: {
            Text(SharingCentreCopy.createdByYouFooter)
        }
    }

    private var sharedWithYouSection: some View {
        Section {
            if sections.sharedWithYou.isEmpty {
                Label {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Nothing shared with you yet")
                            .font(.subheadline.weight(.medium))
                        Text("Spaces another person invites you to will appear here.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "person.2")
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(sections.sharedWithYou) { entry in
                    if let workspace = workspace(id: entry.id) {
                        NavigationLink {
                            WorkspaceDetailView(workspace: workspace)
                        } label: {
                            row(entry)
                        }
                    }
                }
            }
        } header: {
            Text(SharingCentreCopy.sharedWithYouTitle)
        } footer: {
            Text(SharingCentreCopy.sharedWithYouFooter)
        }
    }

    private var emptyCreatedByYouState: some View {
        VStack(alignment: .leading, spacing: ManotiSpacing.small) {
            Label("No spaces yet", systemImage: "rectangle.3.group")
                .font(.subheadline.weight(.medium))

            Text("Create a space to share expenses, tags, and activity with people you choose.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button(SharingCentreCopy.newSpaceTitle, systemImage: "plus") {
                isCreating = true
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, ManotiSpacing.tiny)
        }
        .padding(.vertical, ManotiSpacing.tiny)
    }

    private func row(_ entry: WorkspaceListEntry) -> some View {
        HStack(alignment: .center, spacing: ManotiSpacing.medium) {
            Image(systemName: entry.kind.symbolName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(entry.isLocalOnly ? Color.secondary : Color.accentColor)
                .frame(width: 32, height: 32)
                .background(
                    (entry.isLocalOnly ? Color.secondary : Color.accentColor).opacity(0.12),
                    in: .circle
                )

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Text(entry.detailLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(entry.participantLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: ManotiSpacing.small)

            SharingStatusBadge(text: entry.syncLabel, isLocalOnly: entry.isLocalOnly)
                .layoutPriority(1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(entry.accessibilityLabel)
    }

    private func workspace(id: UUID) -> Workspace? {
        workspaces.first { $0.id == id }
    }

    private func reload() {
        do {
            workspaces = try sharingService.visibleWorkspaces()

            var counts: [UUID: Int] = [:]
            for workspace in workspaces {
                counts[workspace.id] =
                    (try? workspaceService.memberships(workspaceID: workspace.id))?.count ?? 0
            }
            participantCounts = counts
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func syncAll() {
        Task {
            await sharingService.refreshAll()
            reload()

            if let error = sharingService.lastError {
                errorMessage = error
            }
        }
    }
}
