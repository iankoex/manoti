//
//  AppRoot.swift
//  Manoti
//

import AppModels
import AppServices
import OSLog
import SwiftData
import SwiftUI
import UserNotifications

/// Composition root: builds the model container and the services the app runs on.
@MainActor
final class AppRoot {
    struct Dependencies {
        let container: ModelContainer
        /// A separate, CloudKit-disabled store for workspaces. It is intentionally not the
        /// personal container and is never part of the app's backup or export.
        let workspaceContainer: ModelContainer
        let workspaceService: WorkspaceService
        let workspaceIdentityStore: WorkspaceIdentityStore
        let sharingTransport: CloudKitSharingTransport
        let sharingCentreService: SharingCentreService
        let appService: AppService
        let privacyService: PrivacyService
        let notificationService: NotificationService
        let accountService: AccountService
        let categoryService: CategoryService
        let tagService: TagService
        let ledgerService: LedgerService
        let transferService: TransferService
        let loanService: LoanService
        let investmentService: InvestmentService
        let insightsService: InsightsService
        let budgetService: BudgetService
        let exchangeRateService: ExchangeRateService
        let inboxService: InboxService
        let messageAnalysisService: MessageAnalysisService
        let messageAnalysisRuleService: MessageAnalysisRuleService
        let parserService: ParserService
        let ingestService: IngestService
        let ruleService: RuleService
        let exportService: ExportService
        let widgetSnapshotService: WidgetSnapshotService
        let savingsService: SavingsService
        let reconciliationService: ReconciliationService
        let iCloudStatusService: ICloudStatusService
        let maintenanceService: AppMaintenance
        /// Set once when an app update advanced the bundled message rules.
        let rulesUpdateNotice: SharedRulesUpdate?
    }

    private static let logger = Logger(subsystem: "com.iankoex.manoti", category: "AppRoot")

    let dependencies: Dependencies?
    let failureMessage: String?

    init() {
        guard let container = AppStore.container() else {
            dependencies = nil
            failureMessage = "The local store could not be opened."
            return
        }

        let context = container.mainContext

        let appService = AppService(context: context)

        do {
            // A new install starts in the device's own currency; a stored choice is kept.
            try SeedService(context: context).seedIfNeeded(
                displayCurrencyCode: CurrencyCatalog.localeDefault().code
            )
        } catch {
            Self.logger.error("Seeding failed: \(error.localizedDescription, privacy: .public)")
        }

        // Rule fixes ship with the app; apply them without waiting for a manual update.
        var rulesUpdateNotice: SharedRulesUpdate?

        do {
            if let update = try SharedRulesService(context: context).installBundledRulesIfNeeded(),
                update.shouldNotify
            {
                rulesUpdateNotice = update
            }
        } catch {
            Self.logger.error(
                "Shared rules could not be installed: \(error.localizedDescription, privacy: .public)"
            )
        }

        appService.reload()

        // Replay anything a Shortcut parked while the app was unavailable.
        let maintenanceService = AppMaintenance(context: context)
        _ = maintenanceService.drainAtLaunch()
        _ = MaintenancePipeline(context: context).repairEntryLines()
        // Clean up rows created before message correlation existed: seed the as-ingested
        // payee, consume receipts the new rules can now read, and pair old transfer legs.
        _ = MaintenancePipeline(context: context).runCorrelationRepairs()
        AppBackgroundScheduler.register(container: container)
        Task { await AppBackgroundScheduler.schedule() }

        let investmentService = InvestmentService(context: context)
        do {
            try investmentService.settlePendingInvestments()
        } catch {
            Self.logger.error("Investment settlement failed: \(error.localizedDescription, privacy: .public)")
        }

        let inboxService = InboxService(context: context)
        let ruleService = RuleService(context: context)
        let messageAnalysisService = MessageAnalysisService(
            inboxService: inboxService,
            analyser: FoundationModelMessageAnalyser()
        )
        let messageAnalysisRuleService = MessageAnalysisRuleService(
            context: context,
            ruleService: ruleService,
            inboxService: inboxService
        )

        // Set before the scene becomes active so foreground alerts are not dropped.
        UNUserNotificationCenter.current().delegate = ManotiNotificationDelegate.shared

        let workspaceContainer = Self.makeWorkspaceContainer(fallback: container)
        let workspaceService = WorkspaceService(context: workspaceContainer.mainContext)
        let workspaceIdentityStore = WorkspaceIdentityStore()
        let sharingTransport = CloudKitSharingTransport()
        let sharingCentreService = SharingCentreService(
            workspaceService: workspaceService,
            identityStore: workspaceIdentityStore,
            transport: sharingTransport,
            context: workspaceContainer.mainContext
        )
        SharingRuntime.shared.configure(sharingCentreService)

        dependencies = Dependencies(
            container: container,
            workspaceContainer: workspaceContainer,
            workspaceService: workspaceService,
            workspaceIdentityStore: workspaceIdentityStore,
            sharingTransport: sharingTransport,
            sharingCentreService: sharingCentreService,
            appService: appService,
            privacyService: PrivacyService(
                appService: appService,
                clearNotifications: PrivacyService.clearSystemNotifications
            ),
            notificationService: NotificationService(context: context),
            accountService: AccountService(context: context),
            categoryService: CategoryService(context: context),
            tagService: TagService(context: context),
            ledgerService: LedgerService(context: context),
            transferService: TransferService(context: context),
            loanService: LoanService(context: context),
            investmentService: investmentService,
            insightsService: InsightsService(context: context),
            budgetService: BudgetService(context: context),
            exchangeRateService: ExchangeRateService(context: context),
            inboxService: inboxService,
            messageAnalysisService: messageAnalysisService,
            messageAnalysisRuleService: messageAnalysisRuleService,
            parserService: ParserService(context: context),
            ingestService: IngestService(context: context),
            ruleService: ruleService,
            exportService: ExportService(context: context),
            widgetSnapshotService: WidgetSnapshotService(context: context),
            savingsService: SavingsService(context: context),
            reconciliationService: ReconciliationService(context: context),
            iCloudStatusService: ICloudStatusService(),
            maintenanceService: maintenanceService,
            rulesUpdateNotice: rulesUpdateNotice
        )
        failureMessage = nil
    }

    /// Opens the workspace store with CloudKit disabled. If the on-disk store cannot be
    /// opened, fall back to an in-memory store so app startup never depends on it.
    private static func makeWorkspaceContainer(fallback: ModelContainer) -> ModelContainer {
        do {
            return try WorkspaceStore.makeContainer()
        } catch {
            logger.error(
                "Workspace store could not be opened: \(error.localizedDescription, privacy: .public). Falling back to memory."
            )
        }

        do {
            return try WorkspaceStore.makeContainer(inMemory: true)
        } catch {
            // The in-memory configuration performs no file I/O. Reaching this point means the
            // process cannot allocate SwiftData storage at all, so keep the app usable and
            // let the Sharing screens surface their own empty/error state.
            logger.fault(
                "Workspace in-memory store could not be opened: \(error.localizedDescription, privacy: .public)"
            )
            return fallback
        }
    }
}
