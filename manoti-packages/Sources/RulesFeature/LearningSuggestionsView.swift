//
//  LearningSuggestionsView.swift
//  RulesFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftData
import _SwiftData_SwiftUI
import SwiftUI

struct LearningSuggestionsView: View {
    @Environment(\.modelContext) private var context

    @State private var suggestions: [LearningSuggestion] = []
    @State private var statusMessage: String?

    var body: some View {
        List {
            if suggestions.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Nothing to suggest yet", systemImage: "sparkles")
                            .font(.headline)

                        Text(
                            "After you explicitly file the same merchant under the same category a few times, a rule draft will appear here."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            } else {
                Section {
                    ForEach(suggestions) { suggestion in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(suggestion.merchantName) → \(suggestion.categoryName)")
                                .font(.headline)

                            Text(
                                suggestion.count == 1
                                    ? "Chosen explicitly once"
                                    : "Chosen explicitly \(suggestion.count) times"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)

                            Button("Create rule") {
                                create(suggestion)
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)
                    }
                } footer: {
                    Text(
                        "Creating a rule only suggests this category in Review. It does not file transactions automatically."
                    )
                }
            }
        }
        .navigationTitle("Learning suggestions")
        .onManotiDataChange { reload() }
        .alert(
            "Learning suggestion",
            isPresented: Binding(
                get: { statusMessage != nil },
                set: { if !$0 { statusMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(statusMessage ?? "")
        }
    }

    private func reload() {
        suggestions = (try? LearningSuggestionService(context: context).suggestions()) ?? []
    }

    private func create(_ suggestion: LearningSuggestion) {
        do {
            let rule = try LearningSuggestionService(context: context).createRule(from: suggestion)
            statusMessage = "Created “\(rule.name)”."
            reload()
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}
