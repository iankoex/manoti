//
//  AmountEntryField.swift
//  EntryFormFeature
//

import AppModels
import SwiftUI

/// The large amount field shared by every money form: currency caption, tap-to-edit
/// amount, optional fee capsule and optional sign toggle.
///
/// The field only renders. Tapping it asks the form to open the keypad for that target
/// with `onActivate`; the keypad and the written-back text are owned by
/// `AmountEntryController` and the `amountKeypad` modifier.
public struct AmountEntryField: View {
    @Bindable private var controller: AmountEntryController
    private let amountText: Binding<String>
    private let feeText: Binding<String>?
    private let currency: Currency
    private let amountLabel: String?
    private let secondary: AnyView?
    private let allowsNegative: Bool
    private let onActivate: (AmountEntryController.Target) -> Void

    public init(
        controller: AmountEntryController,
        amountText: Binding<String>,
        feeText: Binding<String>? = nil,
        currency: Currency,
        amountLabel: String? = nil,
        secondary: AnyView? = nil,
        allowsNegative: Bool = false,
        onActivate: @escaping (AmountEntryController.Target) -> Void
    ) {
        _controller = Bindable(controller)
        self.amountText = amountText
        self.feeText = feeText
        self.currency = currency
        self.amountLabel = amountLabel
        self.secondary = secondary
        self.allowsNegative = allowsNegative
        self.onActivate = onActivate
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(captionText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Button {
                    onActivate(.amount)
                } label: {
                    Text(displayText(amountText.wrappedValue))
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .overlay(alignment: .bottom) {
                            if controller.active == .amount {
                                Rectangle()
                                    .frame(height: 2)
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(amountLabel ?? "Amount")
                .accessibilityValue(displayText(amountText.wrappedValue))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 8) {
                if let feeText {
                    feeButton(feeText)
                }

                if let secondary {
                    secondary
                }

                if allowsNegative {
                    signButton
                }
            }
        }
    }

    private func displayText(_ text: String) -> String {
        text.isEmpty ? "0" : AmountEntry.groupedText(text)
    }

    private var captionText: String {
        guard let amountLabel else {
            return currency.code
        }

        return "\(amountLabel) · \(currency.code)"
    }

    private func feeButton(_ text: Binding<String>) -> some View {
        let isActive = controller.active == .fee
        let value = displayText(text.wrappedValue)

        return Button {
            onActivate(.fee)
        } label: {
            HStack(spacing: 5) {
                Text("Fee")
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
        .accessibilityLabel("Fee, \(value)")
    }

    private var signButton: some View {
        Button {
            toggleSign()
        } label: {
            Image(systemName: "plus.forwardslash.minus")
                .font(.caption.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Change amount sign")
    }

    /// While the amount is open in the keypad the calculator owns the sign; otherwise the
    /// field flips the stored text directly.
    private func toggleSign() {
        guard controller.active != .amount else {
            controller.calculator.press(.sign)
            return
        }

        var text = amountText.wrappedValue

        if text.hasPrefix("-") || text.hasPrefix("\u{2212}") {
            text.removeFirst()
        } else if !text.isEmpty {
            text = "-" + text
        }

        amountText.wrappedValue = text
    }
}

/// How a secondary amount field is drawn.
public enum SecondaryAmountStyle {
    /// The full-width rounded row used for a counterpart amount.
    case field
    /// The compact capsule used for fee and received amounts.
    case capsule
}

/// A secondary amount on a money form, in either the full-width row or the compact
/// capsule the amount field uses for fees.
///
/// The field only renders; `onTap` lets the form open the keypad for the matching target.
public struct SecondaryAmountField: View {
    private let label: String
    private let text: Binding<String>
    private let currency: Currency
    private let isActive: Bool
    private let style: SecondaryAmountStyle
    private let onTap: () -> Void

    public init(
        label: String,
        text: Binding<String>,
        currency: Currency,
        isActive: Bool,
        style: SecondaryAmountStyle = .field,
        onTap: @escaping () -> Void
    ) {
        self.label = label
        self.text = text
        self.currency = currency
        self.isActive = isActive
        self.style = style
        self.onTap = onTap
    }

    public var body: some View {
        Button(action: onTap) {
            switch style {
                case .field:
                    fieldLabel
                case .capsule:
                    capsuleLabel
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label), \(displayText)")
    }

    private var displayText: String {
        let value = text.wrappedValue
        return value.isEmpty ? "0" : AmountEntry.groupedText(value)
    }

    private var fieldLabel: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Text(displayText)
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)

            Text(currency.code)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
        .background(
            isActive ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
            in: .rect(cornerRadius: 14)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 1.5)
        }
        .contentShape(.rect)
    }

    private var capsuleLabel: some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)

            Text(displayText)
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
}
