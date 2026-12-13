//
//  MessageAnalysisLabView.swift
//  SettingsFeature
//

#if DEBUG

import AppModels
import AppPackageExtensions
import AppServices
import SwiftData
import SwiftUI

/// Developer-only verification for the on-device message analyser.
///
/// Runs a known set of synthetic bank messages and compares extracted fields with the
/// expected answers. It can also leave the same messages in the real Could not read list so a
/// person can run Analyze from the Inbox. Debug builds only.
struct MessageAnalysisLabView: View {
    @Environment(\.modelContext) private var context

    private let analyser = FoundationModelMessageAnalyser()

    @State private var availability: MessageAnalysisAvailability = .unknown
    @State private var results: [LabResult] = []
    @State private var isRunning = false
    @State private var sampleStatus: String?

    var body: some View {
        List {
            Section {
                LabeledContent("Availability") {
                    Text(availability.title)
                        .foregroundStyle(.secondary)
                }

                Button {
                    runAll()
                } label: {
                    Label(isRunning ? "Running…" : "Run all samples", systemImage: "play.circle")
                }
                .disabled(isRunning || !availability.canAnalyze)
            } footer: {
                Text(
                    "Synthetic messages only. The analyser is asked to extract amount, date, merchant, reference, fee and balance. Nothing is saved."
                )
            }

            Section {
                Button {
                    seedSamples()
                } label: {
                    Label("Add samples to Inbox", systemImage: "tray.and.arrow.down")
                }

                Button(role: .destructive) {
                    removeSamples()
                } label: {
                    Label("Remove samples from Inbox", systemImage: "trash")
                }

                if let sampleStatus {
                    Text(sampleStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Could not read samples")
            } footer: {
                Text(
                    "Adds the six synthetic messages below to the real Could not read list. Leave them there to try Analyze yourself, or remove them again."
                )
            }

            if !results.isEmpty {
                Section("Results") {
                    ForEach(results) { result in
                        resultRow(result)
                    }
                }
            }
        }
        .navigationTitle("Analysis lab")
        .onAppear {
            availability = analyser.availability
        }
    }

    private func resultRow(_ result: LabResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(result.sample.title)
                    .font(.headline)

                Spacer()

                if result.isPass {
                    Label("Pass", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                } else {
                    Label("Review", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }

            if let error = result.error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            ForEach(result.checks) { check in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: check.matches ? "checkmark" : "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(check.matches ? .green : .orange)

                    Text(check.expectation)
                        .font(.caption)
                }
            }

            if let template = result.template {
                if !template.fields.isEmpty {
                    Divider()
                    ForEach(template.fields) { field in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(field.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 8)

                            Text(field.value)
                                .font(.caption)
                                .multilineTextAlignment(.trailing)

                            if field.isUncertain {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }

                if !template.issues.isEmpty {
                    Text(template.issues.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }

            Text(result.sample.text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .padding(.vertical, 4)
    }

    private func seedSamples() {
        do {
            let existing = try context.fetch(FetchDescriptor<UnparsedMessage>())
            let existingHashes = Set(existing.map(\.dedupeHash).filter { !$0.isEmpty })
            var inserted = 0

            for sample in Self.samples {
                let hash = IngestService.dedupeHash(sender: sample.sender, text: sample.text)
                guard !existingHashes.contains(hash) else {
                    continue
                }

                context.insert(
                    UnparsedMessage(
                        rawText: sample.text,
                        sender: sample.sender,
                        receivedAt: Date(),
                        reason: "Developer sample",
                        dedupeHash: hash
                    )
                )
                inserted += 1
            }

            try context.save()
            ManotiNotifications.postDataChanged()
            sampleStatus = inserted == 0 ? "The samples are already in the Inbox." : "Added \(inserted) sample message(s)."
        } catch {
            sampleStatus = error.localizedDescription
        }
    }

    private func removeSamples() {
        do {
            let hashes = Set(
                Self.samples.map { IngestService.dedupeHash(sender: $0.sender, text: $0.text) }
            )
            let rows = try context.fetch(FetchDescriptor<UnparsedMessage>())
            var removed = 0

            for row in rows where hashes.contains(row.dedupeHash) {
                context.delete(row)
                removed += 1
            }

            try context.save()
            ManotiNotifications.postDataChanged()
            sampleStatus = removed == 0 ? "No developer samples were found." : "Removed \(removed) sample message(s)."
        } catch {
            sampleStatus = error.localizedDescription
        }
    }

    private func runAll() {
        isRunning = true
        results = []
        availability = analyser.availability

        Task {
            var collected: [LabResult] = []

            for sample in Self.samples {
                let input = MessageAnalysisInput(
                    id: UUID(),
                    sender: sample.sender,
                    rawText: sample.text,
                    receivedAt: Date()
                )
                let group = MessageAnalysisGroup(
                    id: sample.title,
                    sender: sample.sender,
                    messages: [input]
                )

                do {
                    let templates = try await analyser.analyse([group])
                    collected.append(
                        LabResult(sample: sample, template: templates.first, error: nil)
                    )
                } catch {
                    collected.append(
                        LabResult(sample: sample, template: nil, error: error.localizedDescription)
                    )
                }
            }

            results = collected
            isRunning = false
        }
    }

    private static let samples: [LabSample] = [
        LabSample(
            title: "Mobile money payment",
            sender: "M-PESA",
            text: "QGH7ABC12D Confirmed. KES 1,200.00 sent to Cafe Central on 1/12/26 at 10:00 AM. New M-PESA balance is KES 4,500.00. Transaction cost KES 12.00.",
            expectations: [
                .init(field: "amount", expected: "KES 1,200.00", label: "Amount 1,200.00"),
                .init(field: "dateTime", expected: "1/12/26", label: "Date 1/12/26"),
                .init(field: "dateTime", expected: "10:00", label: "Time 10:00"),
                .init(field: "merchant", expected: "Cafe Central", label: "Merchant Cafe Central"),
                .init(field: "reference", expected: "QGH7ABC12D", label: "Reference QGH7ABC12D"),
                .init(field: "fee", expected: "KES 12.00", label: "Fee 12.00"),
                .init(field: "balance", expected: "KES 4,500.00", label: "Balance 4,500.00"),
            ],
            expectsNoAmount: false
        ),
        LabSample(
            title: "Bank debit alert",
            sender: "BANK",
            text: "Dear JOHN, a debit of KES 2,450.50 was made on your account at NAIVAS SUPERMARKET on 05/12/2026 at 14:32. Available balance KES 20,000.00. Ref: TXN998877.",
            expectations: [
                .init(field: "amount", expected: "KES 2,450.50", label: "Amount 2,450.50"),
                .init(field: "dateTime", expected: "05/12/2026", label: "Date 05/12/2026"),
                .init(field: "dateTime", expected: "14:32", label: "Time 14:32"),
                .init(field: "merchant", expected: "NAIVAS SUPERMARKET", label: "Merchant NAIVAS SUPERMARKET"),
                .init(field: "reference", expected: "TXN998877", label: "Reference TXN998877"),
                .init(field: "balance", expected: "KES 20,000.00", label: "Balance 20,000.00"),
            ],
            expectsNoAmount: false
        ),
        LabSample(
            title: "Card purchase",
            sender: "CARD",
            text: "Your card ending 4321 was used for KES 780.00 at UBER EATS on 04/12/26 19:45. Transaction ID: UBR778812. No action needed.",
            expectations: [
                .init(field: "amount", expected: "KES 780.00", label: "Amount 780.00"),
                .init(field: "dateTime", expected: "04/12/26", label: "Date 04/12/26"),
                .init(field: "dateTime", expected: "19:45", label: "Time 19:45"),
                .init(field: "merchant", expected: "UBER EATS", label: "Merchant UBER EATS"),
                .init(field: "reference", expected: "UBR778812", label: "Reference UBR778812"),
            ],
            expectsNoAmount: false
        ),
        LabSample(
            title: "Ambiguous amounts",
            sender: "BANK",
            text: "Alert: KES 500.00 debited. Fee KES 25.00. Balance KES 9,500.00. Ref ABC12345.",
            expectations: [
                .init(field: "amount", expected: "KES 500.00", label: "Amount 500.00"),
                .init(field: "fee", expected: "KES 25.00", label: "Fee 25.00"),
                .init(field: "balance", expected: "KES 9,500.00", label: "Balance 9,500.00"),
            ],
            expectsNoAmount: false
        ),
        LabSample(
            title: "Income",
            sender: "BANK",
            text: "You have received KES 15,000.00 from ACME PAYROLL on 03/12/26 at 09:00 AM. Ref PAY998877. New balance KES 24,500.00.",
            expectations: [
                .init(field: "amount", expected: "KES 15,000.00", label: "Amount 15,000.00"),
                .init(field: "dateTime", expected: "03/12/26", label: "Date 03/12/26"),
                .init(field: "dateTime", expected: "09:00", label: "Time 09:00"),
                .init(field: "merchant", expected: "ACME PAYROLL", label: "Merchant ACME PAYROLL"),
                .init(field: "reference", expected: "PAY998877", label: "Reference PAY998877"),
            ],
            expectsNoAmount: false
        ),
        LabSample(
            title: "OTP — not a transaction",
            sender: "BANK",
            text: "Your OTP is 482913. Do not share it with anyone.",
            expectations: [],
            expectsNoAmount: true
        ),
    ]
}

private struct LabSample {
    let title: String
    let sender: String
    let text: String
    let expectations: [LabExpectation]
    let expectsNoAmount: Bool
}

private struct LabExpectation {
    let field: String
    let expected: String
    let label: String
}

private struct LabResult: Identifiable {
    let id = UUID()
    let sample: LabSample
    let template: MessageAnalysisTemplate?
    let error: String?

    var checks: [LabCheck] {
        if sample.expectsNoAmount {
            let hasAmount = template?.fields.contains { $0.id == "amount" } == true
            return [
                LabCheck(
                    expectation: "Does not invent a transaction amount",
                    matches: !hasAmount
                )
            ]
        }

        return sample.expectations.map { expectation in
            let value = template?.fields.first { $0.id == expectation.field }?.value
            return LabCheck(
                expectation: expectation.label,
                matches: LabResult.matches(expectation.expected, value)
            )
        }
    }

    var isPass: Bool {
        error == nil && checks.allSatisfy(\.matches)
    }

    private static func matches(_ expected: String, _ actual: String?) -> Bool {
        guard let actual else {
            return false
        }

        let expectedKey = key(expected)
        let actualKey = key(actual)
        guard !expectedKey.isEmpty, !actualKey.isEmpty else {
            return false
        }

        return actualKey.contains(expectedKey) || expectedKey.contains(actualKey)
    }

    private static func key(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

private struct LabCheck: Identifiable {
    let id = UUID()
    let expectation: String
    let matches: Bool
}

#endif
