//
//  WorkspaceSchemaIsolationTests.swift
//  ManotiTests
//

import Foundation
import SwiftData
import Testing

@testable import AppModels

@MainActor
@Suite("Workspace schema isolation")
struct WorkspaceSchemaIsolationTests {
    private let workspaceTypes: [any PersistentModel.Type] = [
        Workspace.self,
        WorkspaceMembership.self,
        SharedExpense.self,
        WorkspaceTag.self,
        WorkspaceActivity.self,
        WorkspaceOutboxEntry.self,
    ]

    @Test("No workspace model is part of the personal schema")
    func personalSchemaExcludesWorkspaceModels() {
        for type in workspaceTypes {
            #expect(!ManotiSchema.models.contains { $0 == type })
        }

        let personalEntities = Set(Schema(ManotiSchema.models).entities.map(\.name))
        let workspaceEntities = Set(Schema(WorkspaceSchema.models).entities.map(\.name))

        #expect(personalEntities.isDisjoint(with: workspaceEntities))
        #expect(personalEntities.contains("LedgerEntry"))
        #expect(!personalEntities.contains("SharedExpense"))
    }

    @Test("The workspace schema contains no personal models")
    func workspaceSchemaExcludesPersonalModels() {
        let personalTypes: [any PersistentModel.Type] = [
            Account.self,
            AccountIdentifier.self,
            LedgerEntry.self,
            LedgerEntryLine.self,
            Tag.self,
            MerchantMemory.self,
            MerchantAlias.self,
            IngestMemory.self,
            SmartRule.self,
            SpendingCategory.self,
            ExchangeRateRecord.self,
            BudgetPeriod.self,
            Goal.self,
        ]

        for type in personalTypes {
            #expect(!WorkspaceSchema.models.contains { $0 == type })
        }
    }

    @Test("The workspace container imports only workspace entities")
    func containerEntityList() throws {
        let container = try WorkspaceStore.makeContainer(inMemory: true)
        let entityNames = Set(container.schema.entities.map(\.name))

        #expect(
            entityNames
                == Set(
                    WorkspaceSchema.models.map {
                        String(describing: $0).split(separator: ".").last.map(String.init) ?? String(describing: $0)
                    }))
        #expect(!entityNames.contains("LedgerEntry"))
        #expect(!entityNames.contains("Account"))
        #expect(!entityNames.contains("Tag"))
    }

    @Test("Workspace models store only workspace-safe field names")
    func noPersonalOnlyFields() throws {
        let forbidden: Set<String> = [
            "rawMessage",
            "messageSender",
            "externalRef",
            "counterpartRef",
            "confirmationRef",
            "confirmationSender",
            "confirmationText",
            "ingestPayee",
            "ingestFingerprint",
            "dedupeHash",
            "balanceAfterMinor",
            "accountID",
            "accountIdentifier",
            "accountIdentifiers",
            "merchantMemory",
            "merchantAlias",
            "rules",
            "lines",
            "transactions",
        ]

        let schema = Schema(WorkspaceSchema.models)
        var problems: [String] = []

        for entity in schema.entities {
            for attribute in entity.attributes where forbidden.contains(attribute.name) {
                problems.append("\(entity.name).\(attribute.name) is personal-only")
            }

            for relationship in entity.relationships {
                problems.append("\(entity.name) has relationship \(relationship.name)")
            }
        }

        #expect(problems.isEmpty, "Workspace schema problems: \(problems.joined(separator: ", "))")
    }

    @Test("The local ledger link is present and explicitly local-only")
    func localLedgerLinkIsExplicit() throws {
        let schema = Schema(WorkspaceSchema.models)
        let expense = try #require(schema.entitiesByName["SharedExpense"])
        let attributeNames = Set(expense.attributes.map(\.name))

        #expect(attributeNames.contains("localLedgerEntryID"))
        #expect(SharedExpense.localOnlyFieldNames == ["localLedgerEntryID"])
    }
}
