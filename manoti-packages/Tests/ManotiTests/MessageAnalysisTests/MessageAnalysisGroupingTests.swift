//
//  MessageAnalysisGroupingTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppServices

@Suite("Message analysis grouping")
struct MessageAnalysisGroupingTests {
    private func input(
        _ text: String,
        sender: String = "BANK",
        minute: Int
    ) -> MessageAnalysisInput {
        MessageAnalysisInput(
            id: UUID(),
            sender: sender,
            rawText: text,
            receivedAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(minute * 60))
        )
    }

    @Test("Messages with the same sender and shape collapse into one template")
    func sameShapeGroups() {
        let groups = MessageAnalysisGrouping.group([
            input("Paid KES 1,200.00 to Cafe on 01/12/26 at 10:00 AM", minute: 1),
            input("Paid KES 350.00 to Cafe on 02/12/26 at 11:00 AM", minute: 2),
        ])

        #expect(groups.count == 1)
        #expect(groups.first?.messages.count == 2)
    }

    @Test("Different senders stay in different templates")
    func differentSendersStayApart() {
        let groups = MessageAnalysisGrouping.group([
            input("Paid KES 1,200.00 to Cafe", sender: "BANK A", minute: 1),
            input("Paid KES 1,200.00 to Cafe", sender: "BANK B", minute: 2),
        ])

        #expect(groups.count == 2)
        #expect(Set(groups.map(\.sender)) == ["BANK A", "BANK B"])
    }

    @Test("Every message is retained while display examples are capped")
    func examplesAreCapped() {
        let inputs = (1...5).map { index in
            input("Paid KES \(index)00.00 to Cafe", minute: index)
        }

        let groups = MessageAnalysisGrouping.group(inputs)

        #expect(groups.count == 1)
        #expect(groups.first?.messages.count == 5)
        #expect(groups.first?.examples.count == 3)
    }

    @Test("Templates are capped")
    func templatesAreCapped() {
        let inputs = [
            input("Paid KES 100 to Cafe", minute: 1),
            input("Received KES 200 from Alice", minute: 2),
            input("Bought airtime KES 50", minute: 3),
        ]

        let groups = MessageAnalysisGrouping.group(inputs, maxTemplates: 2)

        #expect(groups.count == 2)
    }

    @Test("Newest templates are first")
    func newestFirst() {
        let groups = MessageAnalysisGrouping.group([
            input("Older shape KES 1", minute: 1),
            input("Newer shape KES 2", minute: 10),
        ])

        #expect(groups.map(\.representative?.rawText) == ["Newer shape KES 2", "Older shape KES 1"])
    }
}
