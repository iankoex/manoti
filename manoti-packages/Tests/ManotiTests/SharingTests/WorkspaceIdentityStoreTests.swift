//
//  WorkspaceIdentityStoreTests.swift
//  ManotiTests
//

import Foundation
import Testing

@testable import AppServices

@MainActor
@Suite("Workspace identity")
struct WorkspaceIdentityStoreTests {
    private func makeDefaults() -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "com.iankoex.manoti.tests.identity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (defaults, suiteName)
    }

    @Test("A new identity gets a stable participant ID and the default display name")
    func defaults() {
        let fixture = makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suiteName) }

        let store = WorkspaceIdentityStore(defaults: fixture.defaults)

        #expect(store.displayName == WorkspaceIdentityStore.defaultDisplayName)
        #expect(store.resolvedDisplayName == "Me")
        #expect(
            fixture.defaults.string(forKey: WorkspaceIdentityStore.participantIDDefaultsKey)
                == store.participantID.uuidString
        )
    }

    @Test("The participant ID and display name survive a new store instance")
    func persistence() {
        let fixture = makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suiteName) }

        let first = WorkspaceIdentityStore(defaults: fixture.defaults)
        let participantID = first.participantID
        first.displayName = "Amina"

        let second = WorkspaceIdentityStore(defaults: fixture.defaults)

        #expect(second.participantID == participantID)
        #expect(second.displayName == "Amina")
        #expect(second.resolvedDisplayName == "Amina")
    }

    @Test("Blank display names resolve to the default without changing the participant ID")
    func blankDisplayName() {
        let fixture = makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suiteName) }

        let store = WorkspaceIdentityStore(defaults: fixture.defaults)
        let participantID = store.participantID
        store.displayName = "   "

        #expect(store.resolvedDisplayName == "Me")
        #expect(store.participantID == participantID)
    }

    @Test("An invalid stored participant ID is replaced with a valid one")
    func invalidStoredIdentity() {
        let fixture = makeDefaults()
        defer { fixture.defaults.removePersistentDomain(forName: fixture.suiteName) }

        fixture.defaults.set("not-a-uuid", forKey: WorkspaceIdentityStore.participantIDDefaultsKey)
        let store = WorkspaceIdentityStore(defaults: fixture.defaults)

        #expect(
            fixture.defaults.string(forKey: WorkspaceIdentityStore.participantIDDefaultsKey)
                == store.participantID.uuidString
        )
    }
}
