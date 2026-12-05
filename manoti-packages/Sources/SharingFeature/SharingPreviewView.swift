//
//  SharingPreviewView.swift
//  SharingFeature
//

import Modifiers
import SwiftUI

/// The privacy explanation shown before creating a space and on its detail screen.
///
/// It describes the sharing boundary for any kind of space without implying that anyone
/// else currently has access. Notes are workspace notes, not personal ledger notes.
public struct SharingPreviewView: View {
    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: ManotiSpacing.medium) {
            Label("Only this space is shared", systemImage: "lock.shield")
                .font(.subheadline.weight(.semibold))

            VStack(alignment: .leading, spacing: ManotiSpacing.small) {
                bullet("The space's name, plus dates and currency when you add them.")
                bullet("Expenses: amount, date, payee, note, payer and workspace tag.")
                bullet("Workspace tags, totals and which participant paid or added an expense.")
                bullet("Your personal accounts, messages, ledger and personal tags stay private.")
            }

            Text(
                "No one else can see this yet. When iCloud sharing is connected, people you invite to this space will see only the items listed above."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, ManotiSpacing.tiny)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ManotiSpacing.small) {
            Image(systemName: "circle.fill")
                .font(.system(size: 5))
                .foregroundStyle(.secondary)

            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
        }
    }
}

/// A compact status pill used in the Sharing Centre and workspace detail.
struct SharingStatusBadge: View {
    let text: String
    let isLocalOnly: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isLocalOnly ? "iphone" : "icloud")

            Text(text)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(isLocalOnly ? Color.secondary : Color.green)
        .padding(.horizontal, ManotiSpacing.small)
        .padding(.vertical, 3)
        .background(
            (isLocalOnly ? Color.secondary : Color.green).opacity(0.12),
            in: .capsule
        )
        .fixedSize(horizontal: true, vertical: false)
    }
}
