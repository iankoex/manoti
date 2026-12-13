//
//  AmountEntryController.swift
//  EntryFormFeature
//

import AppModels
import Foundation
import Observation

/// Owns the amount field that is currently being edited with the keypad.
///
/// The controller is shared by the entry, transfer and loan forms. It keeps the
/// active target, the calculator for that target and the text the field had when
/// editing began. It never applies values itself: every method that ends an edit
/// returns the `(Target, String)` pair so the form can write it to the right field.
@MainActor
@Observable
public final class AmountEntryController {
    /// The field the keypad is editing.
    public enum Target: Hashable {
        case amount
        case fee
        case counterpart
        case received
        case line(UUID)
    }

    public private(set) var active: Target?
    public var calculator: AmountCalculator
    public private(set) var initialText: String

    public init() {
        calculator = AmountCalculator(
            text: "",
            currency: CurrencyCatalog.defaultCurrency,
            allowsNegative: false
        )
        initialText = ""
    }

    /// Starts editing `target` with `text` already in the field.
    ///
    /// Only call this when no target is active; finish the previous one first.
    public func begin(_ target: Target, text: String, currency: Currency, allowsNegative: Bool) {
        calculator = AmountCalculator(
            text: text,
            currency: currency,
            allowsNegative: allowsNegative
        )
        initialText = text
        active = target
    }

    /// The text to write to the active field while the user types. The edit stays open.
    @discardableResult
    public func applyCurrentText() -> (Target, String)? {
        guard let active else {
            return nil
        }

        return (active, calculator.formText)
    }

    /// Ends the edit. Committing stores the calculated amount; cancelling restores the
    /// text the field had when editing began.
    @discardableResult
    public func finish(commit: Bool) -> (Target, String)? {
        guard let active else {
            return nil
        }

        guard commit else {
            self.active = nil
            return (active, initialText)
        }

        guard let text = calculator.finish() else {
            // Keep the edit open on a calculator error: the keypad stays up, the
            // expression is the user's to fix and the error message stays visible.
            return nil
        }

        self.active = nil
        return (active, text)
    }

    /// Abandons the edit and returns the original text.
    @discardableResult
    public func cancel() -> (Target, String)? {
        finish(commit: false)
    }

    /// Stops editing without applying anything. Live text was already written as it was typed.
    public func dismiss() {
        active = nil
    }

    /// Rebuilds the calculator for a new currency without losing what was typed.
    public func refreshCurrency(_ currency: Currency) {
        let text = calculator.formText

        calculator = AmountCalculator(
            text: text.isEmpty ? initialText : text,
            currency: currency,
            allowsNegative: calculator.allowsNegative
        )
    }
}
