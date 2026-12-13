//
//  AccountChipPicker.swift
//  EntryFormFeature
//

import AppModels
import Modifiers
import SwiftUI

/// A titled horizontal row of account chips, used to pick one account for a form field.
public struct AccountChipPicker: View {
    private let title: String
    private let accounts: [Account]
    private let selection: Binding<UUID?>
    private let disabledID: UUID?
    private let emptyMessage: String

    public init(
        title: String,
        accounts: [Account],
        selection: Binding<UUID?>,
        disabledID: UUID? = nil,
        emptyMessage: String
    ) {
        self.title = title
        self.accounts = accounts
        self.selection = selection
        self.disabledID = disabledID
        self.emptyMessage = emptyMessage
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if accounts.isEmpty {
                Text(emptyMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(accounts) { account in
                            let isDisabled = account.id == disabledID

                            AccountChip(
                                account: account,
                                isSelected: selection.wrappedValue == account.id
                            )
                            .opacity(isDisabled ? 0.35 : 1)
                            .disabled(isDisabled)
                            .allowsHitTesting(!isDisabled)
                            .onTapGesture {
                                guard !isDisabled else {
                                    return
                                }

                                selection.wrappedValue = account.id
                            }
                            .accessibilityHint(
                                isDisabled ? "Already selected on the other side." : ""
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }
}
