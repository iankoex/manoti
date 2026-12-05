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

private enum TransferAmountTarget: Hashable {
    case amount
    case fee
    case received
}

/// Transfer form laid out like the expense and income forms: amount first, account chips,
/// then an optional details section. The shared calculator keypad edits the amount fields.
public struct TransferFormView: View {
    @Bindable private var state: TransferFormState
    @Environment(\.manotiAmountsHidden) private var amountsHidden
    @FocusState private var focusedField: TransferField?

    @State private var activeAmount: TransferAmountTarget?
    @State private var calculator = AmountCalculator(
        text: "",
        currency: CurrencyCatalog.defaultCurrency
    )
    @State private var calculatorInitialText = ""

    public init(state: TransferFormState) {
        _state = Bindable(state)
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                amountDisplay
                accountPicker(
                    title: "From",
                    accounts: state.activeAccounts,
                    selection: $state.fromID
                )
                accountPicker(
                    title: "To",
                    accounts: state.availableTargets,
                    selection: $state.toID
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
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let target = activeAmount {
                CalculatorKeypad(
                    title: amountTitle(for: target),
                    calculator: $calculator,
                    onCancel: cancelAmountEntry,
                    onConfirm: commitAmountEntry
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .task {
            beginAmountEntry(.amount)
        }
        .onChange(of: state.fromID) { _, _ in
            if state.toID == state.fromID {
                state.toID = state.availableTargets.first?.id
            }

            if let active = activeAmount, active != .received {
                activeAmount = nil
                beginAmountEntry(active)
            }
        }
        .onChange(of: state.toID) { _, _ in
            if activeAmount == .received {
                activeAmount = nil
                beginAmountEntry(.received)
            }
        }
        .onChange(of: state.requiresConvertedAmount) { _, needsAmount in
            if !needsAmount, activeAmount == .received {
                activeAmount = nil
                beginAmountEntry(.amount)
            }
        }
        .onChange(of: calculator.formText) { _, _ in
            guard let target = activeAmount, calculator.errorMessage == nil else {
                return
            }

            setAmountText(calculator.formText, for: target)
        }
        .onChange(of: focusedField) { _, field in
            if field != nil, activeAmount != nil {
                finishActiveAmount(commit: true)
            }
        }
        .animation(.snappy(duration: 0.25), value: activeAmount)
    }

    private var amountDisplay: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.fromAccount?.currency.code ?? CurrencyCatalog.defaultCurrency.code)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Button {
                    beginAmountEntry(.amount)
                } label: {
                    Text(amountText(state.amountText))
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .overlay(alignment: .bottom) {
                            if activeAmount == .amount {
                                Rectangle()
                                    .frame(height: 2)
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Amount")
                .accessibilityValue(amountText(state.amountText))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 8) {
                compactAmountButton(title: "Fee", text: state.feeText, target: .fee)

                if state.requiresConvertedAmount {
                    compactAmountButton(title: "Received", text: state.receivedText, target: .received)
                }
            }
        }
        .id("amount-anchor")
    }

    private func compactAmountButton(
        title: String,
        text: String,
        target: TransferAmountTarget
    ) -> some View {
        let isActive = activeAmount == target
        let value = amountText(text)

        return Button {
            beginAmountEntry(target)
        } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text(value)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .frame(minWidth: 34, alignment: .trailing)
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 36)
            .background(
                isActive ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.10),
                in: .capsule
            )
            .overlay {
                Capsule()
                    .strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 1.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(value)")
    }

    private func amountText(_ text: String) -> String {
        text.isEmpty ? "0" : AmountEntry.groupedText(text)
    }

    private func amountText(for target: TransferAmountTarget) -> String {
        switch target {
            case .amount:
                return state.amountText
            case .fee:
                return state.feeText
            case .received:
                return state.receivedText
        }
    }

    private func amountCurrency(for target: TransferAmountTarget) -> Currency {
        switch target {
            case .amount, .fee:
                return state.fromAccount?.currency ?? CurrencyCatalog.defaultCurrency
            case .received:
                return state.toAccount?.currency ?? CurrencyCatalog.defaultCurrency
        }
    }

    private func amountTitle(for target: TransferAmountTarget) -> String {
        switch target {
            case .amount:
                return "Amount"
            case .fee:
                return "Fee"
            case .received:
                return "Received"
        }
    }

    private func setAmountText(_ text: String, for target: TransferAmountTarget) {
        let sanitised = AmountEntry.sanitisedText(
            text,
            exponent: amountCurrency(for: target).exponent
        )

        switch target {
            case .amount:
                state.amountText = sanitised
            case .fee:
                state.feeText = sanitised
            case .received:
                state.receivedText = sanitised
        }
    }

    private func beginAmountEntry(_ target: TransferAmountTarget) {
        guard activeAmount != target else {
            return
        }

        finishActiveAmount(commit: true)
        focusedField = nil

        let text = amountText(for: target)
        calculatorInitialText = text
        calculator = AmountCalculator(
            text: text,
            currency: amountCurrency(for: target)
        )
        activeAmount = target
    }

    private func finishActiveAmount(commit: Bool) {
        guard let target = activeAmount else {
            return
        }

        if commit {
            if let text = calculator.finish() {
                setAmountText(text, for: target)
            }
        } else {
            setAmountText(calculatorInitialText, for: target)
        }

        activeAmount = nil
    }

    private func commitAmountEntry() {
        finishActiveAmount(commit: true)
    }

    private func cancelAmountEntry() {
        finishActiveAmount(commit: false)
    }

    private func accountPicker(
        title: String,
        accounts: [Account],
        selection: Binding<UUID?>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if accounts.isEmpty {
                Text(title == "To" ? "Add another account to transfer to." : "Add an account first.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(accounts) { account in
                            AccountChip(account: account, isSelected: selection.wrappedValue == account.id)
                                .onTapGesture {
                                    selection.wrappedValue = account.id
                                }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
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
                .padding(.horizontal, 14)
                .frame(minHeight: 46)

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
            .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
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
