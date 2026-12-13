//
//  LoanLink.swift
//  AppServices
//

import Foundation

/// The two loan operations the shared entry form can perform.
///
/// `lendOrBorrow` creates a new loan or increases an existing one; `repayment`
/// reduces an outstanding balance. The direction and entry kind come from the
/// form's expense/income kind, not from this action.
nonisolated public enum LoanLinkAction: String, CaseIterable, Sendable {
    case lendOrBorrow
    case repayment
}
