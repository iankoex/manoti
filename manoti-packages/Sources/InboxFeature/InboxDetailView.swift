//
//  InboxDetailView.swift
//  InboxFeature
//

import AppModels
import AppServices
import EntryFormFeature
import Modifiers
import SwiftUI

struct InboxDetailView: View {
    let entry: LedgerEntry

    @Environment(\.dismiss) private var dismiss
    @Environment(AccountService.self) private var accountService
    @Environment(CategoryService.self) private var categoryService
    @Environment(TagService.self) private var tagService
    @Environment(LedgerService.self) private var ledgerService
    @Environment(InboxService.self) private var inboxService
    @Environment(TransferService.self) private var transferService
    @Environment(LoanService.self) private var loanService
    @Environment(\.manotiAmountsHidden) private var amountsHidden

    @State private var state: EntryFormState
    @State private var alwaysFile = false
    @State private var merchantLearning: MerchantLearningChoice = .justThisTime
    @State private var similarMerchantKey: String?
    @State private var similarMerchantName: String?
    @State private var sameMerchantAsSimilar = false
    @State private var suggestedCategory: SpendingCategory?
    @State private var suggestedAccount: Account?
    @State private var splitTemplate: SplitTemplate?
    @State private var possibleDuplicate: LedgerEntry?
    @State private var isConfirmingIgnore = false
    @State private var isConfirmingConversion = false
    @State private var errorMessage: String?

    init(entry: LedgerEntry) {
        self.entry = entry
        _state = State(initialValue: EntryFormState(purpose: .review, entry: entry))
    }

    var body: some View {
        NavigationStack {
            EntryFormView(state: state, showsKindControl: true, splitTemplate: splitTemplate) {
                reviewLearningSection
            } footer: {
                footer
            }
            .navigationTitle("Review")
            .navigationBarTitleDisplayModeInlineCompat()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", action: dismiss.callAsFunction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirm", action: confirm)
                        .buttonStyle(.glassProminent)
                        .disabled(!state.canSave)
                }
            }
            .task { load() }
            .alert(
                "Could not update this entry",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .confirmationDialog(
                "Ignore this message?",
                isPresented: $isConfirmingIgnore,
                titleVisibility: .visible
            ) {
                Button("It isn't a transaction") { ignore(.notATransaction) }
                Button("I recorded it elsewhere") { ignore(.duplicate) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Manoti remembers this message pattern so it needs less attention next time.")
            }
            .confirmationDialog(
                "Turn this entry into a transfer?",
                isPresented: $isConfirmingConversion,
                titleVisibility: .visible
            ) {
                Button("Convert to transfer", role: .destructive) { performConfirm() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The split lines and tags on this entry will be removed. A transfer has no categories.")
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if let possibleDuplicate {
            Label {
                Text(
                    "Possible duplicate of \(duplicateTitle(possibleDuplicate)). Nothing is linked automatically."
                )
            } icon: {
                Image(systemName: "questionmark.circle")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        if !entry.rawMessage.isEmpty {
            DisclosureGroup {
                if amountsHidden {
                    AmountsHiddenPlaceholder("Message hidden")
                } else {
                    Text(entry.rawMessage)
                        .font(.caption)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Original message")
                        .font(.subheadline)

                    Text(
                        "\(messageSenderLabel) · Received \(entry.createdAt.formatted(date: .abbreviated, time: .shortened))"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
        }

        Button(role: .destructive) {
            isConfirmingIgnore = true
        } label: {
            Text("Ignore this message")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
    }

    @ViewBuilder
    private var reviewLearningSection: some View {
        if !entry.payee.isEmpty, !state.isTransferForm, state.link != .loan {
            VStack(alignment: .leading, spacing: 8) {
                Text("Future learning")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                VStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker("Future learning", selection: $merchantLearning) {
                            Text("This transaction only")
                                .tag(MerchantLearningChoice.justThisTime)

                            Text("Remember this merchant")
                                .tag(MerchantLearningChoice.rememberMerchant)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        Text(learningFootnote)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                    if let similarMerchantName, similarMerchantKey != nil {
                        Divider()
                            .padding(.leading, 14)

                        Toggle(isOn: $sameMerchantAsSimilar) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Same merchant as \(similarMerchantName)?")
                                    .font(.subheadline)

                                Text("Merges this spelling into that merchant’s history only when you confirm.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    }

                    Divider()
                        .padding(.leading, 14)

                    Toggle(isOn: $alwaysFile) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Skip Review for future matches")
                                .font(.subheadline)

                            Text("Files future matches automatically when the match is confident.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                    if alwaysFile {
                        Text(
                            "Manoti will remember this category and account to file future matches automatically."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 12)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
            }
            .onChange(of: alwaysFile) { _, enabled in
                if enabled {
                    merchantLearning = .rememberMerchant
                }
            }
            .onChange(of: merchantLearning) { _, choice in
                if choice == .justThisTime, alwaysFile {
                    alwaysFile = false
                }
            }
        }
    }

    private var learningFootnote: String {
        switch merchantLearning {
            case .justThisTime:
                return "Use your choices for this transaction. Manoti won’t save them as this merchant’s preference."
            case .rememberMerchant:
                if state.isSplit {
                    return
                        "Use these categories for future suggestions from this merchant, including this split. Transactions will still appear in Review."
                }

                return
                    "Use this category and account for future suggestions from this merchant. Transactions will still appear in Review."
        }
    }

    private var messageSenderLabel: String {
        let sender = entry.messageSender.trimmingCharacters(in: .whitespacesAndNewlines)
        return sender.isEmpty ? "Unknown sender" : sender
    }

    private func load() {
        state.reload(accountService: accountService, categoryService: categoryService, tagService: tagService)
        let suggestions = (try? inboxService.suggestions(for: entry)) ?? []
        // Only call it a suggestion when the screen actually applied it. An entry that
        // already carries a category was not offered this one.
        let appliedSuggestion = entry.orderedLines.first?.category == nil ? suggestions.first : nil
        suggestedCategory = appliedSuggestion?.category
        similarMerchantKey = appliedSuggestion?.similarMerchantKey
        similarMerchantName = appliedSuggestion?.similarMerchantDisplayName
        state.applySuggestion(appliedSuggestion)

        // Routing could not identify the account; the merchant's own history is a
        // better guess than the first account in the list.
        if entry.account == nil, let account = inboxService.suggestedAccount(for: entry) {
            state.selectedAccountID = account.id
            suggestedAccount = account
        }

        alwaysFile = inboxService.autoApply(for: entry.payee)
        if alwaysFile {
            merchantLearning = .rememberMerchant
        }
        splitTemplate = try? inboxService.splitTemplate(for: entry)
        possibleDuplicate = inboxService.possibleDuplicate(of: entry)
    }

    private func confirm() {
        if state.conversionDropsSplitOrTags {
            isConfirmingConversion = true
            return
        }

        performConfirm()
    }

    private func performConfirm() {
        do {
            if state.convertsToTransfer {
                _ = try state.save(ledger: ledgerService, transfer: transferService)
                dismiss()
                return
            }

            if state.link == .loan {
                _ = try state.save(ledger: ledgerService, loan: loanService)
                try inboxService.confirm(
                    entry,
                    account: state.selectedAccount,
                    category: nil,
                    suggestedCategory: suggestedCategory,
                    suggestedAccount: suggestedAccount,
                    merchantLearning: merchantLearning,
                    aliasMerchantKey: nil
                )
                dismiss()
                return
            }

            // Apply the edited fields first, then confirm. The form must not learn by
            // itself: review learning is opt-in and recorded by `confirm`.
            try state.save(ledger: ledgerService, recordsMerchantLearning: false)
            try inboxService.confirm(
                entry,
                account: state.selectedAccount,
                category: state.selectedCategory,
                suggestedCategory: suggestedCategory,
                suggestedAccount: suggestedAccount,
                merchantLearning: merchantLearning,
                aliasMerchantKey: sameMerchantAsSimilar ? similarMerchantKey : nil
            )

            if !entry.payee.isEmpty {
                try inboxService.setAutoApply(
                    alwaysFile,
                    for: entry.payee,
                    category: state.selectedCategory,
                    account: state.selectedAccount
                )
            }

            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func ignore(_ reason: IngestMemoryReason) {
        do {
            try inboxService.ignore(entry, reason: reason)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func duplicateTitle(_ entry: LedgerEntry) -> String {
        let name = entry.payee.isEmpty ? entry.kind.displayName : entry.payee
        let when = entry.occurredAt.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return "\(name) on \(when)"
    }
}

extension View {
    @ViewBuilder
    fileprivate func navigationBarTitleDisplayModeInlineCompat() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
