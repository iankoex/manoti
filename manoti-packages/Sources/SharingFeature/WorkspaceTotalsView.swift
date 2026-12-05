//
//  WorkspaceTotalsView.swift
//  SharingFeature
//

import AppModels
import Modifiers
import SwiftUI

/// Totals computed only from this workspace's expenses. Personal ledgers are never read.
public struct WorkspaceTotalsView: View {
    private let totals: WorkspaceTotals?
    private let currency: Currency

    public init(totals: WorkspaceTotals?, currencyCode: String) {
        self.totals = totals
        currency = CurrencyCatalog.currency(for: currencyCode)
    }

    public var body: some View {
        if let totals {
            LabeledContent("Total") {
                AmountText(
                    Money(minorUnits: totals.totalMinor, currency: currency),
                    style: .headline
                )
            }

            LabeledContent("Expenses") {
                Text("\(totals.expenseCount)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            if totals.pendingCount > 0 {
                LabeledContent("Waiting for review") {
                    Text("\(totals.pendingCount)")
                        .foregroundStyle(.orange)
                        .monospacedDigit()
                }
            }

            if totals.byCurrency.count > 1 {
                ForEach(totals.byCurrency.keys.sorted(), id: \.self) { code in
                    LabeledContent(code) {
                        AmountText(
                            Money(
                                minorUnits: totals.byCurrency[code] ?? 0,
                                currency: CurrencyCatalog.currency(for: code)
                            ),
                            style: .subheadline
                        )
                        .foregroundStyle(.secondary)
                    }
                }
            }

            if !totals.missingRates.isEmpty {
                Text(
                    "No exchange rate for \(totals.missingRates.joined(separator: ", ")). Those amounts are shown 1:1 in the total until a rate exists."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        } else {
            LabeledContent("Total") {
                Text("—")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
