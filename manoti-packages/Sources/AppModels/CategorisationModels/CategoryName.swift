//
//  CategoryName.swift
//  AppModels
//

import Foundation

/// Name rules shared by category creation, editing, seeding and repair.
nonisolated public enum CategoryName {
    /// Trimmed and lowercased for grouping and identity checks.
    public static func normalised(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Case-insensitive comparison using the app's existing rule.
    public static func isSame(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(rhs.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }
}
