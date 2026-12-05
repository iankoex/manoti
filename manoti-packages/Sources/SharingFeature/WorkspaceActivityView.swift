//
//  WorkspaceActivityView.swift
//  SharingFeature
//

import AppModels
import Modifiers
import SwiftUI

/// Append-only activity for a workspace. Rows are intentionally compact; opening an
/// expense is handled from the expense list rather than from history.
public struct WorkspaceActivityView: View {
    private let activity: [WorkspaceActivity]

    public init(activity: [WorkspaceActivity]) {
        self.activity = activity
    }

    public var body: some View {
        if activity.isEmpty {
            Text("No activity yet.")
                .foregroundStyle(.secondary)
        } else {
            ForEach(Array(activity.prefix(20)), id: \.id) { item in
                HStack(alignment: .firstTextBaseline, spacing: ManotiSpacing.medium) {
                    Image(systemName: symbol(for: item.kind))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tint)
                        .frame(width: 20)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.summary)
                            .font(.subheadline)

                        Text(caption(for: item))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func caption(for item: WorkspaceActivity) -> String {
        let actor = item.actorDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let date = item.occurredAt.formatted(date: .abbreviated, time: .shortened)

        return actor.isEmpty ? date : "\(actor) · \(date)"
    }

    private func symbol(for kind: WorkspaceActivityKind) -> String {
        switch kind {
            case .workspaceCreated: "rectangle.3.group"
            case .workspaceUpdated: "pencil"
            case .membershipAdded: "person.badge.plus"
            case .membershipRemoved: "person.badge.minus"
            case .expenseAdded: "plus.circle"
            case .expenseUpdated: "pencil.circle"
            case .expenseDeleted: "trash"
            case .tagAdded: "tag"
            case .tagDeleted: "tag.slash"
            case .sharingStopped: "person.2.slash"
        }
    }
}
