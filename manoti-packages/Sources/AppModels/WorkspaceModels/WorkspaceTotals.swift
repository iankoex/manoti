//
//  WorkspaceTotals.swift
//  AppModels
//

import Foundation

/// Totals are computed only from workspace expenses. Personal ledgers and exchange-rate
/// tables are never consulted from the workspace store.
nonisolated public struct WorkspaceTotals: Equatable, Sendable {
    public let currencyCode: String
    public let totalMinor: Int64
    public let expenseCount: Int
    public let pendingCount: Int
    public let byCurrency: [String: Int64]
    public let missingRates: [String]

    public init(
        currencyCode: String,
        totalMinor: Int64,
        expenseCount: Int,
        pendingCount: Int,
        byCurrency: [String: Int64],
        missingRates: [String]
    ) {
        self.currencyCode = currencyCode.uppercased()
        self.totalMinor = totalMinor
        self.expenseCount = expenseCount
        self.pendingCount = pendingCount
        self.byCurrency = byCurrency
        self.missingRates = missingRates
    }
}
