//
//  MessageAnalysisGrouping.swift
//  AppServices
//

import AppModels
import Foundation

/// Collapses unreadable messages into stable shapes before the model sees them.
///
/// The grouping is deterministic. Amounts, dates, balances and reference-like tokens are
/// masked by `TemplateFingerprint`, so several instances of one bank alert become one card.
nonisolated public enum MessageAnalysisGrouping {
    public static func group(
        _ inputs: [MessageAnalysisInput],
        maxTemplates: Int = .max
    ) -> [MessageAnalysisGroup] {
        guard maxTemplates > 0 else {
            return []
        }

        let sorted = inputs.sorted { lhs, rhs in
            if lhs.receivedAt != rhs.receivedAt {
                return lhs.receivedAt > rhs.receivedAt
            }

            return lhs.id.uuidString < rhs.id.uuidString
        }

        var buckets: [String: [MessageAnalysisInput]] = [:]
        var order: [String] = []

        for input in sorted {
            let key = TemplateFingerprint.make(sender: input.sender, text: input.rawText)
            if buckets[key] == nil {
                order.append(key)
            }
            buckets[key, default: []].append(input)
        }

        let groups = order.compactMap { key -> MessageAnalysisGroup? in
            guard let messages = buckets[key], let first = messages.first else {
                return nil
            }

            return MessageAnalysisGroup(
                id: key,
                sender: first.sender,
                messages: messages
            )
        }

        return Array(groups.prefix(maxTemplates))
    }
}
