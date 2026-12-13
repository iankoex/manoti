//
//  MessageAnalysisRuleService.swift
//  AppServices
//

import AppModels
import AppPackageExtensions
import Foundation
import Observation
import SwiftData

nonisolated public struct RuleSaveResult: Equatable, Sendable {
    public let ruleID: UUID
    public let ruleSetName: String
    public let retriedCount: Int
    public let remainingUnreadableCount: Int

    public init(
        ruleID: UUID,
        ruleSetName: String,
        retriedCount: Int,
        remainingUnreadableCount: Int
    ) {
        self.ruleID = ruleID
        self.ruleSetName = ruleSetName
        self.retriedCount = retriedCount
        self.remainingUnreadableCount = remainingUnreadableCount
    }
}

/// Saves a reviewed template as a normal parser rule.
///
/// This service never creates a ledger entry itself. Save-and-retry goes through the existing
/// `InboxService.retry` path, so deduplication, correlation and Review still apply.
@MainActor
@Observable
public final class MessageAnalysisRuleService {
    private let context: ModelContext
    private let ruleService: RuleService
    private let inboxService: InboxService

    public init(context: ModelContext, ruleService: RuleService, inboxService: InboxService) {
        self.context = context
        self.ruleService = ruleService
        self.inboxService = inboxService
    }

    public func candidate(
        for template: MessageAnalysisTemplate,
        kind: LedgerEntryKind? = nil
    ) throws -> ParseRuleCandidate {
        try ParseTemplateCompiler.compile(template, overrideMessageType: kind)
    }

    @discardableResult
    public func save(
        _ candidate: ParseRuleCandidate,
        selectedMessageIDs: Set<UUID> = [],
        retrying messageIDs: [UUID] = []
    ) throws -> RuleSaveResult {
        let sets = try context.fetch(
            FetchDescriptor<ParseRuleSet>(sortBy: [SortDescriptor(\ParseRuleSet.priority)])
        )
        let ruleSet = try ruleSet(for: candidate, in: sets)

        if let message = try ruleService.validationMessage(
            name: candidate.name,
            pattern: candidate.pattern,
            fieldPatterns: candidate.fieldPatterns,
            in: ruleSet,
            excluding: nil
        ) {
            throw ParseRuleBuildError.invalidRule(message)
        }

        let otherUnreadable = try context.fetch(
            FetchDescriptor<UnparsedMessage>(predicate: #Predicate<UnparsedMessage> { !$0.isDismissed })
        )
        let collisions = otherUnreadable.filter { message in
            !selectedMessageIDs.contains(message.id)
                && ParserService.captureGroups(
                    pattern: candidate.pattern,
                    text: Normaliser.normalise(message.rawText)
                ) != nil
        }

        if !collisions.isEmpty {
            throw ParseRuleBuildError.invalidRule(
                "This rule also reads \(collisions.count) other unreadable message(s). Review the pattern before saving."
            )
        }

        let nextPriority = ((ruleSet.rules ?? []).map(\.priority).max() ?? -1) + 1
        let rule = ParseRule(
            name: candidate.name,
            messageType: candidate.messageType,
            role: candidate.role,
            pattern: candidate.pattern,
            fieldPatterns: candidate.fieldPatterns,
            priority: nextPriority,
            sampleText: candidate.sampleText
        )
        rule.ruleSet = ruleSet
        context.insert(rule)
        try context.save()
        ManotiNotifications.postDataChanged()

        var retried = 0
        if !messageIDs.isEmpty {
            let ids = Set(messageIDs)
            let messages = try context.fetch(FetchDescriptor<UnparsedMessage>())

            for message in messages where ids.contains(message.id) {
                if let outcome = try? inboxService.retry(message),
                    outcome.status != .unrecognised
                {
                    retried += 1
                }
            }
        }

        let activeUnreadable = try context.fetch(
            FetchDescriptor<UnparsedMessage>(predicate: #Predicate<UnparsedMessage> { !$0.isDismissed })
        )

        return RuleSaveResult(
            ruleID: rule.id,
            ruleSetName: ruleSet.name,
            retriedCount: retried,
            remainingUnreadableCount: activeUnreadable.count
        )
    }

    private func ruleSet(
        for candidate: ParseRuleCandidate,
        in sets: [ParseRuleSet]
    ) throws -> ParseRuleSet {
        let sender = candidate.senderMatcher.uppercased()
        if let existing = sets.first(where: { set in
            let matchers = set.senderMatcherList
            return matchers.contains(sender) || (sender == "*" && matchers.contains("*"))
        }) {
            return existing
        }

        let priority = (sets.map(\.priority).max() ?? -1) + 1
        let set = ParseRuleSet(
            name: candidate.ruleSetName,
            senderMatchers: candidate.senderMatcher,
            priority: priority
        )
        context.insert(set)
        return set
    }
}
