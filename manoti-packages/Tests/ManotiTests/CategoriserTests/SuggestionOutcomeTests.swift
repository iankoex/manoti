//
//  SuggestionOutcomeTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices
@testable import EntryFormFeature

@MainActor
@Suite("Suggestion outcomes")
struct SuggestionOutcomeTests {
    private let paid =
        "UKL6H2AF65 Confirmed. Ksh1,510.00 paid to Nixomb Limited - Shell Bellevue. on 21/11/26 at 11:54 AM.New M-PESA balance is Ksh939.68. Transaction cost, Ksh8.30."

    private func makeServices() throws -> (InboxService, ModelContext) {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        try SeedService(context: context).seedIfNeeded()
        return (InboxService(context: context), context)
    }

    private func category(_ name: String, in context: ModelContext) throws -> SpendingCategory {
        try #require(try context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.name == name })
    }

    private func pendingEntry(
        kind: LedgerEntryKind = .expense,
        payee: String,
        in context: ModelContext
    ) -> LedgerEntry {
        let entry = LedgerEntry(kind: kind, amountMinor: 10_000, payee: payee, source: .message)
        entry.status = .needsReview
        context.insert(entry)
        return entry
    }

    @Test("Keeping the suggested category records an explicit acceptance")
    func recordsAcceptance() throws {
        let (inbox, context) = try makeServices()
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        context.insert(account)
        let fuel = try category("Fuel", in: context)
        let entry = pendingEntry(payee: "Shell Bellevue", in: context)

        let form = EntryFormState(
            purpose: .review,
            entry: entry,
            accounts: [account],
            categories: [fuel]
        )
        form.selectedAccountID = account.id
        form.selectedCategoryID = fuel.id
        try form.save(ledger: LedgerService(context: context), recordsMerchantLearning: false)
        try inbox.confirm(
            entry,
            account: form.selectedAccount,
            category: form.selectedCategory,
            suggestedCategory: fuel,
            merchantLearning: .rememberMerchant
        )

        let outcome = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)

        #expect(outcome.outcome == .accepted)
        #expect(outcome.origin == .explicit)
        #expect(outcome.isExplicitUserChoice)
        #expect(outcome.countsAsCategoryConfirmation)
        #expect(outcome.acceptedSuggestion)
        #expect(outcome.merchantKey == "shell bellevue")
        #expect(outcome.merchantDisplayName == "Shell Bellevue")
        #expect(outcome.entryID == entry.id)
        #expect(outcome.accountID == account.id)
        #expect(outcome.currencyCode == entry.currencyCode)
        #expect(outcome.amountMinor == entry.amountMinor)
        #expect(outcome.transactionKind == .expense)
        #expect(outcome.source == .message)
        #expect(outcome.categoryKind == .expense)
        #expect(outcome.wasSplit == false)
        #expect(outcome.suggestedCategoryID == fuel.id)
        #expect(outcome.chosenCategoryID == fuel.id)
        #expect(outcome.merchantLearning == .rememberMerchant)
        #expect(outcome.merchantMemoryID != nil)

        let memory = try #require(try context.fetch(FetchDescriptor<MerchantMemory>()).first)
        #expect(memory.category?.id == fuel.id)
        #expect(memory.account?.id == account.id)
        #expect(memory.timesSeen == 1)
    }

    @Test("The default just-this-time choice never creates merchant memory")
    func defaultReviewDoesNotLearn() throws {
        let (inbox, context) = try makeServices()
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        context.insert(account)
        let fuel = try category("Fuel", in: context)
        let entry = pendingEntry(payee: "Shell Bellevue", in: context)

        let form = EntryFormState(
            purpose: .review,
            entry: entry,
            accounts: [account],
            categories: [fuel]
        )
        form.selectedAccountID = account.id
        form.selectedCategoryID = fuel.id
        try form.save(ledger: LedgerService(context: context), recordsMerchantLearning: false)
        try inbox.confirm(
            entry,
            account: form.selectedAccount,
            category: form.selectedCategory,
            suggestedCategory: fuel
        )

        let outcome = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)

        #expect(outcome.outcome == .accepted)
        #expect(outcome.merchantLearning == .justThisTime)
        #expect(outcome.merchantMemoryID == nil)
        #expect(try context.fetchCount(FetchDescriptor<MerchantMemory>()) == 0)
    }

    @Test("Just this time leaves an existing merchant memory untouched")
    func defaultReviewDoesNotUpdateMemory() throws {
        let (inbox, context) = try makeServices()
        let rememberedAccount = Account(name: "M-Pesa", kind: .mobileMoney)
        let chosenAccount = Account(name: "Bank", kind: .bank)
        context.insert(rememberedAccount)
        context.insert(chosenAccount)
        let fuel = try category("Fuel", in: context)
        let household = try category("Household", in: context)
        let categoriser = CategoriserService(context: context)
        try categoriser.learn(
            payee: "Shell Bellevue",
            category: fuel,
            account: rememberedAccount
        )

        let entry = pendingEntry(payee: "Shell Bellevue", in: context)
        let form = EntryFormState(
            purpose: .review,
            entry: entry,
            accounts: [rememberedAccount, chosenAccount],
            categories: [fuel, household]
        )
        form.selectedAccountID = chosenAccount.id
        form.selectedCategoryID = household.id
        try form.save(ledger: LedgerService(context: context), recordsMerchantLearning: false)
        try inbox.confirm(
            entry,
            account: form.selectedAccount,
            category: form.selectedCategory,
            suggestedCategory: fuel,
            suggestedAccount: rememberedAccount
        )

        let memory = try #require(try context.fetch(FetchDescriptor<MerchantMemory>()).first)
        #expect(memory.category?.id == fuel.id)
        #expect(memory.account?.id == rememberedAccount.id)
        #expect(memory.timesSeen == 1)
    }

    @Test("Changing the suggested category records an explicit correction")
    func recordsCorrection() throws {
        let (inbox, context) = try makeServices()
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        context.insert(account)
        let fuel = try category("Fuel", in: context)
        let household = try category("Household", in: context)
        let entry = pendingEntry(payee: "Shell Bellevue", in: context)

        let form = EntryFormState(
            purpose: .review,
            entry: entry,
            accounts: [account],
            categories: [fuel, household]
        )
        form.selectedAccountID = account.id
        form.selectedCategoryID = household.id
        try form.save(ledger: LedgerService(context: context), recordsMerchantLearning: false)
        try inbox.confirm(
            entry,
            account: form.selectedAccount,
            category: form.selectedCategory,
            suggestedCategory: fuel
        )

        let outcome = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)

        #expect(outcome.outcome == .corrected)
        #expect(outcome.origin == .explicit)
        #expect(outcome.suggestedCategoryID == fuel.id)
        #expect(outcome.chosenCategoryID == household.id)
        #expect(!outcome.acceptedSuggestion)
        #expect(outcome.countsAsCategoryConfirmation)
    }

    @Test("Changing the suggested account records a correction")
    func recordsAccountCorrection() throws {
        let (inbox, context) = try makeServices()
        let suggested = Account(name: "M-Pesa", kind: .mobileMoney)
        let chosen = Account(name: "Bank", kind: .bank)
        context.insert(suggested)
        context.insert(chosen)
        let fuel = try category("Fuel", in: context)
        let entry = pendingEntry(payee: "Shell Bellevue", in: context)

        let form = EntryFormState(
            purpose: .review,
            entry: entry,
            accounts: [suggested, chosen],
            categories: [fuel]
        )
        form.selectedAccountID = chosen.id
        form.selectedCategoryID = fuel.id
        try form.save(ledger: LedgerService(context: context), recordsMerchantLearning: false)
        try inbox.confirm(
            entry,
            account: chosen,
            category: fuel,
            suggestedCategory: fuel,
            suggestedAccount: suggested
        )

        let outcome = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)

        #expect(outcome.outcome == .corrected)
        #expect(outcome.suggestedCategoryID == fuel.id)
        #expect(outcome.chosenCategoryID == fuel.id)
        #expect(outcome.suggestedAccountID == suggested.id)
        #expect(outcome.chosenAccountID == chosen.id)
    }

    @Test("Choosing no category records a blank outcome, not a confirmation")
    func recordsBlank() throws {
        let (inbox, context) = try makeServices()
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        context.insert(account)
        let fuel = try category("Fuel", in: context)
        let entry = pendingEntry(payee: "Shell Bellevue", in: context)

        let form = EntryFormState(
            purpose: .review,
            entry: entry,
            accounts: [account],
            categories: [fuel]
        )
        form.selectedAccountID = account.id
        form.selectedCategoryID = nil
        try form.save(ledger: LedgerService(context: context), recordsMerchantLearning: false)
        try inbox.confirm(
            entry,
            account: form.selectedAccount,
            category: nil,
            suggestedCategory: fuel
        )

        let outcome = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)

        #expect(outcome.outcome == .noCategory)
        #expect(outcome.origin == .explicit)
        #expect(outcome.isExplicitUserChoice)
        #expect(!outcome.countsAsCategoryConfirmation)
        #expect(outcome.suggestedCategoryID == fuel.id)
        #expect(outcome.chosenCategoryID == nil)
    }

    @Test("A split records both categories and is not flattened")
    func recordsSplit() throws {
        let (inbox, context) = try makeServices()
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        context.insert(account)
        let fuel = try category("Fuel", in: context)
        let household = try category("Household", in: context)
        let entry = pendingEntry(payee: "Shell Bellevue", in: context)

        let form = EntryFormState(
            purpose: .review,
            entry: entry,
            accounts: [account],
            categories: [fuel, household]
        )
        form.amountText = "100"
        form.selectedAccountID = account.id
        form.lineDrafts = [
            LineDraft(amountText: "60", categoryID: fuel.id),
            LineDraft(amountText: "40", categoryID: household.id),
        ]
        try form.save(ledger: LedgerService(context: context), recordsMerchantLearning: false)
        try inbox.confirm(
            entry,
            account: form.selectedAccount,
            category: nil,
            suggestedCategory: fuel
        )

        let outcome = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)

        #expect(entry.orderedLines.count == 2)
        #expect(outcome.outcome == .split)
        #expect(outcome.wasSplit)
        #expect(outcome.splitCategoryIDs == [fuel.id, household.id])
        #expect(outcome.chosenCategoryID == nil)
        #expect(outcome.countsAsCategoryConfirmation)
    }

    @Test("Ignoring is explicit but never counts as a category confirmation")
    func recordsIgnore() throws {
        let (inbox, context) = try makeServices()
        let entry = pendingEntry(payee: "Shell", in: context)
        entry.ingestFingerprint = "fingerprint"
        try context.save()

        try inbox.ignore(entry, reason: .notATransaction)

        let outcome = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)

        #expect(outcome.outcome == .ignored)
        #expect(outcome.origin == .explicit)
        #expect(outcome.isExplicitUserChoice)
        #expect(!outcome.countsAsCategoryConfirmation)
        #expect(outcome.chosenCategoryID == nil)

        try inbox.undoAutoIgnore(entry)

        #expect(try context.fetchCount(FetchDescriptor<SuggestionOutcome>()) == 0)
    }

    @Test("Filing automatically is recorded but never counts as explicit confirmation")
    func recordsAutomaticFiling() throws {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        try SeedService(context: context).seedIfNeeded()
        let accounts = AccountService(context: context)
        _ = try accounts.create(name: "M-Pesa", kind: .mobileMoney)
        let fuel = try category("Fuel", in: context)

        let memory = MerchantMemory(
            merchantKey: MerchantKey.normalise("Nixomb Limited - Shell Bellevue"),
            displayName: "Shell Bellevue"
        )
        memory.category = fuel
        memory.autoApply = true
        context.insert(memory)
        try context.save()

        let outcome = try IngestService(context: context).ingest(text: paid, sender: "M-PESA")
        let entry = try #require(
            try context.fetch(FetchDescriptor<LedgerEntry>()).first { $0.id == outcome.entryID }
        )

        #expect(entry.status == .confirmed)

        let recorded = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)
        #expect(recorded.outcome == .automaticallyFiled)
        #expect(recorded.origin == .automatic)
        #expect(!recorded.isExplicitUserChoice)
        #expect(!recorded.countsAsCategoryConfirmation)
        #expect(recorded.suggestedCategoryID == fuel.id)
        #expect(recorded.chosenCategoryID == fuel.id)
        #expect(recorded.merchantKey == MerchantKey.normalise("Nixomb Limited - Shell Bellevue"))

        // Automatic filing must not teach merchant memory as if the user had chosen.
        #expect(memory.timesSeen == 0)
    }

    @Test("An unreviewed value is not an explicit confirmation")
    func unreviewedIsNotExplicit() throws {
        let (_, context) = try makeServices()
        let fuel = try category("Fuel", in: context)
        let entry = pendingEntry(payee: "Shell Bellevue", in: context)

        let outcome = try SuggestionOutcomeService(context: context).record(
            entry: entry,
            outcome: .accepted,
            origin: .unreviewed,
            suggestedCategory: fuel,
            chosenCategory: fuel
        )

        #expect(!outcome.isExplicitUserChoice)
        #expect(!outcome.countsAsCategoryConfirmation)
        #expect(!outcome.acceptedSuggestion)
    }

    @Test("An edited payee is captured without storing the message text")
    func payeeEditContext() throws {
        let (inbox, context) = try makeServices()
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        context.insert(account)
        let fuel = try category("Fuel", in: context)
        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 10_000,
            payee: "NIXOMB LIMITED - SHELL BELLEVUE",
            source: .message
        )
        entry.ingestPayee = entry.payee
        entry.status = .needsReview
        context.insert(entry)

        let form = EntryFormState(
            purpose: .review,
            entry: entry,
            accounts: [account],
            categories: [fuel]
        )
        form.payee = "Shell Bellevue"
        form.selectedAccountID = account.id
        form.selectedCategoryID = fuel.id
        try form.save(ledger: LedgerService(context: context), recordsMerchantLearning: false)
        try inbox.confirm(
            entry,
            account: form.selectedAccount,
            category: form.selectedCategory,
            suggestedCategory: fuel
        )

        let outcome = try #require(try context.fetch(FetchDescriptor<SuggestionOutcome>()).first)
        #expect(outcome.payeeEdited)
        #expect(outcome.merchantKey == "shell bellevue")
        #expect(outcome.merchantDisplayName == "Shell Bellevue")
    }

    @Test("An outcome can be removed and a merchant's learning forgotten through an alias")
    func removeAndForget() throws {
        let (inbox, context) = try makeServices()
        let fuel = try category("Fuel", in: context)
        let entry = pendingEntry(payee: "Shell Bellevue", in: context)
        let aliasEntry = pendingEntry(payee: "Shell Bellevue Nairobi", in: context)
        let categoriser = CategoriserService(context: context)
        try categoriser.learn(payee: "Shell Bellevue", category: fuel)
        try categoriser.confirmAlias(payee: "Shell Bellevue Nairobi", merchantKey: "shell bellevue")

        let first = try SuggestionOutcomeService(context: context).record(
            entry: entry,
            outcome: .accepted,
            origin: .explicit,
            suggestedCategory: fuel,
            chosenCategory: fuel
        )

        try inbox.deleteSuggestionOutcome(first)
        #expect(try context.fetchCount(FetchDescriptor<SuggestionOutcome>()) == 0)

        let outcomeStore = SuggestionOutcomeService(context: context)
        _ = try outcomeStore.record(
            entry: entry,
            outcome: .accepted,
            origin: .explicit,
            suggestedCategory: fuel,
            chosenCategory: fuel
        )
        _ = try outcomeStore.record(
            entry: aliasEntry,
            outcome: .accepted,
            origin: .explicit,
            suggestedCategory: fuel,
            chosenCategory: fuel
        )
        #expect(try context.fetchCount(FetchDescriptor<SuggestionOutcome>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<MerchantMemory>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<MerchantAlias>()) == 1)

        // Forgetting through the canonical name removes the alias and both audit rows.
        let removed = try inbox.forgetMerchantLearning(for: "Shell Bellevue")

        #expect(removed >= 2)
        #expect(try context.fetchCount(FetchDescriptor<SuggestionOutcome>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<MerchantMemory>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<MerchantAlias>()) == 0)
    }

    @Test("Suggestion outcomes round-trip through a backup")
    func backupRoundTrip() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let category = SpendingCategory(name: "Fuel", symbolName: "fuelpump", colorHex: "#FF9500")
        source.insert(category)
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        source.insert(account)
        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 10_000,
            payee: "Shell Bellevue",
            source: .message
        )
        entry.account = account
        source.insert(entry)
        try source.save()

        let outcome = try SuggestionOutcomeService(context: source).record(
            entry: entry,
            outcome: .corrected,
            origin: .explicit,
            suggestedCategory: nil,
            chosenCategory: category,
            chosenAccount: account,
            merchantLearning: .rememberMerchant
        )

        let data = try ExportService(context: source).backupData()
        let target = ModelContext(try ModelContainerFactory.make(inMemory: true))
        _ = try ExportService(context: target).restore(data: data)

        let restored = try #require(try target.fetch(FetchDescriptor<SuggestionOutcome>()).first)

        #expect(restored.id == outcome.id)
        #expect(restored.outcome == .corrected)
        #expect(restored.origin == .explicit)
        #expect(restored.merchantKey == "shell bellevue")
        #expect(restored.entryID == entry.id)
        #expect(restored.accountID == account.id)
        #expect(restored.amountMinor == 10_000)
        #expect(restored.currencyCode == entry.currencyCode)
        #expect(restored.chosenCategoryID == category.id)
        #expect(restored.suggestedCategoryID == nil)
        #expect(restored.merchantLearning == .rememberMerchant)
    }

    @Test("A backup written before the learning choice restores as just this time")
    func legacyBackupDefaultsToJustThisTime() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let category = SpendingCategory(name: "Fuel", symbolName: "fuelpump", colorHex: "#FF9500")
        source.insert(category)
        let entry = LedgerEntry(
            kind: .expense,
            amountMinor: 10_000,
            payee: "Shell Bellevue",
            source: .message
        )
        source.insert(entry)
        try source.save()

        _ = try SuggestionOutcomeService(context: source).record(
            entry: entry,
            outcome: .accepted,
            origin: .explicit,
            suggestedCategory: category,
            chosenCategory: category
        )

        let data = try ExportService(context: source).backupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var outcomes = try #require(object["suggestionOutcomes"] as? [[String: Any]])

        for index in outcomes.indices {
            outcomes[index].removeValue(forKey: "merchantLearningChoiceRaw")
        }

        object["suggestionOutcomes"] = outcomes
        object.removeValue(forKey: "checksum")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let target = ModelContext(try ModelContainerFactory.make(inMemory: true))
        _ = try ExportService(context: target).restore(data: legacy)

        let restored = try #require(try target.fetch(FetchDescriptor<SuggestionOutcome>()).first)
        #expect(restored.merchantLearning == .justThisTime)
    }

    @Test("A backup without suggestion outcomes still restores")
    func legacyBackupWithoutOutcomes() throws {
        let sourceContainer = try ModelContainerFactory.make(inMemory: true)
        let source = ModelContext(sourceContainer)
        let account = Account(name: "M-Pesa", kind: .mobileMoney)
        source.insert(account)
        try source.save()

        let data = try ExportService(context: source).backupData()
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "suggestionOutcomes")
        object.removeValue(forKey: "checksum")
        let legacy = try JSONSerialization.data(withJSONObject: object)

        let target = ModelContext(try ModelContainerFactory.make(inMemory: true))
        _ = try ExportService(context: target).restore(data: legacy)

        #expect(try target.fetchCount(FetchDescriptor<SuggestionOutcome>()) == 0)
        #expect(try target.fetchCount(FetchDescriptor<Account>()) == 1)
    }
}
