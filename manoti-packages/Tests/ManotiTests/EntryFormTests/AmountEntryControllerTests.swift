//
//  AmountEntryControllerTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import EntryFormFeature

@Suite("Amount entry controller")
@MainActor
struct AmountEntryControllerTests {
    @Test("Begin sets the active target, initial text and calculator currency")
    func beginSetsTarget() {
        let controller = AmountEntryController()
        controller.begin(.amount, text: "", currency: .kes, allowsNegative: false)

        #expect(controller.active == .amount)
        #expect(controller.initialText.isEmpty)
        #expect(controller.calculator.currency == .kes)
        #expect(controller.calculator.formText.isEmpty)
    }

    @Test("Applying the typed text returns it without finishing")
    func applyCurrentText() {
        let controller = AmountEntryController()
        controller.begin(.amount, text: "", currency: .kes, allowsNegative: false)
        press([.digit(1), .digit(2), .digit(3)], on: controller)

        let applied = controller.applyCurrentText()
        #expect(applied?.0 == .amount)
        #expect(applied?.1 == "123")
        #expect(controller.active == .amount)
    }

    @Test("Finishing commits the typed text and clears the target")
    func finishCommit() {
        let controller = AmountEntryController()
        controller.begin(.amount, text: "", currency: .kes, allowsNegative: false)
        press([.digit(1), .digit(2), .digit(3)], on: controller)

        #expect(controller.applyCurrentText()?.1 == "123")

        let finished = controller.finish(commit: true)
        #expect(finished?.0 == .amount)
        #expect(finished?.1 == "123")
        #expect(controller.active == nil)
    }

    @Test("Cancelling restores the initial text and clears the target")
    func cancel() {
        let controller = AmountEntryController()
        controller.begin(.amount, text: "100", currency: .kes, allowsNegative: false)
        press([.digit(5)], on: controller)
        #expect(controller.applyCurrentText()?.1 == "5")

        let cancelled = controller.cancel()
        #expect(cancelled?.0 == .amount)
        #expect(cancelled?.1 == "100")
        #expect(controller.active == nil)
    }

    @Test("A line target keeps its identifier")
    func lineTarget() {
        let id = UUID()
        let controller = AmountEntryController()
        controller.begin(.line(id), text: "12", currency: .kes, allowsNegative: false)

        #expect(controller.active == .line(id))
        let finished = controller.finish(commit: true)
        #expect(finished?.0 == .line(id))
        #expect(finished?.1 == "12")
    }

    @Test("Refreshing the currency keeps the typed text")
    func refreshCurrency() {
        let controller = AmountEntryController()
        controller.begin(.amount, text: "", currency: .kes, allowsNegative: false)
        press([.digit(1), .digit(2), .digit(3)], on: controller)

        controller.refreshCurrency(.usd)

        #expect(controller.calculator.currency == .usd)
        #expect(controller.calculator.formText == "123")
        #expect(controller.active == .amount)
        #expect(controller.initialText.isEmpty)
    }

    @Test("Refreshing the currency preserves the allowsNegative rule")
    func refreshCurrencyPreservesNegativeRule() {
        let controller = AmountEntryController()
        controller.begin(.fee, text: "", currency: .kes, allowsNegative: true)

        controller.refreshCurrency(.usd)
        press([.digit(4), .sign], on: controller)

        #expect(controller.calculator.formText == "-4")
    }

    @Test("Refreshing the currency while inactive keeps no active target")
    func refreshCurrencyWhileInactive() {
        let controller = AmountEntryController()

        controller.refreshCurrency(.usd)

        #expect(controller.active == nil)
        #expect(controller.initialText.isEmpty)
        #expect(controller.calculator.currency == .usd)
    }

    @Test("Refreshing the currency falls back to the initial text when empty")
    func refreshCurrencyFallsBackToInitialText() {
        let controller = AmountEntryController()
        controller.begin(.amount, text: "100", currency: .kes, allowsNegative: false)
        press([.backspace, .backspace, .backspace], on: controller)
        #expect(controller.calculator.formText.isEmpty)

        controller.refreshCurrency(.usd)

        #expect(controller.calculator.currency == .usd)
        #expect(controller.calculator.formText == "100")
    }

    @Test("An invalid expression keeps the edit open")
    func invalidExpressionKeepsEditing() {
        let controller = AmountEntryController()
        controller.begin(.amount, text: "100", currency: .kes, allowsNegative: false)
        press([.digit(5), .divide, .digit(0)], on: controller)

        #expect(controller.finish(commit: true) == nil)
        #expect(controller.active == .amount)
        #expect(controller.calculator.errorMessage != nil)

        let cancelled = controller.cancel()
        #expect(cancelled?.0 == .amount)
        #expect(cancelled?.1 == "100")
        #expect(controller.active == nil)
    }

    @Test("Dismissing clears the target without applying anything")
    func dismissClearsTarget() {
        let controller = AmountEntryController()
        controller.begin(.amount, text: "100", currency: .kes, allowsNegative: false)
        press([.digit(5)], on: controller)

        controller.dismiss()

        #expect(controller.active == nil)
        #expect(controller.applyCurrentText() == nil)
        #expect(controller.initialText == "100")
    }

    @Test("Finishing and cancelling with no active target return nil")
    func nothingActive() {
        let controller = AmountEntryController()

        #expect(controller.finish(commit: true) == nil)
        #expect(controller.finish(commit: false) == nil)
        #expect(controller.cancel() == nil)
        #expect(controller.applyCurrentText() == nil)
        #expect(controller.active == nil)
    }

    private func press(_ keys: [AmountKey], on controller: AmountEntryController) {
        for key in keys {
            controller.calculator.press(key)
        }
    }
}
