//
//  IncreaseLoanFormView.swift
//  LoansFeature
//

import AppModels
import AppServices
import EntryFormFeature
import Modifiers
import SwiftUI

/// Sheet for adding principal to an existing loan. There is no upper cap, and a settled
/// loan can be increased (which reopens it).
public struct IncreaseLoanFormView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AccountService.self) private var accountService
    @Environment(LoanService.self) private var loanService
    @Environment(\.manotiAmountsHidden) private var amountsHidden

    @State private var state: IncreaseLoanFormState
    @State private var amountEntry: AmountEntryController
    @State private var errorMessage: String?
    @FocusState private var isNoteFocused: Bool

    /// Starts the amount keypad in the same frame the sheet appears.
    public init(loan: Loan) {
        let state = IncreaseLoanFormState(loan: loan)
        let controller = AmountEntryController()
        controller.begin(
            .amount,
            text: state.amountText,
            currency: loan.currency,
            allowsNegative: false
        )
        _state = State(initialValue: state)
        _amountEntry = State(initialValue: controller)
    }

    public var body: some View {
        @Bindable var state = state

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Outstanding")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        AmountText(
                            state.outstanding,
                            style: .system(size: 32, weight: .semibold, design: .rounded)
                        )
                    }

                    AmountEntryField(
                        controller: amountEntry,
                        amountText: $state.amountText,
                        feeText: $state.feeText,
                        currency: state.loan.currency,
                        allowsNegative: false,
                        onActivate: beginAmountEntry
                    )

                    if let preview = state.newOutstandingPreview {
                        FormCard {
                            HStack {
                                Text("New outstanding")

                                Spacer(minLength: 12)

                                Text(AmountMask.money(preview, hidden: amountsHidden))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .formRow()
                        }
                    }

                    AccountChipPicker(
                        title: state.loan.direction == .lent ? "From" : "Into",
                        accounts: state.eligibleAccounts,
                        selection: $state.selectedAccountID,
                        emptyMessage: "Add a \(state.loan.currency.code) account for this loan."
                    )

                    FormCard {
                        HStack {
                            Text("Date")

                            Spacer(minLength: 12)

                            DatePicker(
                                "",
                                selection: $state.occurredAt,
                                displayedComponents: .date
                            )
                            .labelsHidden()
                        }
                        .formRow()

                        Divider()
                            .padding(.leading, 14)

                        TextField("Optional note", text: $state.note, axis: .vertical)
                            .lineLimit(1...3)
                            .focused($isNoteFocused)
                            .formRow()
                    }

                    if let message = state.validationMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: isNoteFocused) { _, focused in
                if focused {
                    amountEntry.dismiss()
                }
            }
            .amountKeypad(
                controller: amountEntry,
                title: amountTitle(for:),
                onApply: { target, text in setAmountText(text, for: target) }
            )
            .navigationTitle("Increase loan")
            .navigationBarTitleDisplayModeInlineCompatIncrease()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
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
            }
        }
    }

    private func amountTitle(for target: AmountEntryController.Target) -> String {
        switch target {
            case .fee:
                return "Fee"
            default:
                return "Increase"
        }
    }

    private func amountText(for target: AmountEntryController.Target) -> String {
        switch target {
            case .fee:
                return state.feeText
            default:
                return state.amountText
        }
    }

    /// The keypad's calculator text is already sanitised, so it is written straight through.
    private func setAmountText(_ text: String, for target: AmountEntryController.Target) {
        switch target {
            case .amount:
                state.amountText = text
            case .fee:
                state.feeText = text
            default:
                break
        }
    }

    private func beginAmountEntry(_ target: AmountEntryController.Target) {
        guard amountEntry.active != target else {
            return
        }

        if let previous = amountEntry.finish(commit: true) {
            setAmountText(previous.1, for: previous.0)
        }

        isNoteFocused = false
        amountEntry.begin(
            target,
            text: amountText(for: target),
            currency: state.loan.currency,
            allowsNegative: false
        )
    }

    private func save() {
        do {
            try state.save(loanService: loanService)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

extension View {
    @ViewBuilder
    fileprivate func navigationBarTitleDisplayModeInlineCompatIncrease() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
