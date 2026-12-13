//
//  MessageAnalysisView.swift
//  InboxFeature
//

import AppModels
import AppServices
import SwiftUI

/// Read-only Phase 1 preview. It never creates a rule or a ledger entry.
public struct MessageAnalysisView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MessageAnalysisService.self) private var analysisService
    @Environment(InboxService.self) private var inboxService

    @State private var availability: MessageAnalysisAvailability = .unknown
    @State private var state: AnalysisState = .idle
    @State private var messageCount = 0
    @State private var templates: [MessageAnalysisTemplate] = []
    @State private var pairs: [MessagePairSuggestion] = []
    @State private var pendingPair: MessagePairSuggestion?
    @State private var pairMessage: String?
    @State private var errorMessage: String?
    @State private var analysisTask: Task<Void, Never>?

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if !availability.canAnalyze {
                    unavailableState
                } else {
                    switch state {
                        case .idle:
                            idleState
                        case .analyzing:
                            analyzingState
                        case .results:
                            resultsState
                        case .empty:
                            emptyState
                        case .failed:
                            failedState
                    }
                }
            }
            .navigationTitle("Analyze patterns")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        cancelAnalysis()
                        dismiss()
                    }
                }
            }
        }
        .confirmationDialog(
            "Treat these as the same movement?",
            isPresented: Binding(
                get: { pendingPair != nil },
                set: { if !$0 { pendingPair = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingPair
        ) { pair in
            Button("Retry both messages") {
                retry(pair)
            }
            Button("Cancel", role: .cancel) {}
        } message: { pair in
            Text(pair.reason.explanation)
        }
        .task { refresh() }
        .onDisappear { analysisTask?.cancel() }
    }

    private var idleState: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Label("On-device analysis", systemImage: "lock.shield")
                    .font(.headline)

                Text(availability.message)
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                Label(
                    messageCount == 1 ? "1 unreadable message" : "\(messageCount) unreadable messages",
                    systemImage: "questionmark.bubble"
                )
                .font(.subheadline.weight(.medium))

                Button {
                    startAnalysis()
                } label: {
                    Label(
                        messageCount == 1 ? "Analyze 1 message" : "Analyze \(messageCount) messages",
                        systemImage: "sparkles"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(messageCount == 0)

                Text(
                    "Manoti groups similar messages and shows proposed fields for review. Nothing is saved, and no message becomes a transaction."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    private var analyzingState: some View {
        VStack(spacing: 16) {
            ProgressView()
                .controlSize(.large)

            Text("Analyzing on this device…")
                .font(.headline)

            Text("Message text never leaves this device.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button("Cancel", role: .cancel) {
                cancelAnalysis()
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var resultsState: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review")
                        .font(.title2.weight(.semibold))
                    Text("These are candidates only. Nothing has been saved.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Text(
                        "\(templates.reduce(0) { $0 + $1.messageIDs.count }) message(s) across \(templates.count) pattern(s)."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                ForEach(templates) { template in
                    MessageAnalysisCard(template: template)
                }

                if !pairs.isEmpty {
                    pairsSection
                }

                if let pairMessage {
                    Text(pairMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No patterns found", systemImage: "sparkles")
        } description: {
            Text("Manoti could not find a reliable pattern in these messages. The manual Inbox actions still work.")
        } actions: {
            Button("Try again") {
                startAnalysis()
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var failedState: some View {
        ContentUnavailableView {
            Label("Analysis could not finish", systemImage: "exclamationmark.triangle")
        } description: {
            Text(errorMessage ?? "The on-device analysis could not be completed.")
        } actions: {
            Button("Try again") {
                startAnalysis()
            }
            .buttonStyle(.borderedProminent)

            Button("Check availability") {
                refresh()
            }
            .buttonStyle(.bordered)
        }
    }

    private var unavailableState: some View {
        ContentUnavailableView {
            Label(availability.title, systemImage: "sparkles")
        } description: {
            Text(availability.message)
        } actions: {
            Button("Check again") {
                refresh()
            }
            .buttonStyle(.bordered)
        }
    }

    private var pairsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Possible pairs")
                .font(.title3.weight(.semibold))

            Text("Reference matches are strong. Amount/time matches need your confirmation.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            ForEach(pairs) { pair in
                pairCard(pair)
            }
        }
        .padding(.top, 8)
    }

    private func pairCard(_ pair: MessagePairSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(pair.transaction.name) ↔ \(pair.confirmation.name)")
                .font(.headline)

            Text(pair.reason.explanation)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if case .sharedReference = pair.reason {
                Button("Retry both") {
                    retry(pair)
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Review pair") {
                    pendingPair = pair
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.thinMaterial, in: .rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
    }

    private func retry(_ pair: MessagePairSuggestion) {
        let messages = (try? inboxService.unparsed()) ?? []
        let ids = Set(pair.transaction.messageIDs + pair.confirmation.messageIDs)
        var retried = 0

        for message in messages where ids.contains(message.id) {
            if let outcome = try? inboxService.retry(message),
                outcome.status != .unrecognised
            {
                retried += 1
            }
        }

        pairMessage =
            retried == 0
            ? "Those messages are no longer in the Inbox."
            : "Retried \(retried) message(s). Normal correlation decides whether they link."
    }

    private func refresh() {
        availability = analysisService.availability
        messageCount = analysisService.activeMessageCount()
    }

    private func startAnalysis() {
        analysisTask?.cancel()
        errorMessage = nil
        templates = []
        pairs = []
        pairMessage = nil
        state = .analyzing

        analysisTask = Task {
            do {
                let result = try await analysisService.analyse()
                guard !Task.isCancelled else {
                    return
                }

                templates = result
                pairs = MessagePairSuggestionService.suggestions(for: result)
                state = result.isEmpty ? .empty : .results
            } catch let error as MessageAnalysisError {
                if case .cancelled = error {
                    state = .idle
                    return
                }

                errorMessage = error.errorDescription
                state = .failed
            } catch {
                guard !Task.isCancelled else {
                    state = .idle
                    return
                }

                errorMessage = error.localizedDescription
                state = .failed
            }
        }
    }

    private func cancelAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        if state == .analyzing {
            state = .idle
        }
    }
}

private enum AnalysisState: Equatable {
    case idle
    case analyzing
    case results
    case empty
    case failed
}

private struct MessageAnalysisCard: View {
    @Environment(MessageAnalysisRuleService.self) private var ruleService

    let template: MessageAnalysisTemplate

    @State private var candidate: ParseRuleCandidate?
    @State private var compileError: String?
    @State private var ruleMessage: String?
    @State private var ruleKind: LedgerEntryKind?
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(template.name)
                    .font(.headline)

                if !template.sender.isEmpty {
                    Text(template.sender)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let expectedResult = template.expectedResult {
                Label {
                    Text(expectedResult)
                } icon: {
                    Image(systemName: "arrow.right.circle")
                }
                .font(.subheadline)
                .foregroundStyle(.primary)
            }

            if !template.examples.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Examples")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(Array(template.examples.enumerated()), id: \.offset) { _, example in
                        Text(example)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(.quaternary, in: .rect(cornerRadius: 8))
                    }
                }
            }

            if !template.fields.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Fields")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    ForEach(template.fields) { field in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(field.label)
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 8)

                            Text(field.value)
                                .multilineTextAlignment(.trailing)

                            if field.isUncertain {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .accessibilityLabel("Uncertain")
                            }
                        }
                        .font(.subheadline)
                    }
                }
            }

            if !template.issues.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(template.issues, id: \.self) { issue in
                        Label(issue, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            ruleSection
        }
        .padding()
        .background(.thinMaterial, in: .rect(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(.quaternary, lineWidth: 1)
        }
        .task(id: template.id) {
            if ruleKind == nil {
                ruleKind = template.messageType
            }
            compile()
        }
        .onChange(of: ruleKind) { _, _ in
            compile()
        }
    }

    private var ruleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Rule")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if template.messagePurpose == .nonTransaction {
                Text("This message is not a money movement, so it cannot become a rule.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if template.isCashWithdrawal {
                Text("Cash withdrawals need an explicit account choice before a rule can be created.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                if template.messagePurpose == .transferLeg {
                    Text(
                        "The model thinks this is a transfer leg. If it is actually a payment to a merchant, choose Expense or Income."
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                }

                Picker("Rule type", selection: $ruleKind) {
                    Text("Choose").tag(Optional<LedgerEntryKind>.none)
                    Text("Expense").tag(Optional(LedgerEntryKind.expense))
                    Text("Income").tag(Optional(LedgerEntryKind.income))
                }
                .pickerStyle(.segmented)

                if ruleKind == nil {
                    Text("Choose Expense or Income to build a rule.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let candidate {
                    Text("Preview: \(template.expectedResult ?? template.name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("This rule will read \(template.messageIDs.count) message(s) in \(candidate.ruleSetName).")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    DisclosureGroup("Technical rule") {
                        Text(candidate.pattern)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    HStack {
                        Button("Save rule") {
                            save(retrying: false)
                        }

                        Button("Save & retry") {
                            save(retrying: true)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isSaving)

                    Text("A rule only reads future messages. It does not create a transaction by itself.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let compileError {
                    Text(compileError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            if let ruleMessage {
                Text(ruleMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func compile() {
        guard let ruleKind else {
            candidate = nil
            compileError = nil
            return
        }

        do {
            candidate = try ruleService.candidate(for: template, kind: ruleKind)
            compileError = nil
        } catch {
            candidate = nil
            compileError = error.localizedDescription
        }
    }

    private func save(retrying: Bool) {
        guard let candidate else {
            return
        }

        isSaving = true
        do {
            let result = try ruleService.save(
                candidate,
                selectedMessageIDs: Set(template.messageIDs),
                retrying: retrying ? template.messageIDs : []
            )
            ruleMessage =
                retrying
                ? "Rule saved. Retried \(result.retriedCount) message(s)."
                : "Rule saved in \(result.ruleSetName)."
        } catch {
            ruleMessage = error.localizedDescription
        }
        isSaving = false
    }
}
