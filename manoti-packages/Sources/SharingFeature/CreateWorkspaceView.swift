//
//  CreateWorkspaceView.swift
//  SharingFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

/// Creates any kind of shared space.
///
/// A suggestion can choose the kind, icon and a date range, but every space can hold the
/// same expenses, tags and activity.
public struct CreateWorkspaceView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WorkspaceService.self) private var workspaceService
    @Environment(WorkspaceIdentityStore.self) private var identity
    @Environment(SharingCentreService.self) private var sharingService
    @Environment(AppService.self) private var appService

    @State private var name = ""
    @State private var kind: WorkspaceKind = .custom
    @State private var selectedSuggestion: WorkspaceCreationSuggestion?
    @State private var currencyCode = CurrencyCatalog.defaultCurrency.code
    @State private var hasLoadedCurrency = false
    @State private var hasStartDate = false
    @State private var startDate = Date()
    @State private var hasEndDate = false
    @State private var endDate = Date()
    @State private var errorMessage: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                detailsSection
                suggestionsSection
                datesSection
                privacySection
            }
            .navigationTitle("New shared space")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: dismiss.callAsFunction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Create", action: create)
                        .buttonStyle(.glassProminent)
                        .disabled(!canCreate)
                }
            }
            .alert(
                "Could not create space",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .task {
                guard !hasLoadedCurrency else {
                    return
                }

                currencyCode = appService.displayCurrency.code
                hasLoadedCurrency = true
            }
        }
    }

    private var detailsSection: some View {
        Section {
            TextField(
                "Name",
                text: $name,
                prompt: Text(selectedSuggestion?.namePrompt ?? "e.g. A shared space")
            )

            Picker("Type", selection: kindSelection) {
                ForEach(WorkspaceKind.allCases) { workspaceKind in
                    Text(workspaceKind.displayName)
                        .tag(workspaceKind)
                }
            }

            Picker("Currency", selection: $currencyCode) {
                ForEach(CurrencyCatalog.supported) { currency in
                    Text("\(currency.code) — \(currencyName(currency))")
                        .tag(currency.code)
                }
            }
        } footer: {
            Text(
                "Name the space and choose what it is for. The currency is optional and defaults to your display currency."
            )
        }
    }

    private var suggestionsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: ManotiSpacing.small) {
                    ForEach(WorkspaceCreationSuggestion.allCases) { suggestion in
                        Button {
                            apply(suggestion)
                        } label: {
                            suggestionCard(suggestion)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, ManotiSpacing.tiny)
            }
        } header: {
            Text("Start from a suggestion")
        } footer: {
            Text(
                "Suggestions can prefill an icon, type and optional dates; you can change them, or create a space without choosing one."
            )
        }
    }

    private var datesSection: some View {
        Section {
            Toggle("Start date", isOn: $hasStartDate)
            if hasStartDate {
                DatePicker("Starts", selection: $startDate, displayedComponents: .date)
            }

            Toggle("End date", isOn: $hasEndDate)
            if hasEndDate {
                DatePicker("Ends", selection: $endDate, displayedComponents: .date)
            }
        } header: {
            Text("Dates")
        } footer: {
            if datesAreInvalid {
                Text("The end date must be on or after the start date.")
                    .foregroundStyle(.red)
            } else {
                Text("Dates are optional. They help group this space in the Sharing Centre.")
            }
        }
    }

    private var privacySection: some View {
        Section {
            SharingPreviewView()
        } header: {
            Text("What will be shared")
        } footer: {
            if sharingService.isAvailable {
                Text(
                    "Share expenses, tags, and activity with people you choose. This space starts on this device; use Invite people after creating it."
                )
            } else {
                Text(
                    "Share expenses, tags, and activity with people you choose. "
                        + (sharingService.unavailableExplanation
                            ?? "This space stays on this device until iCloud sharing is available.")
                )
            }
        }
    }

    private func suggestionCard(_ suggestion: WorkspaceCreationSuggestion) -> some View {
        let isSelected = selectedSuggestion == suggestion

        return VStack(alignment: .leading, spacing: ManotiSpacing.small) {
            Image(systemName: suggestion.symbolName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .frame(width: 28, height: 28)
                .background(
                    (isSelected ? Color.accentColor : Color.secondary).opacity(0.12),
                    in: .circle
                )

            Text(suggestion.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)

            Text(suggestion.subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
        }
        .frame(width: 132, alignment: .leading)
        .padding(ManotiSpacing.small)
        .background(
            (isSelected ? Color.accentColor : Color.secondary).opacity(isSelected ? 0.10 : 0.06),
            in: .rect(cornerRadius: 12)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.5) : Color.clear
                )
        }
        .contentShape(.rect)
    }

    private var kindSelection: Binding<WorkspaceKind> {
        Binding(
            get: { kind },
            set: { newKind in
                kind = newKind

                if selectedSuggestion?.kind != newKind {
                    selectedSuggestion = nil
                }
            }
        )
    }

    private var datesAreInvalid: Bool {
        hasStartDate && hasEndDate && endDate < startDate
    }

    private var canCreate: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !datesAreInvalid
    }

    private func currencyName(_ currency: Currency) -> String {
        Locale.current.localizedString(forCurrencyCode: currency.code) ?? currency.code
    }

    private func apply(_ suggestion: WorkspaceCreationSuggestion) {
        selectedSuggestion = suggestion
        kind = suggestion.kind

        if let dates = suggestion.suggestedDates() {
            hasStartDate = true
            startDate = dates.start
            hasEndDate = true
            endDate = dates.end
        }
    }

    private func create() {
        do {
            try workspaceService.createWorkspace(
                name: name,
                kind: kind,
                currencyCode: currencyCode,
                startDate: hasStartDate ? startDate : nil,
                endDate: hasEndDate ? endDate : nil,
                ownerParticipantID: identity.participantID,
                ownerDisplayName: identity.resolvedDisplayName
            )
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
