//
//  TransferOwnershipTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels
@testable import AppServices

@MainActor
@Suite("TransferOwnership")
struct TransferOwnershipTests {
    private func makeServices() throws -> (AccountService, TransferOwnership) {
        let container = try ModelContainerFactory.make(inMemory: true)
        let context = ModelContext(container)
        try SeedService(context: context).seedIfNeeded()
        let accounts = AccountService(context: context)
        return (accounts, TransferOwnership(accountService: accounts))
    }

    private func bankMessage(
        ruleName: String,
        rawText: String,
        accountHint: String,
        messageType: LedgerEntryKind = .transferOut,
        payee: String = "IAN KIPRONO",
        currencyCode: String = "KES"
    ) -> ParsedMessage {
        ParsedMessage(
            ruleSetName: "Bank",
            ruleName: ruleName,
            messageType: messageType,
            amountMinor: 60_000,
            currencyCode: currencyCode,
            payee: payee,
            reference: "5951WTXH3777",
            counterpartReference: "UKK6H292PF",
            accountHint: accountHint,
            occurredAt: Date(timeIntervalSince1970: 0),
            dateFromMessage: false,
            confidence: 0.95,
            rawText: rawText,
            sender: "IM BANK"
        )
    }

    private let ownAccountText =
        "Transfer to Own Account of KES 16,700.00 to IAN KIPRONO A/c 3050 on 11/12/2026 09:31 processed successfully. Transaction Ref ID: 431567921248."
    private let bankToWalletText =
        "Bank to M-PESA transfer of KES 600.00 to 254700000000 - IAN KIPRONO successfully processed. Transaction Ref ID: 5951WTXH3777. M-PESA Ref ID: UKK6H292PF."

    @Test("Own-account wording keeps an unregistered destination a transfer")
    func ownAccountWording() throws {
        let (_, ownership) = try makeServices()
        let message = bankMessage(
            ruleName: "Transfer to own account",
            rawText: ownAccountText,
            accountHint: "3050"
        )

        #expect(ownership.resolvedKind(for: message) == .transferOut)
    }

    @Test("A destination that is the user's wallet stays a transfer")
    func destinationIsOwnWallet() throws {
        let (accounts, ownership) = try makeServices()
        let wallet = try accounts.create(name: "M-Pesa", kind: .mobileMoney, currencyCode: "KES")
        try accounts.addIdentifier(value: "254700000000", type: .phone, to: wallet)

        let message = bankMessage(
            ruleName: "Bank to mobile money transfer",
            rawText: bankToWalletText,
            accountHint: "254700000000"
        )

        #expect(ownership.resolvedKind(for: message) == .transferOut)
    }

    @Test("A destination that is not the user's becomes an expense")
    func destinationIsSomeoneElse() throws {
        let (_, ownership) = try makeServices()
        let message = bankMessage(
            ruleName: "Bank to mobile money transfer",
            rawText: bankToWalletText,
            accountHint: "254711111111"
        )

        #expect(ownership.resolvedKind(for: message) == .expense)
    }

    @Test("A destination wallet in another currency becomes an expense")
    func destinationCurrencyDiffers() throws {
        let (accounts, ownership) = try makeServices()
        let wallet = try accounts.create(name: "USD wallet", kind: .mobileMoney, currencyCode: "USD")
        try accounts.addIdentifier(value: "254700000000", type: .phone, to: wallet)

        let message = bankMessage(
            ruleName: "Bank to mobile money transfer",
            rawText: bankToWalletText,
            accountHint: "254700000000"
        )

        #expect(ownership.resolvedKind(for: message) == .expense)
    }

    @Test("A receipt from the user's own bank stays a transfer in")
    func receiptFromOwnBank() throws {
        let (accounts, ownership) = try makeServices()
        let bank = try accounts.create(name: "IM Bank", kind: .bank)
        try accounts.addIdentifier(value: "IM BANK", type: .sender, to: bank)

        let message = bankMessage(
            ruleName: "Received from a bank",
            rawText: "You have received Ksh2,000.00 from IM BANK LIMITED- APP",
            accountHint: "",
            messageType: .transferIn,
            payee: "IM BANK LIMITED- APP"
        )

        #expect(ownership.resolvedKind(for: message) == .transferIn)
    }

    @Test("A receipt from a bank the user does not hold becomes income")
    func receiptFromForeignBank() throws {
        let (_, ownership) = try makeServices()
        let message = bankMessage(
            ruleName: "Received from a bank",
            rawText: "You have received Ksh2,000.00 from PRIME BANK LIMITED",
            accountHint: "",
            messageType: .transferIn,
            payee: "PRIME BANK LIMITED"
        )

        #expect(ownership.resolvedKind(for: message) == .income)
    }

    @Test("An ordinary expense is left alone")
    func ordinaryExpenseUnchanged() throws {
        let (_, ownership) = try makeServices()
        let message = bankMessage(
            ruleName: "Card purchase",
            rawText: "You made a purchase ofKES 766.00 at QUICK MART LIMITED",
            accountHint: "",
            messageType: .expense
        )

        #expect(ownership.resolvedKind(for: message) == .expense)
    }

    @Test("A withdrawal is a transfer under both the old and the new rule name")
    func cashWithdrawalRuleNames() throws {
        let (_, ownership) = try makeServices()

        for name in ["Cash withdrawal", "M-PESA cash withdrawal"] {
            let message = bankMessage(
                ruleName: name,
                rawText: "Withdraw Ksh1,500.00 from 500108 - AGENT 1234",
                accountHint: "",
                payee: "AGENT 1234"
            )

            #expect(ownership.resolvedKind(for: message) == .transferOut)
        }
    }
}
