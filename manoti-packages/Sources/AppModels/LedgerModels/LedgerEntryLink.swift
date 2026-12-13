//
//  LedgerEntryLink.swift
//  AppModels
//

import Foundation

/// Classifies how a ledger entry is attached to the rest of the model graph.
///
/// The link is a UI-level concept derived from existing relationships, so it adds no
/// stored state and no schema change. A loan wins over the other links because an entry
/// can only meaningfully create loan principal or repayments.
nonisolated public enum LedgerEntryLink: String, CaseIterable, Sendable {
    case none
    case transfer
    case loan
    case investment
    case coupon
}

/// The subset of ``LedgerEntryLink`` the entry form offers.
///
/// `.transfer` is excluded because transfers are created by their own form, and
/// `.coupon` stays available for the future investment/coupon phase.
nonisolated public enum TransactionLink: String, CaseIterable, Sendable {
    case none
    case loan
    case investment
    case coupon
}

extension LedgerEntry {
    /// How this entry is linked, checking loan first, then transfer, then investment.
    public var link: LedgerEntryLink {
        if loan != nil {
            return .loan
        }

        if transfer != nil {
            return .transfer
        }

        if investmentCashFlow != nil {
            return .investment
        }

        return .none
    }
}
