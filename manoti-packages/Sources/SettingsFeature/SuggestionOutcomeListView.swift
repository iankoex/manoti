//
//  SuggestionOutcomeListView.swift
//  SettingsFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

/// What Manoti recorded about suggestions, so a wrong or unwanted lesson can be removed.
struct SuggestionOutcomeListView: View {
    @Environment(InboxService.self) private var inboxService

    @State private var outcomes: [SuggestionOutcome] = []
    @State private var isConfirmingClear = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if outcomes.isEmpty {
                Text(
                    "Nothing recorded yet. Confirming a review or correcting a category records what happened to the suggestion."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else {
                ForEach(outcomes) { outcome in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(title(for: outcome))
                                .font(.subheadline.weight(.medium))

                            Spacer(minLength: 8)

                            Text(outcome.outcome.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Text(subtitle(for: outcome))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .contextMenu {
                        Button("Delete record", systemImage: "trash", role: .destructive) {
                            delete(outcome)
                        }

                        if !outcome.merchantKey.isEmpty {
                            Button("Forget this merchant", systemImage: "trash.slash", role: .destructive) {
                                forget(outcome)
                            }
                        }
                    }
                }
                .onDelete(perform: delete)
            }
        }
        .navigationTitle("Learned suggestions")
        .toolbar {
            if !outcomes.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button("Clear all", role: .destructive) {
                        isConfirmingClear = true
                    }
                }
            }
        }
        .confirmationDialog(
            "Delete all suggestion history?",
            isPresented: $isConfirmingClear,
            titleVisibility: .visible
        ) {
            Button("Delete all records", role: .destructive) {
                clearAll()
            }

            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the audit records only. Merchant memory and ledger entries stay.")
        }
        .onManotiDataChange { reload() }
        .task { reload() }
        .alert(
            "Could not update learning",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func title(for outcome: SuggestionOutcome) -> String {
        outcome.merchantDisplayName.isEmpty ? "Unknown merchant" : outcome.merchantDisplayName
    }

    private func subtitle(for outcome: SuggestionOutcome) -> String {
        let when = outcome.createdAt.formatted(date: .abbreviated, time: .shortened)
        var parts = [outcome.origin.displayName]

        if outcome.wasSplit {
            parts.append("split")
        }

        if outcome.payeeEdited {
            parts.append("payee edited")
        }

        if outcome.isExplicitUserChoice {
            parts.append(outcome.merchantLearning.displayName)
        }

        parts.append(when)
        return parts.joined(separator: " · ")
    }

    private func reload() {
        outcomes = (try? inboxService.suggestionOutcomes()) ?? []
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            try? inboxService.deleteSuggestionOutcome(outcomes[index])
        }

        reload()
    }

    private func delete(_ outcome: SuggestionOutcome) {
        do {
            try inboxService.deleteSuggestionOutcome(outcome)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func forget(_ outcome: SuggestionOutcome) {
        do {
            try inboxService.forgetMerchantLearning(for: outcome.merchantDisplayName)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func clearAll() {
        do {
            _ = try inboxService.deleteAllSuggestionOutcomes()
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
