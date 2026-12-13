//
//  LoanFormError.swift
//  LoansFeature
//

import Foundation

/// The local validation failures a loan form can raise before calling `LoanService`.
public enum LoanFormError: Error, Equatable {
    case missingAccount
    case invalidAmount
    case invalidFee
    case feeExceedsAmount
}

extension LoanFormError: LocalizedError {
    public var errorDescription: String? {
        switch self {
            case .missingAccount:
                return "Choose an account for this loan."
            case .invalidAmount:
                return "Enter an amount greater than zero."
            case .invalidFee:
                return "Enter a fee of zero or more."
            case .feeExceedsAmount:
                return "The fee can't be more than the amount."
        }
    }
}
