//
//  TransferFormView.swift
//  TransfersFeature
//

import AppModels
import EntryFormFeature
import Modifiers
import SwiftUI

private enum TransferField: Hashable {
    case note
}

/// Transfer form laid out like the expense and income forms: amount first, account chips,
/// then an optional details section. The shared amount components own the fields and keypad.
public struct TransferFormView: View {
    @Bindable private var state: TransferFormState
    @Environment(\.manotiAmountsHidden) private var amountsHidden
    @FocusState private var focusedField: TransferField?

    @State private var amountEntry: AmountEntryController

    public init(state: TransferFormState) {
        _state = Bindable(state)

        // Open in the same frame the transfer form appears, so switching from the payment
        // form does not remove the keypad for a frame before `.task` reopens it.
        let amountEntry = AmountEntryController()
        amountEntry.begin(
            .amount,
            text: state.amountText,
            currency: state.fromAccount?.currency ?? CurrencyCatalog.defaultCurrency,
            allowsNegative: false
        )
        _amountEntry = State(initialValue: amountEntry)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                amountDisplay

                AccountChipPicker(
                    title: "From",
                    accounts: state.activeAccounts,
                    selection: $state.fromID,
                    emptyMessage: "Add an account first."
                )

                AccountChipPicker(
                    title: "To",
                    accounts: state.activeAccounts,
                    selection: $state.toID,
                    disabledID: state.fromID,
                    emptyMessage: "Add another account to transfer to."
                )

                detailsSection

                if let preview = state.balancePreview {
                    balancePreview(preview)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .amountKeypad(
            controller: amountEntry,
            title: amountTitle(for:),
            onApply: { target, text in setAmountText(text, for: target) }
        )
        .onChange(of: state.fromID) { _, _ in
            if state.toID == state.fromID {
                state.toID = state.availableTargets.first?.id
            }

            // The fee is taken from the sending account, so both sides follow From.
            if let target = amountEntry.active, target == .amount || target == .fee {
                amountEntry.refreshCurrency(amountCurrency(for: target))
            }
        }
        .onChange(of: state.toID) { _, _ in
            if amountEntry.active == .received {
                amountEntry.refreshCurrency(amountCurrency(for: .received))
            }
        }
        .onChange(of: state.requiresConvertedAmount) { _, needsAmount in
            guard !needsAmount, amountEntry.active == .received else {
                return
            }

            if let finished = amountEntry.finish(commit: true) {
                setAmountText(finished.1, for: finished.0)
            } else {
                amountEntry.dismiss()
            }

            beginAmountEntry(.amount)
        }
        .onChange(of: focusedField) { _, field in
            guard field != nil else {
                return
            }

            amountEntry.dismiss()
        }
    }

    private var amountDisplay: some View {
        AmountEntryField(
            controller: amountEntry,
            amountText: $state.amountText,
            feeText: $state.feeText,
            currency: state.fromAccount?.currency ?? CurrencyCatalog.defaultCurrency,
            secondary: receivedAmountField,
            allowsNegative: false,
            onActivate: beginAmountEntry
        )
        .id("amount-anchor")
    }

    /// The received amount shares the trailing column with the fee, as it always has.
    private var receivedAmountField: AnyView? {
        guard state.requiresConvertedAmount else {
            return nil
        }

        return AnyView(
            SecondaryAmountField(
                label: "Received",
                text: $state.receivedText,
                currency: state.toAccount?.currency ?? CurrencyCatalog.defaultCurrency,
                isActive: amountEntry.active == .received,
                style: .capsule,
                onTap: { beginAmountEntry(.received) }
            )
        )
    }

    private func amountText(for target: AmountEntryController.Target) -> String {
        switch target {
            case .amount:
                return state.amountText
            case .fee:
                return state.feeText
            case .received:
                return state.receivedText
            case .counterpart, .line:
                return ""
        }
    }

    private func amountCurrency(for target: AmountEntryController.Target) -> Currency {
        switch target {
            case .received:
                return state.toAccount?.currency ?? CurrencyCatalog.defaultCurrency
            case .amount, .fee, .counterpart, .line:
                return state.fromAccount?.currency ?? CurrencyCatalog.defaultCurrency
        }
    }

    private func amountTitle(for target: AmountEntryController.Target) -> String {
        switch target {
            case .amount:
                return "Amount"
            case .fee:
                return "Fee"
            case .received:
                return "Received"
            case .counterpart, .line:
                return "Amount"
        }
    }

    private func setAmountText(_ text: String, for target: AmountEntryController.Target) {
        let sanitised = AmountEntry.sanitisedText(
            text,
            exponent: amountCurrency(for: target).exponent,
            allowsNegative: false
        )

        switch target {
            case .amount:
                state.amountText = sanitised
            case .fee:
                state.feeText = sanitised
            case .received:
                state.receivedText = sanitised
            case .counterpart, .line:
                return
        }
    }

    private func beginAmountEntry(_ target: AmountEntryController.Target) {
        guard amountEntry.active != target else {
            return
        }

        if let previous = amountEntry.finish(commit: true) {
            setAmountText(previous.1, for: previous.0)
        }

        focusedField = nil
        amountEntry.begin(
            target,
            text: amountText(for: target),
            currency: amountCurrency(for: target),
            allowsNegative: false
        )
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            FormCard {
                HStack {
                    Text("Date")
                        .font(.subheadline)

                    Spacer(minLength: 12)

                    DatePicker(
                        "",
                        selection: $state.occurredAt,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .labelsHidden()
                }
                .formRow()

                Divider()
                    .padding(.leading, 14)

                HStack(alignment: .top) {
                    Text("Note")
                        .font(.subheadline)

                    Spacer(minLength: 12)

                    TextField("Optional", text: $state.note, axis: .vertical)
                        .lineLimit(1...3)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedField, equals: .note)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }

    private func balancePreview(_ rows: [(name: String, balance: Money)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("After this transfer")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach(rows, id: \.name) { row in
                HStack {
                    Text(row.name)
                        .font(.subheadline)

                    Spacer()

                    Text(AmountMask.money(row.balance, hidden: amountsHidden))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(ManotiSpacing.regular)
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
    }
}
