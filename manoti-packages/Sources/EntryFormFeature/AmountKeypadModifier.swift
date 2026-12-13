//
//  AmountKeypadModifier.swift
//  EntryFormFeature
//

import SwiftUI

extension View {
    /// Docks the calculator keypad under the view while an amount field is being edited.
    ///
    /// The controller owns the active target and the calculator. This modifier only writes
    /// the current text back through `onApply`, so each form decides where it belongs.
    public func amountKeypad(
        controller: AmountEntryController,
        title: @escaping (AmountEntryController.Target) -> String,
        onApply: @escaping (AmountEntryController.Target, String) -> Void
    ) -> some View {
        modifier(
            AmountKeypadModifier(
                controller: controller,
                title: title,
                onApply: onApply
            )
        )
    }
}

private struct AmountKeypadModifier: ViewModifier {
    @Bindable private var controller: AmountEntryController
    private let title: (AmountEntryController.Target) -> String
    private let onApply: (AmountEntryController.Target, String) -> Void

    init(
        controller: AmountEntryController,
        title: @escaping (AmountEntryController.Target) -> String,
        onApply: @escaping (AmountEntryController.Target, String) -> Void
    ) {
        _controller = Bindable(controller)
        self.title = title
        self.onApply = onApply
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let target = controller.active {
                    CalculatorKeypad(
                        title: title(target),
                        calculator: $controller.calculator,
                        onCancel: { apply(controller.cancel()) },
                        onConfirm: { apply(controller.finish(commit: true)) }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .onChange(of: controller.calculator.formText) { _, _ in
                // A failed expression clears the calculator's text; keep the form value
                // as it was and leave the error visible in the keypad.
                guard controller.calculator.errorMessage == nil else {
                    return
                }

                apply(controller.applyCurrentText())
            }
            .animation(.snappy(duration: 0.25), value: controller.active)
    }

    private func apply(_ result: (AmountEntryController.Target, String)?) {
        guard let result else {
            return
        }

        onApply(result.0, result.1)
    }
}
