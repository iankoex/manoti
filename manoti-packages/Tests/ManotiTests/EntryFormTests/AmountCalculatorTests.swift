//
//  AmountCalculatorTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import EntryFormFeature

@Suite("Amount calculator")
struct AmountCalculatorTests {
    private func calculator(
        _ text: String = "",
        allowsNegative: Bool = false
    ) -> AmountCalculator {
        AmountCalculator(text: text, currency: .kes, allowsNegative: allowsNegative)
    }

    private func type(_ keys: [AmountKey], into calculator: inout AmountCalculator) {
        for key in keys {
            calculator.press(key)
        }
    }

    @Test("Digits build the current amount")
    func digits() {
        var calc = calculator()
        type([.digit(1), .digit(2), .digit(3)], into: &calc)

        #expect(calc.storageText == "123")
        #expect(calc.displayText == "123")
        #expect(calc.expressionText.isEmpty)
    }

    @Test("Double and triple zero append zeros")
    func zeros() {
        var calc = calculator()
        type([.digit(5), .doubleZero], into: &calc)
        #expect(calc.storageText == "500")

        calc = calculator()
        type([.digit(1), .digit(2), .tripleZero], into: &calc)
        #expect(calc.storageText == "12000")
    }

    @Test("A decimal respects the currency exponent")
    func decimals() {
        var calc = calculator()
        type([.digit(1), .decimal, .digit(2), .digit(3), .digit(4)], into: &calc)

        #expect(calc.storageText == "1.23")
    }

    @Test("Operators keep the expression and evaluate with precedence")
    func precedence() {
        var calc = calculator()
        type([.digit(2), .add, .digit(3), .multiply, .digit(4), .equals], into: &calc)

        #expect(calc.storageText == "14")
        #expect(calc.expressionText.isEmpty)
    }

    @Test("The expression is shown while pending")
    func expression() {
        var calc = calculator()
        type([.digit(1), .digit(0), .digit(0), .add, .digit(2), .digit(0), .multiply], into: &calc)

        #expect(calc.expressionText == "100 + 20 ×")
    }

    @Test("Division by zero reports an error and leaves no result")
    func divisionByZero() throws {
        var calc = calculator()
        type([.digit(1), .digit(0), .divide, .digit(0), .equals], into: &calc)

        #expect(calc.storageText.isEmpty)
        #expect(calc.errorMessage == "Can't divide by zero.")
        #expect(calc.finish() == nil)
    }

    @Test("Backspace removes digits and operators")
    func backspace() {
        var calc = calculator()
        type([.digit(1), .digit(2), .backspace], into: &calc)
        #expect(calc.storageText == "1")

        calc = calculator()
        type([.digit(1), .digit(2), .add, .backspace], into: &calc)
        #expect(calc.storageText.isEmpty)
        #expect(calc.expressionText == "12")
    }

    @Test("Sign is only available when the form allows it")
    func sign() {
        var calc = calculator(allowsNegative: true)
        type([.digit(5), .sign], into: &calc)
        #expect(calc.storageText == "-5")

        var positiveOnly = calculator()
        type([.digit(5), .sign], into: &positiveOnly)
        #expect(positiveOnly.storageText == "5")
    }

    @Test("A calculator can start from the existing field text")
    func initialText() {
        var calc = calculator("12.5")
        type([.add, .digit(2), .equals], into: &calc)

        #expect(calc.storageText == "14.5")
    }

    @Test("The first digit replaces an existing amount")
    func firstDigitReplaces() {
        var calc = calculator("12.5")
        type([.digit(3), .digit(4)], into: &calc)

        #expect(calc.storageText == "34")
    }

    @Test("OK evaluates a pending expression")
    func finish() {
        var calc = calculator()
        type([.digit(1), .digit(0), .add, .digit(5)], into: &calc)

        #expect(calc.finish() == "15")
    }

    @Test("The keypad header groups numbers but storage stays plain")
    func groupedExpression() {
        var calc = calculator()
        type([.digit(1), .digit(2), .digit(3), .digit(4), .add, .digit(5), .digit(0)], into: &calc)

        #expect(calc.expressionText == "1234 + 50")
        #expect(calc.expressionDisplayText == "1,234 + 50")
        #expect(calc.storageText == "50")
    }
}

@Suite("Amount display grouping")
struct AmountEntryGroupingTests {
    @Test("Thousands are grouped and the sign and fraction are preserved")
    func grouping() {
        #expect(AmountEntry.groupedText("") == "")
        #expect(AmountEntry.groupedText("0") == "0")
        #expect(AmountEntry.groupedText("123") == "123")
        #expect(AmountEntry.groupedText("1234") == "1,234")
        #expect(AmountEntry.groupedText("1234567") == "1,234,567")
        #expect(AmountEntry.groupedText("1234.5") == "1,234.5")
        #expect(AmountEntry.groupedText("1234.50") == "1,234.50")
        #expect(AmountEntry.groupedText("1234.") == "1,234.")
        #expect(AmountEntry.groupedText("-1234567.89") == "-1,234,567.89")
        #expect(AmountEntry.groupedText("0.50") == "0.50")
    }
}
