//
//  WorkspaceDuplicateDetectorTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppModels
@testable import AppServices

@Suite("Workspace duplicate detection")
struct WorkspaceDuplicateDetectorTests {
    private let firstID = UUID(uuidString: "AAAAAAAA-AAAA-AAAA-AAAA-AAAAAAAAAAAA")!
    private let secondID = UUID(uuidString: "BBBBBBBB-BBBB-BBBB-BBBB-BBBBBBBBBBBB")!
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func fingerprint(
        _ id: UUID,
        amountMinor: Int64 = 10_000,
        currencyCode: String = "KES",
        occurredAt: Date? = nil,
        payee: String = "Bahari Grill",
        referenceHash: String = ""
    ) -> WorkspaceExpenseFingerprint {
        WorkspaceExpenseFingerprint(
            expenseID: id,
            amountMinor: amountMinor,
            currencyCode: currencyCode,
            occurredAt: occurredAt ?? base,
            payee: payee,
            referenceHash: referenceHash
        )
    }

    @Test("A matching non-empty reference is an exact duplicate")
    func exactReference() {
        let candidate = fingerprint(secondID, referenceHash: "QKJ123")
        let existing = fingerprint(firstID, referenceHash: "QKJ123")

        #expect(
            WorkspaceDuplicateDetector.check(candidate, against: [existing])
                == .duplicate(expenseID: firstID, match: .reference)
        )
    }

    @Test("A different reference is not an exact reference match")
    func differentReference() {
        let candidate = fingerprint(
            secondID,
            occurredAt: base.addingTimeInterval(3 * 86_400),
            referenceHash: "ref-b"
        )
        let existing = fingerprint(firstID, referenceHash: "ref-a")

        #expect(
            WorkspaceDuplicateDetector.check(candidate, against: [existing])
                == .unique
        )
    }

    @Test("Same amount, currency, payee and close time is a fallback duplicate")
    func fallbackDuplicate() {
        let candidate = fingerprint(secondID, occurredAt: base.addingTimeInterval(90 * 60))
        let existing = fingerprint(firstID)

        #expect(
            WorkspaceDuplicateDetector.check(candidate, against: [existing])
                == .duplicate(expenseID: firstID, match: .fallback)
        )
    }

    @Test("Payee matching ignores case and surrounding whitespace")
    func payeeNormalisation() {
        let candidate = fingerprint(secondID, payee: "  bahari   GRILL ")
        let existing = fingerprint(firstID, payee: "Bahari Grill")

        #expect(
            WorkspaceDuplicateDetector.check(candidate, against: [existing])
                == .duplicate(expenseID: firstID, match: .fallback)
        )
    }

    @Test("Same amount on a different day is not a duplicate")
    func differentDay() {
        let candidate = fingerprint(secondID, occurredAt: base.addingTimeInterval(3 * 86_400))

        #expect(WorkspaceDuplicateDetector.check(candidate, against: [fingerprint(firstID)]) == .unique)
    }

    @Test("An uncertain match is surfaced for review, never merged")
    func uncertainMatch() {
        let candidate = fingerprint(secondID, payee: "Bahari Bar")
        let existing = fingerprint(firstID, payee: "Bahari Grill")

        #expect(
            WorkspaceDuplicateDetector.check(candidate, against: [existing])
                == .possibleDuplicate([firstID])
        )
    }

    @Test("A different amount is never a duplicate")
    func differentAmount() {
        let candidate = fingerprint(secondID, amountMinor: 10_001)

        #expect(WorkspaceDuplicateDetector.check(candidate, against: [fingerprint(firstID)]) == .unique)
    }

    @Test("A different currency is never a duplicate")
    func differentCurrency() {
        let candidate = fingerprint(secondID, currencyCode: "USD")

        #expect(WorkspaceDuplicateDetector.check(candidate, against: [fingerprint(firstID)]) == .unique)
    }

    @Test("A stable dedupe key ignores case and payee whitespace")
    func stableDedupeKey() {
        let first = WorkspaceDuplicateDetector.dedupeKey(
            amountMinor: 10_000,
            currencyCode: "kes",
            occurredAt: base,
            payee: "  Bahari   Grill ",
            referenceHash: ""
        )
        let second = WorkspaceDuplicateDetector.dedupeKey(
            amountMinor: 10_000,
            currencyCode: "KES",
            occurredAt: base.addingTimeInterval(60),
            payee: "bahari grill",
            referenceHash: ""
        )

        #expect(first == second)
    }

    @Test("A reference hash produces a stable dedupe key")
    func referenceDedupeKey() {
        let first = WorkspaceDuplicateDetector.dedupeKey(
            amountMinor: 10_000,
            currencyCode: "KES",
            occurredAt: base,
            payee: "Bahari Grill",
            referenceHash: "QKJ123"
        )
        let second = WorkspaceDuplicateDetector.dedupeKey(
            amountMinor: 10_000,
            currencyCode: "KES",
            occurredAt: base,
            payee: "Bahari Grill",
            referenceHash: "QKJ123"
        )

        #expect(first == second)
        #expect(first.hasPrefix("ref:"))
    }

    @Test("Idempotency keys are stable per record and operation")
    func idempotencyKeys() {
        let workspaceID = UUID()
        let recordID = UUID()

        let first = WorkspaceDuplicateDetector.idempotencyKey(
            workspaceID: workspaceID,
            recordID: recordID,
            operation: .create
        )
        let same = WorkspaceDuplicateDetector.idempotencyKey(
            workspaceID: workspaceID,
            recordID: recordID,
            operation: .create
        )
        let differentOperation = WorkspaceDuplicateDetector.idempotencyKey(
            workspaceID: workspaceID,
            recordID: recordID,
            operation: .delete
        )

        #expect(first == same)
        #expect(first != differentOperation)
    }
}
