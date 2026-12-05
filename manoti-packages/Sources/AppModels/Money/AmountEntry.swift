//
//  AmountEntry.swift
//  AppModels
//

import Foundation

/// Helpers for free-typed amount fields.
nonisolated public enum AmountEntry {
    /// Keeps a free-typed amount numeric: digits, one decimal separator and, when allowed,
    /// a leading minus. Hardware keyboards and paste can otherwise put letters in a field.
    public static func sanitisedText(
        _ raw: String,
        exponent: Int,
        allowsNegative: Bool = false
    ) -> String {
        var integer = ""
        var fraction = ""
        var sawSeparator = false

        for character in raw {
            if character.isNumber {
                if sawSeparator {
                    fraction.append(character)
                } else {
                    integer.append(character)
                }
            } else if character == "." || character == ",", exponent > 0, !sawSeparator {
                sawSeparator = true
            }
        }

        var result = integer

        if sawSeparator {
            result = (integer.isEmpty ? "0" : integer) + "." + String(fraction.prefix(exponent))
        }

        if allowsNegative, raw.trimmingCharacters(in: .whitespaces).hasPrefix("-") {
            result = "-" + result
        }

        return result
    }

    /// Inserts thousands separators into already-sanitised amount text for display.
    ///
    /// The stored value stays ungrouped so parsing and arithmetic never see separators.
    /// The decimal point is always `.`, matching what the amount fields accept.
    public static func groupedText(_ text: String) -> String {
        guard !text.isEmpty else {
            return ""
        }

        var sign = ""
        var body = text

        if body.hasPrefix("-") || body.hasPrefix("\u{2212}") {
            sign = String(body.removeFirst())
        }

        let parts = body.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integer = String(parts.first ?? "")
        let fraction = parts.count > 1 ? "." + parts[1] : ""

        guard integer.count > 3 else {
            return sign + integer + fraction
        }

        var groups: [String] = []
        var remaining = integer[...]

        while remaining.count > 3 {
            groups.insert(String(remaining.suffix(3)), at: 0)
            remaining = remaining.dropLast(3)
        }

        groups.insert(String(remaining), at: 0)
        return sign + groups.joined(separator: ",") + fraction
    }
}
