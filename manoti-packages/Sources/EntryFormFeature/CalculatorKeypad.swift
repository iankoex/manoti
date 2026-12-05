//
//  CalculatorKeypad.swift
//  EntryFormFeature
//

import SwiftUI

/// The calculator dock used in place of the system keyboard for amount fields.
///
/// It only renders keys. The expression, validation and committed text live in
/// `AmountCalculator`, so the arithmetic is testable without SwiftUI.
public struct CalculatorKeypad: View {
    let title: String
    @Binding var calculator: AmountCalculator
    let onCancel: () -> Void
    let onConfirm: () -> Void

    public init(
        title: String,
        calculator: Binding<AmountCalculator>,
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) {
        self.title = title
        _calculator = calculator
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    private enum KeyStyle: Equatable {
        case number
        case operation
        case confirm
    }

    public var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            VStack(spacing: 1) {
                HStack(spacing: 1) {
                    key("+", style: .operation, accessibility: "Plus") {
                        calculator.press(.add)
                    }
                    key("−", style: .operation, accessibility: "Minus") {
                        calculator.press(.subtract)
                    }
                    key("×", style: .operation, accessibility: "Multiply") {
                        calculator.press(.multiply)
                    }
                    key("÷", style: .operation, accessibility: "Divide") {
                        calculator.press(.divide)
                    }
                }

                HStack(spacing: 1) {
                    key("7") { calculator.press(.digit(7)) }
                    key("8") { calculator.press(.digit(8)) }
                    key("9") { calculator.press(.digit(9)) }
                    key("=", style: .operation, accessibility: "Equals") {
                        calculator.press(.equals)
                    }
                }

                HStack(spacing: 1) {
                    key("4") { calculator.press(.digit(4)) }
                    key("5") { calculator.press(.digit(5)) }
                    key("6") { calculator.press(.digit(6)) }
                    key(".", accessibility: "Decimal point") {
                        calculator.press(.decimal)
                    }
                }

                HStack(spacing: 1) {
                    key("1") { calculator.press(.digit(1)) }
                    key("2") { calculator.press(.digit(2)) }
                    key("3") { calculator.press(.digit(3)) }
                    key("⌫", accessibility: "Delete") {
                        calculator.press(.backspace)
                    }
                }

                HStack(spacing: 1) {
                    key("00", accessibility: "Double zero") {
                        calculator.press(.doubleZero)
                    }
                    key("0") { calculator.press(.digit(0)) }
                    key("000", accessibility: "Triple zero") {
                        calculator.press(.tripleZero)
                    }
                    key("OK", style: .confirm, accessibility: "Confirm amount", action: onConfirm)
                }
            }
            .background(Color.secondary.opacity(0.16))
        }
        .background(.bar)
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))

                if let error = calculator.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                } else if !calculator.expressionDisplayText.isEmpty {
                    Text(calculator.expressionDisplayText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close keypad")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(.bar)
    }

    private func key(
        _ label: String,
        style: KeyStyle = .number,
        accessibility: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(style == .number ? .title3.weight(.regular) : .title3.weight(.medium))
                .foregroundStyle(foreground(for: style))
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background {
            if style == .confirm {
                Color.accentColor
            } else {
                Rectangle().fill(.bar)
            }
        }
        .accessibilityLabel(accessibility ?? label)
    }

    private func foreground(for style: KeyStyle) -> Color {
        switch style {
            case .number: return .primary
            case .operation: return .accentColor
            case .confirm: return .white
        }
    }

}
