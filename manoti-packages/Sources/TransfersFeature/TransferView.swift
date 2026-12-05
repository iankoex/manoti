//
//  TransferView.swift
//  TransfersFeature
//

import AppModels
import AppServices
import SwiftUI

/// Standalone transfer sheet for creating or editing a linked transfer.
public struct TransferView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountService.self) private var accountService
    @Environment(TransferService.self) private var transferService

    @State private var state: TransferFormState
    @State private var errorMessage: String?

    private let transfer: Transfer?

    public init(from account: Account? = nil) {
        self.transfer = nil
        _state = State(initialValue: TransferFormState(initialFrom: account?.id))
    }

    public init(transfer: Transfer, occurredAt: Date? = nil) {
        self.transfer = transfer
        _state = State(initialValue: TransferFormState(transfer: transfer, occurredAt: occurredAt))
    }

    public var body: some View {
        NavigationStack {
            TransferFormView(state: state)
                .navigationTitle(transfer == nil ? "Transfer" : "Edit transfer")
                .navigationBarTitleDisplayModeInlineCompat()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", action: dismiss.callAsFunction)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(transfer == nil ? "Save" : "Update", action: save)
                            .buttonStyle(.glassProminent)
                            .disabled(!state.canSave)
                    }
                }
                .alert(
                    "Could not save",
                    isPresented: Binding(
                        get: { errorMessage != nil },
                        set: { if !$0 { errorMessage = nil } }
                    )
                ) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorMessage ?? "")
                }
                .task {
                    state.reload(accountService: accountService)
                    state.selectDefaults()
                }
        }
    }

    private func save() {
        do {
            try state.save(transferService: transferService)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension View {
    @ViewBuilder
    fileprivate func navigationBarTitleDisplayModeInlineCompat() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
