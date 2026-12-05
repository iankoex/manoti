//
//  AmountCalculator.swift
//  EntryFormFeature
//

import AppModels
import Foundation

/// One key on the amount keypad. The calculator owns the meaning, the keypad owns the look.
enum AmountKey: Equatable {
    case digit(Int)
    case doubleZero
    case tripleZero
    case decimal
    case add
    case subtract
    case multiply
    case divide
    case equals
    case backspace
    case sign
}

/// A small four-function calculator for one amount field.
///
/// It keeps the number being typed (`current`) and the completed part of the expression
/// (`tokens`). `=` or `OK` evaluates with normal precedence and rounds to the currency's
/// minor unit. No floating point is involved.
public struct AmountCalculator: Equatable {
    let currency: Currency
    let allowsNegative: Bool

    private(set) var current = ""
    private(set) var tokens: [String] = []
    public private(set) var errorMessage: String?
    private(set) var justEvaluated = false
    /// A field opened with an existing value starts fresh on the first digit, so typing
    /// 55 into 121 gives 55 rather than 12155. An operator still uses the existing value.
    private var replacesCurrentOnNextDigit = false

    public init(text: String, currency: Currency, allowsNegative: Bool = false) {
        self.currency = currency
        self.allowsNegative = allowsNegative
        current = AmountEntry.sanitisedText(
            text,
            exponent: currency.exponent,
            allowsNegative: allowsNegative
        )
        replacesCurrentOnNextDigit = !current.isEmpty
    }

    /// The value to write back to the form. Empty means “no amount yet”.
    var storageText: String {
        current
    }

    var displayText: String {
        current.isEmpty ? "0" : current
    }

    /// What the form's amount field should show. While waiting for the next operand it
    /// keeps the last number visible instead of dropping to zero.
    public var formText: String {
        if !current.isEmpty {
            return current
        }

        return tokens.last(where: { !isOperator($0) }) ?? ""
    }

    /// The completed part of the expression plus the number being typed, for the keypad
    /// header. Empty when there is nothing pending.
    var expressionText: String {
        guard !tokens.isEmpty else {
            return ""
        }

        let expression = tokens.joined(separator: " ")
        return current.isEmpty ? expression : expression + " " + current
    }

    /// The keypad header's expression with thousands separators. The values written back to
    /// the form stay ungrouped.
    var expressionDisplayText: String {
        var parts = tokens.map { isOperator($0) ? $0 : AmountEntry.groupedText($0) }

        if !current.isEmpty {
            parts.append(AmountEntry.groupedText(current))
        }

        return parts.joined(separator: " ")
    }

    var hasPendingExpression: Bool {
        !tokens.isEmpty
    }

    mutating func press(_ key: AmountKey) {
        errorMessage = nil

        switch key {
            case .digit(let digit):
                appendDigit(digit)
            case .doubleZero:
                appendZeros(2)
            case .tripleZero:
                appendZeros(3)
            case .decimal:
                appendDecimal()
            case .add:
                appendOperator("+")
            case .subtract:
                appendOperator("−")
            case .multiply:
                appendOperator("×")
            case .divide:
                appendOperator("÷")
            case .equals:
                evaluate()
            case .backspace:
                backspace()
            case .sign:
                toggleSign()
        }
    }

    /// Evaluates any pending expression and returns the text to store, or nil on error.
    public mutating func finish() -> String? {
        if hasPendingExpression || current.isEmpty {
            evaluate()
        }

        guard errorMessage == nil else {
            return nil
        }

        return current
    }

    // MARK: - Keys

    private mutating func appendDigit(_ digit: Int) {
        if replacesCurrentOnNextDigit {
            current = ""
            replacesCurrentOnNextDigit = false
        }

        if justEvaluated {
            current = ""
            tokens = []
            justEvaluated = false
        }

        if current == "0" {
            current = String(digit)
        } else if current == "-0" {
            current = "-" + String(digit)
        } else {
            guard fractionDigits < currency.exponent || !current.contains(".") else {
                return
            }

            current += String(digit)
        }
    }

    private mutating func appendZeros(_ count: Int) {
        if replacesCurrentOnNextDigit {
            current = ""
            replacesCurrentOnNextDigit = false
        }

        if justEvaluated {
            current = ""
            tokens = []
            justEvaluated = false
        }

        guard !current.isEmpty else {
            current = "0"
            return
        }

        if current == "-0" {
            return
        }

        if current.contains(".") {
            let room = currency.exponent - fractionDigits
            guard room > 0 else {
                return
            }

            current += String(repeating: "0", count: min(count, room))
        } else {
            current += String(repeating: "0", count: count)
        }
    }

    private mutating func appendDecimal() {
        guard currency.exponent > 0 else {
            return
        }

        if replacesCurrentOnNextDigit {
            current = ""
            replacesCurrentOnNextDigit = false
        }

        if justEvaluated {
            current = ""
            tokens = []
            justEvaluated = false
        }

        guard !current.contains(".") else {
            return
        }

        current = current.isEmpty ? "0." : current + "."
    }

    private mutating func appendOperator(_ op: String) {
        replacesCurrentOnNextDigit = false

        if current.isEmpty {
            if let last = tokens.last, isOperator(last) {
                tokens[tokens.count - 1] = op
            }

            return
        }

        if current == "-" {
            return
        }

        tokens.append(current)
        tokens.append(op)
        current = ""
        justEvaluated = false
    }

    private mutating func evaluate() {
        replacesCurrentOnNextDigit = false

        if current.isEmpty {
            guard !tokens.isEmpty else {
                return
            }

            if let last = tokens.last, isOperator(last) {
                tokens.removeLast()
            }

            guard !tokens.isEmpty else {
                return
            }
        } else {
            tokens.append(current)
            current = ""
        }

        do {
            let value = try evaluate(tokens: tokens)
            current = format(value)
            tokens = []
            justEvaluated = true
        } catch {
            tokens = []
            current = ""
            errorMessage = error.localizedDescription
        }
    }

    private mutating func backspace() {
        replacesCurrentOnNextDigit = false

        if !current.isEmpty {
            current.removeLast()

            if current == "-" {
                current = ""
            }

            justEvaluated = false
            return
        }

        if let last = tokens.popLast(), !isOperator(last) {
            current = last
        }
    }

    private mutating func toggleSign() {
        guard allowsNegative else {
            return
        }

        replacesCurrentOnNextDigit = false

        if current.hasPrefix("-") {
            current.removeFirst()
        } else if current.isEmpty {
            current = "-0"
        } else {
            current = "-" + current
        }
    }

    // MARK: - Evaluation

    private func evaluate(tokens: [String]) throws -> Decimal {
        var values: [Decimal] = []
        var operators: [String] = []

        func applyTop() throws {
            guard let op = operators.popLast(), values.count >= 2 else {
                throw CalculationError.invalidExpression
            }

            let rhs = values.removeLast()
            let lhs = values.removeLast()

            switch op {
                case "+":
                    values.append(lhs + rhs)
                case "−":
                    values.append(lhs - rhs)
                case "×":
                    values.append(lhs * rhs)
                case "÷":
                    guard rhs != 0 else {
                        throw CalculationError.divisionByZero
                    }

                    values.append(lhs / rhs)
                default:
                    throw CalculationError.invalidExpression
            }
        }

        for token in tokens {
            if isOperator(token) {
                while let last = operators.last, precedence(of: last) >= precedence(of: token) {
                    try applyTop()
                }

                operators.append(token)
            } else {
                guard let number = Decimal(string: token, locale: Locale(identifier: "en_US_POSIX")) else {
                    throw CalculationError.invalidExpression
                }

                values.append(number)
            }
        }

        while !operators.isEmpty {
            try applyTop()
        }

        guard values.count == 1 else {
            throw CalculationError.invalidExpression
        }

        return values[0]
    }

    private func format(_ value: Decimal) -> String {
        var value = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, currency.exponent, .plain)

        guard rounded != 0 else {
            return "0"
        }

        return NSDecimalNumber(decimal: rounded).stringValue
    }

    private func isOperator(_ token: String) -> Bool {
        ["+", "−", "×", "÷"].contains(token)
    }

    private func precedence(of token: String) -> Int {
        switch token {
            case "×", "÷": 2
            case "+", "−": 1
            default: 0
        }
    }

    private var fractionDigits: Int {
        guard let index = current.firstIndex(of: ".") else {
            return 0
        }

        return current.distance(from: current.index(after: index), to: current.endIndex)
    }

    private enum CalculationError: LocalizedError {
        case divisionByZero
        case invalidExpression

        var errorDescription: String? {
            switch self {
                case .divisionByZero: "Can't divide by zero."
                case .invalidExpression: "Check the expression."
            }
        }
    }
}
