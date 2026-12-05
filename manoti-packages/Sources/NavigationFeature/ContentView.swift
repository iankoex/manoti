//
//  ContentView.swift
//  NavigationFeature
//

import AppModels
import AppServices
import InboxFeature
import InsightsFeature
import LedgerFeature
import Modifiers
import PlanFeature
import QuickAddFeature
import ReconcileFeature
import SwiftData
import SwiftUI

public enum AppTab: String, CaseIterable, Hashable {
    case home
    case plan
    case add
    case inbox
    case insights
}

public struct ContentView: View {
    /// Written by `OpenInboxIntent`; keep the key in sync with `Sources/Automation/OpenInboxIntent.swift`.
    @AppStorage("manoti.pendingRoute") private var pendingRoute = ""
    @Environment(PrivacyService.self) private var privacyService
    @Environment(NotificationService.self) private var notificationService
    @Environment(WidgetSnapshotService.self) private var widgetSnapshotService
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .home
    @State private var isAdding = false
    @State private var isShowingReconcile = false
    @State private var isShowingRulesUpdate = false
    @State private var routedEntry: LedgerEntry?

    private let rulesUpdate: SharedRulesUpdate?

    public init(rulesUpdate: SharedRulesUpdate? = nil) {
        self.rulesUpdate = rulesUpdate
    }

    public var body: some View {
        TabView(selection: $tab) {
            Tab("Home", systemImage: "house", value: AppTab.home) {
                HomeView(onAdd: presentExpense)
            }

            Tab("Plan", systemImage: "chart.pie", value: AppTab.plan) {
                PlanView()
            }

            Tab("Inbox", systemImage: "tray", value: AppTab.inbox) {
                InboxView()
            }

            Tab("Insights", systemImage: "chart.bar", value: AppTab.insights) {
                InsightsView()
            }

            Tab("Add", systemImage: "plus", value: AppTab.add, role: .prominent) {
                Color.clear
            }
        }
        .minimizeTabBarOnScroll()
        .environment(\.manotiAmountsHidden, privacyService.isAmountsHidden)
        .onChange(of: scenePhase) { _, phase in
            privacyService.scenePhaseChanged(phase.privacyPhase)

            // Permission can be revoked in iOS Settings while the app is suspended.
            if phase == .active {
                refreshNotifications()
            }
        }
        .onAppear {
            applyPendingRoute()
            refreshNotifications()
        }
        .onManotiDataChange {
            refreshNotifications()
            refreshWidgetSnapshot()
        }
        .onChange(of: pendingRoute) { _, _ in
            applyPendingRoute()
        }
        .onChange(of: tab) { previousTab, newTab in
            guard newTab == .add else {
                return
            }

            tab = previousTab == .add ? .home : previousTab
            isAdding = true
        }
        .sheet(isPresented: $isAdding) {
            AddEntryView()
                .environment(\.manotiAmountsHidden, privacyService.isAmountsHidden)
        }
        .sheet(isPresented: $isShowingReconcile) {
            NavigationStack {
                ReconcileView(showsDoneButton: true)
                    .environment(\.manotiAmountsHidden, privacyService.isAmountsHidden)
            }
        }
        .sheet(item: $routedEntry) { entry in
            NavigationStack {
                LedgerEntryDetailView(entry: entry)
                    .environment(\.manotiAmountsHidden, privacyService.isAmountsHidden)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { routedEntry = nil }
                        }
                    }
            }
        }
        .onAppear {
            isShowingRulesUpdate = rulesUpdate != nil
        }
        .alert("Message rules updated", isPresented: $isShowingRulesUpdate) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(rulesUpdateSummary)
        }
    }

    private var rulesUpdateSummary: String {
        guard let rulesUpdate else {
            return ""
        }

        let noun = rulesUpdate.ruleCount == 1 ? "rule" : "rules"
        var message =
            "Manoti refreshed \(rulesUpdate.ruleCount) shared \(noun) for reading bank and mobile-money messages. Review them in Message rules."

        if rulesUpdate.skippedCount > 0 {
            let skippedNoun = rulesUpdate.skippedCount == 1 ? "rule was" : "rules were"
            message +=
                " \(rulesUpdate.skippedCount) \(skippedNoun) skipped because your own rules already cover them."
        }

        return message
    }

    private func presentExpense() {
        isAdding = true
    }

    /// The modifier already runs this on appear, so there is no separate `.task`.
    private func refreshNotifications() {
        Task { await notificationService.refresh() }
    }

    private func refreshWidgetSnapshot() {
        widgetSnapshotService.refresh()
    }

    /// A Siri intent or notification tap cannot drive SwiftUI directly, so it leaves a route
    /// behind and this view consumes it.
    private func applyPendingRoute() {
        let route = pendingRoute
        guard !route.isEmpty else {
            return
        }

        if route == ManotiNotificationRoute.home {
            tab = .home
        } else if route == ManotiNotificationRoute.inbox || route == ManotiNotificationRoute.review {
            tab = .inbox
        } else if route == "reconcile" {
            isShowingReconcile = true
        } else if route.hasPrefix(ManotiNotificationRoute.entryPrefix) {
            let value = String(route.dropFirst(ManotiNotificationRoute.entryPrefix.count))

            let entry = UUID(uuidString: value).flatMap(fetchEntry)
            routedEntry = entry

            if entry == nil {
                tab = .inbox
            }
        }

        pendingRoute = ""
    }

    private func fetchEntry(_ entryID: UUID) -> LedgerEntry? {
        let descriptor = FetchDescriptor<LedgerEntry>(
            predicate: #Predicate<LedgerEntry> {
                $0.id == entryID && !$0.isSoftDeleted
            }
        )

        return try? modelContext.fetch(descriptor).first
    }
}

extension ScenePhase {
    fileprivate var privacyPhase: PrivacyScenePhase {
        switch self {
            case .active: .active
            case .inactive: .inactive
            case .background: .background
            @unknown default: .inactive
        }
    }
}
