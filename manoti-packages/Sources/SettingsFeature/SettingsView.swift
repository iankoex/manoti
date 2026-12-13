//
//  SettingsView.swift
//  SettingsFeature
//

import AppIntents
import AppModels
import AppServices
import Modifiers
import ReconcileFeature
import RulesFeature
import SharingFeature
import SwiftUI
import TagsFeature

#if os(iOS)
import UIKit
#endif

public struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppService.self) private var appService
    @Environment(PrivacyService.self) private var privacyService
    @Environment(ExchangeRateService.self) private var exchangeRates
    @Environment(CategoryService.self) private var categoryService
    @Environment(TagService.self) private var tagService
    @Environment(ReconciliationService.self) private var reconciliationService
    @Environment(ExportService.self) private var exportService
    @Environment(ICloudStatusService.self) private var iCloudStatus
    @Environment(AppMaintenance.self) private var maintenance
    @Environment(WorkspaceService.self) private var workspaceService
    @Environment(SharingCentreService.self) private var sharingService

    @State private var rateCount = 0
    @State private var categoryCount = 0
    @State private var tagCount = 0
    @State private var workspaceCount = 0
    @State private var reconcileValue = "No sessions yet"
    @State private var lastBackupAt: Date?
    @State private var errorMessage: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                moneySection
                investingSection
                messagesSection
                siriSection
                notificationsSection
                sharingSection
                backgroundSection
                privacySection
                dataSection
                iCloudSection
                #if DEBUG
                Section("Developer") {
                    NavigationLink {
                        MessageAnalysisLabView()
                    } label: {
                        Label("Message analysis lab", systemImage: "testtube.2")
                    }
                }
                #endif
                aboutSection
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: dismiss.callAsFunction)
                }
            }
            .onManotiDataChange { reload() }
            .alert(
                "Could not save",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var moneySection: some View {
        Section {
            NavigationLink {
                DisplayCurrencyView()
            } label: {
                HStack {
                    Label("Display currency", systemImage: "banknote")
                    Spacer()
                    Text(appService.displayCurrency.code)
                        .foregroundStyle(.secondary)
                }
            }

            NavigationLink {
                ExchangeRatesView()
            } label: {
                HStack {
                    Label("Exchange rates", systemImage: "arrow.left.arrow.right")
                    Spacer()
                    Text(rateCount == 1 ? "1 rate" : "\(rateCount) rates")
                        .foregroundStyle(.secondary)
                }
            }

            NavigationLink {
                CategoriesView()
            } label: {
                HStack {
                    Label("Categories", systemImage: "square.grid.2x2")
                    Spacer()
                    Text(categoryCount == 1 ? "1 category" : "\(categoryCount) categories")
                        .foregroundStyle(.secondary)
                }
            }

            NavigationLink {
                TagsView()
            } label: {
                HStack {
                    Label("Tags", systemImage: "tag")
                    Spacer()
                    Text(tagCount == 1 ? "1 tag" : "\(tagCount) tags")
                        .foregroundStyle(.secondary)
                }
            }

            Picker(selection: weekStartsOn) {
                ForEach(1...7, id: \.self) { weekday in
                    Text(weekdayName(weekday)).tag(weekday)
                }
            } label: {
                Label("Week starts on", systemImage: "calendar")
            }
        } header: {
            Text("Money")
        } footer: {
            Text(
                "Other currencies are converted using the newest rate on or before the transaction date. Missing historical rates are shown 1:1 in major units and marked."
            )
        }
    }

    private var investingSection: some View {
        Section {
            Stepper(value: reinvestmentRate, in: 0...3000, step: 25) {
                LabeledContent("Default reinvestment rate") {
                    Text("\(percent(reinvestmentRate.wrappedValue))% gross")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            Stepper(value: withholdingTax, in: 0...5000, step: 25) {
                LabeledContent("Default withholding tax") {
                    Text("\(percent(withholdingTax.wrappedValue))%")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        } header: {
            Text("Investments")
        } footer: {
            Text(
                "Used for projections and new investments. Each investment can override the reinvestment rate. Projections are illustrative, not guarantees."
            )
        }
    }

    private var messagesSection: some View {
        Section {
            NavigationLink {
                RulesView()
            } label: {
                Label("Message rules", systemImage: "slider.horizontal.3")
            }

            NavigationLink {
                IngestMemoryListView()
            } label: {
                Label("Learned messages", systemImage: "text.badge.checkmark")
            }

            NavigationLink {
                SuggestionOutcomeListView()
            } label: {
                Label("Learned suggestions", systemImage: "checkmark.seal")
            }

            NavigationLink {
                ReconcileView()
            } label: {
                HStack {
                    Label("Reconcile", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    Text(reconcileValue)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } header: {
            Text("Incoming messages")
        } footer: {
            Text("Bank and mobile money identifiers are managed from each account's detail screen.")
        }
    }

    private var siriSection: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("App Shortcuts are ready")
                        .font(.subheadline.weight(.medium))
                    Text("Ask Siri, or find them in Spotlight and the Shortcuts app. Nothing to install.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "mic")
                    .foregroundStyle(.tint)
            }

            #if os(iOS)
            ShortcutsLink()
            #endif
        } header: {
            Text("Siri & Shortcuts")
        } footer: {
            Text(
                "The button opens Manoti's App Shortcuts page in the Shortcuts app, where you can review or add a shortcut. Manoti cannot add shortcuts or Personal Automations for you."
            )
        }
    }

    private var backgroundSection: some View {
        Section("Background updates") {
            LabeledContent("Last maintenance") {
                Text(
                    maintenance.lastRunAt?.formatted(date: .abbreviated, time: .shortened) ?? "Never"
                )
                .foregroundStyle(.secondary)
            }

            LabeledContent("Waiting messages") {
                Text("\(IngestOutbox().count())")
                    .foregroundStyle(.secondary)
            }

            if let report = maintenance.lastReport {
                LabeledContent("Last replay") {
                    Text(
                        "\(report.outboxDrained) messages · \(report.investmentsSettled) settlements"
                    )
                    .foregroundStyle(.secondary)
                }
            }

            Text(
                "iOS decides when background work runs. Shortcut messages are saved first and replayed when Manoti next runs; already-scheduled alerts still fire while the app is closed."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private var notificationsSection: some View {
        Section {
            NavigationLink {
                NotificationsView()
            } label: {
                HStack {
                    Label("Notifications", systemImage: "bell.badge")
                    Spacer()
                    Text(appService.notificationsEnabled ? "On" : "Off")
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Notifications")
        } footer: {
            Text(
                "Choose Manoti's own reminders and alerts, and check iOS permission. These settings never change notifications from Messages or Shortcuts."
            )
        }
    }

    private var sharingSection: some View {
        Section {
            NavigationLink {
                SharingCentreView()
            } label: {
                HStack {
                    Label("Sharing", systemImage: "person.2")
                    Spacer()
                    Text(sharingValue)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        } header: {
            Text("Sharing")
        } footer: {
            if sharingService.isAvailable {
                Text(
                    "Trip workspaces stay on this device until you invite someone. Only records added to a workspace are shared."
                )
            } else {
                Text(
                    sharingService.unavailableExplanation
                        ?? "Trip workspaces are stored on this device. Sharing actions stay disabled until iCloud is available."
                )
            }
        }
    }

    private var privacySection: some View {
        Section {
            Toggle(isOn: privacyMode) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Privacy mode")
                            .font(.subheadline.weight(.medium))
                        Text("Hide amounts when opening Manoti.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "eye.slash")
                        .foregroundStyle(.tint)
                }
            }

            if appService.privacyModeEnabled {
                Button("Hide amounts now", systemImage: "eye.slash") {
                    privacyService.hide()
                }
            }

            Toggle(isOn: keepRawMessages) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keep original message text")
                            .font(.subheadline.weight(.medium))
                        Text("Store the body of new bank and mobile money messages.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "text.bubble")
                        .foregroundStyle(.tint)
                }
            }

            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Private by design")
                        .font(.subheadline.weight(.medium))
                    Text(
                        "Money data stays on this device and in your own iCloud. No account, analytics or third-party service."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "lock.shield")
                    .foregroundStyle(.tint)
            }
        } header: {
            Text("Privacy")
        } footer: {
            Text(
                "When original message text is off, newly ingested messages store no raw text. Existing entries are unchanged, and the parsed amount, payee and reference are always kept."
            )
        }
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("App", value: AppInfo.name)
            LabeledContent("Version", value: version)
        }
    }

    private var privacyMode: Binding<Bool> {
        Binding(
            get: { appService.privacyModeEnabled },
            set: { enabled in
                do {
                    try appService.setPrivacyModeEnabled(enabled)

                    if enabled {
                        privacyService.hide()
                    } else {
                        privacyService.reveal()
                    }
                } catch {
                    errorMessage = "Could not change privacy mode."
                }
            }
        )
    }

    private var keepRawMessages: Binding<Bool> {
        Binding(
            get: { appService.keepRawMessages },
            set: { keep in
                do {
                    try appService.setKeepRawMessages(keep)
                } catch {
                    errorMessage = "Could not change message retention."
                }
            }
        )
    }

    private var weekStartsOn: Binding<Int> {
        Binding(
            get: { appService.weekStartsOn },
            set: { weekday in
                do {
                    try appService.setWeekStartsOn(weekday)
                } catch {
                    errorMessage = "Choose a valid weekday."
                }
            }
        )
    }

    private var reinvestmentRate: Binding<Int> {
        Binding(
            get: { appService.reinvestmentRateBasisPoints },
            set: { basisPoints in
                do {
                    try appService.setReinvestmentRateBasisPoints(basisPoints)
                } catch {
                    errorMessage = "Choose a reinvestment rate between 0% and 30%."
                }
            }
        )
    }

    private var withholdingTax: Binding<Int> {
        Binding(
            get: { appService.withholdingTaxBasisPoints },
            set: { basisPoints in
                do {
                    try appService.setWithholdingTaxBasisPoints(basisPoints)
                } catch {
                    errorMessage = "Choose a withholding tax between 0% and 50%."
                }
            }
        )
    }

    private func percent(_ basisPoints: Int) -> String {
        "\(Decimal(basisPoints) / 100)"
    }

    private var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
    }

    private func weekdayName(_ weekday: Int) -> String {
        let symbols = Calendar.current.weekdaySymbols
        guard (1...symbols.count).contains(weekday) else {
            return "—"
        }

        return symbols[weekday - 1]
    }

    private var dataSection: some View {
        Section {
            NavigationLink {
                ExportBackupView()
            } label: {
                HStack {
                    Label("Export & backup", systemImage: "externaldrive")
                    Spacer()
                    Text(lastBackupText)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Data")
        } footer: {
            Text("JSON backup and CSV export. Restoring merges by ID and never deletes existing rows.")
        }
    }

    private var lastBackupText: String {
        guard let lastBackupAt else {
            return "Never"
        }

        return lastBackupAt.formatted(date: .abbreviated, time: .shortened)
    }

    private var iCloudSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: ManotiSpacing.small) {
                    if iCloudStatus.isChecking {
                        ProgressView()
                            .controlSize(.small)
                    }

                    Text(iCloudStatus.status.displayName)
                        .foregroundStyle(.secondary)
                }
            } label: {
                Label("Account status", systemImage: "icloud")
            }

            if let detail = iCloudStatus.status.detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Check iCloud") {
                Task { await iCloudStatus.refresh() }
            }
            .disabled(iCloudStatus.isChecking)
        } header: {
            Text("iCloud")
        } footer: {
            VStack(alignment: .leading, spacing: ManotiSpacing.small) {
                Text(
                    "Sync is managed by the system. Manoti cannot show a pending-change count or an exact last-successful-sync time."
                )

                if iCloudStatus.status == .noAccount {
                    Text("Sign in to iCloud in the Settings app to use iCloud sync.")
                }
            }
        }
        .task {
            if iCloudStatus.status == .unknown {
                await iCloudStatus.refresh()
            }
        }
    }

    private func reload() {
        rateCount = (try? exchangeRates.latestRates())?.count ?? 0
        categoryCount = (try? categoryService.fetchCategories())?.count ?? 0
        tagCount = (try? tagService.fetchTags(includeClosed: true))?.count ?? 0
        reconcileValue = latestSessionValue()
        lastBackupAt = exportService.lastBackupAt()
        workspaceCount = (try? workspaceService.workspaces())?.filter { $0.lifecycle != .deleted }.count ?? 0
    }

    private var sharingValue: String {
        let count = workspaceCount == 1 ? "1 workspace" : "\(workspaceCount) workspaces"

        if sharingService.isAvailable {
            return workspaceCount == 0 ? "iCloud ready" : count
        }

        return workspaceCount == 0 ? "Local only" : "\(count) · Local only"
    }

    private func latestSessionValue() -> String {
        do {
            guard let session = try reconciliationService.latestSession() else {
                return "No sessions yet"
            }

            return ReconcileFormatting.settingsValue(for: session)
        } catch {
            return "No sessions yet"
        }
    }
}

/// The dedicated permission-aware Notifications screen.
///
/// Opening this screen only reads the current iOS state. A permission prompt is requested only
/// after the person turns on the master switch or an individual category.
public struct NotificationsView: View {
    @Environment(AppService.self) private var appService
    @Environment(NotificationService.self) private var notificationService
    @Environment(\.scenePhase) private var scenePhase

    @State private var authorization = NotificationAuthorizationState.unknown
    @State private var largeThresholdText = ""
    @State private var errorMessage: String?
    @State private var customReminderMinutes = NotificationSchedule.noonMinutes

    private enum ReminderDayPreset: Hashable {
        case weekdays
        case weekends
        case everyDay
    }

    public init() {}

    public var body: some View {
        Form {
            permissionSection
            masterSection
            remindersSection
            routineScheduleSection
            routineDaysSection
            quietHoursSection
            transactionSection
            privacySection
            budgetSection
        }
        .navigationTitle("Notifications")
        .task {
            largeThresholdText = thresholdText
            customReminderMinutes =
                appService.reminderTimesMinutes.first
                ?? NotificationSchedule.noonMinutes
            await refreshAuthorization()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else {
                return
            }

            Task { await refreshAfterSettings() }
        }
        .alert(
            "Could not save",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Permission

    private var permissionSection: some View {
        Section {
            LabeledContent("iOS permission") {
                Text(authorization.status.displayName)
                    .foregroundStyle(statusColor)
            }

            switch authorization.status {
                case .notDetermined:
                    Text(
                        "Choose which Manoti alerts you want. iOS will ask for permission when you turn one on."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                case .denied:
                    Text("Notifications are turned off for Manoti in iOS Settings.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    #if os(iOS)
                    Button("Open iOS Settings", systemImage: "gearshape") {
                        openSystemSettings()
                    }
                    #endif

                case .provisional:
                    Text(
                        "iOS may deliver Manoti notifications quietly. You can change this in iOS Settings."
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                    #if os(iOS)
                    Button("Open iOS Settings", systemImage: "gearshape") {
                        openSystemSettings()
                    }
                    #endif

                case .authorized, .ephemeral:
                    permissionDetails
            }
        } header: {
            Text("Permission")
        } footer: {
            Text(
                "iOS permissions and Manoti preferences are separate. Manoti checks the system state each time this screen opens."
            )
        }
    }

    @ViewBuilder
    private var permissionDetails: some View {
        LabeledContent("Alerts", value: authorization.alertsEnabled ? "Allowed" : "Off")
        LabeledContent("Sounds", value: authorization.soundsEnabled ? "Allowed" : "Off")
        LabeledContent("Badges", value: authorization.badgesEnabled ? "Allowed" : "Off")
        LabeledContent(
            "Notification Centre",
            value: authorization.notificationCenterEnabled ? "Allowed" : "Off"
        )
        LabeledContent("Lock Screen", value: authorization.lockScreenEnabled ? "Allowed" : "Off")
        LabeledContent("Previews", value: authorization.previews.displayName)
    }

    private var statusColor: Color {
        switch authorization.status {
            case .denied: .red
            case .authorized, .ephemeral: .green
            case .notDetermined, .provisional: .secondary
        }
    }

    // MARK: - Master

    private var masterSection: some View {
        Section {
            Toggle(isOn: masterNotificationBinding) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Allow Manoti notifications")
                            .font(.subheadline.weight(.medium))
                        Text("Schedules Manoti's reminders and alerts on this iPhone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "bell.badge")
                        .foregroundStyle(.tint)
                }
            }
        } header: {
            Text("Manoti notifications")
        } footer: {
            Text(
                "Turning this off cancels Manoti's pending and delivered notifications and keeps your individual choices. It does not change notifications from Messages, Shortcuts, or any other app."
            )
        }
    }

    // MARK: - Groups

    private var remindersSection: some View {
        Section {
            Toggle(isOn: dailyReminderBinding) {
                categoryLabel(
                    "Daily check-in",
                    detail: "A reminder when nothing has been logged today.",
                    symbol: "sunset"
                )
            }

            Toggle(isOn: inboxReminderBinding) {
                categoryLabel(
                    "Inbox review",
                    detail: "A reminder when messages are waiting for a decision.",
                    symbol: "tray"
                )
            }

            Toggle(isOn: weeklySummaryBinding) {
                categoryLabel(
                    "Weekly summary",
                    detail: "A reminder to review your week at the end of your week.",
                    symbol: "calendar"
                )
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text(
                "Turn on the checks you want. The schedule below applies to the Inbox digest and daily check-in. Manoti skips a check when it has nothing to report."
            )
        }
    }

    // MARK: - Routine schedule

    private var routineScheduleSection: some View {
        Section {
            ForEach(NotificationSchedule.presetMinutes, id: \.self) { minute in
                Button {
                    toggleReminderTime(minute)
                } label: {
                    HStack {
                        Text(NotificationSchedule.formatted(minute: minute))
                            .foregroundStyle(.primary)

                        Spacer()

                        if appService.reminderTimesMinutes.contains(minute) {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
                .accessibilityValue(
                    appService.reminderTimesMinutes.contains(minute) ? "Selected" : "Not selected"
                )
            }

            ForEach(customReminderTimes, id: \.self) { minute in
                HStack {
                    Text(NotificationSchedule.formatted(minute: minute))

                    Spacer()

                    if !NotificationSchedule.presetMinutes.contains(minute) {
                        Button {
                            removeReminderTime(minute)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(NotificationSchedule.formatted(minute: minute))")
                    }
                }
            }

            DatePicker(
                "Custom time",
                selection: customReminderTimeBinding,
                displayedComponents: .hourAndMinute
            )

            Button("Add custom time") {
                addReminderTime(customReminderMinutes)
            }
            .disabled(appService.reminderTimesMinutes.contains(customReminderMinutes))
        } header: {
            Text("Reminder times")
        } footer: {
            Text(
                "Each selected time is a check of your current Inbox, not a snapshot. If review items and unreadable messages both exist, Manoti sends one combined notification. Nothing is sent when there is nothing to report."
            )
        }
    }

    private var routineDaysSection: some View {
        Section {
            Picker("Active days", selection: dayPresetBinding) {
                Text("Weekdays")
                    .tag(Optional(ReminderDayPreset.weekdays))
                Text("Weekends")
                    .tag(Optional(ReminderDayPreset.weekends))
                Text("Every day")
                    .tag(Optional(ReminderDayPreset.everyDay))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Active days")

            ForEach(NotificationWeekday.allCases) { weekday in
                Toggle(weekdayName(weekday), isOn: weekdayBinding(weekday))
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Maximum checks per day")
                    .font(.subheadline)

                Picker("Maximum checks per day", selection: dailyCapBinding) {
                    ForEach(1...3, id: \.self) { count in
                        Text("\(count)").tag(count)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Maximum checks per day")
            }
        } header: {
            Text("Active days and daily cap")
        } footer: {
            Text(
                "Routine checks run only on selected days. If you choose more times than the daily cap, Manoti schedules the next few in time order."
            )
        }
    }

    private var quietHoursSection: some View {
        Section {
            Toggle("Quiet hours", isOn: quietHoursEnabledBinding)

            if appService.quietHoursEnabled {
                DatePicker(
                    "Start",
                    selection: quietStartBinding,
                    displayedComponents: .hourAndMinute
                )
                DatePicker(
                    "End",
                    selection: quietEndBinding,
                    displayedComponents: .hourAndMinute
                )
            }
        } header: {
            Text("Quiet hours")
        } footer: {
            Text(
                "Routine checks that fall inside quiet hours move to the end of the quiet period on the next active day. Transaction and budget alerts are unchanged."
            )
        }
    }

    private var transactionSection: some View {
        Section {
            ForEach(TransactionAlertDeliveryMode.allCases) { mode in
                deliveryModeRow(mode)
            }

            if appService.transactionAlertDeliveryMode == .individual {
                Stepper(
                    value: transactionDailyCapBinding,
                    in: TransactionAlertDeliveryMode.dailyCapRange
                ) {
                    LabeledContent("Daily individual limit") {
                        Text("\(appService.transactionAlertDailyCap)")
                            .monospacedDigit()
                    }
                }
            }

            if appService.reminderTimesMinutes.isEmpty {
                Text(
                    appService.transactionAlertDeliveryMode == .digest
                        ? "Digest mode needs at least one reminder time. Add a time above, or choose another mode."
                        : "Digest mode is unavailable until you add at least one reminder time above."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }

            Toggle(isOn: reviewTransactionBinding) {
                categoryLabel(
                    "Transactions that need review",
                    detail: "Only alert when a transaction needs your attention.",
                    symbol: "exclamationmark.bubble"
                )
            }

            Toggle(isOn: largeTransactionBinding) {
                categoryLabel(
                    "Large transactions",
                    detail: "Alert when an expense is at or above your threshold.",
                    symbol: "arrow.up.right.circle"
                )
            }

            LabeledContent {
                HStack(spacing: ManotiSpacing.small) {
                    Text(appService.displayCurrency.code)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    TextField("0", text: $largeThresholdText)
                        .decimalKeyboard()
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()

                    Button("Set", action: saveLargeTransactionThreshold)
                        .font(.caption)
                        .buttonStyle(.borderless)
                }
            } label: {
                Label("Large transaction threshold", systemImage: "arrow.up.right.circle")
            }
            .disabled(!appService.largeTransactionAlertsEnabled)
        } header: {
            Text("Transaction alerts")
        } footer: {
            Text(
                "One per transaction sends at most your daily limit. After the limit, new transactions wait and are combined into a digest at your next reminder time instead of exceeding the limit. Large transactions alert at or above your threshold in \(appService.displayCurrency.code); set 0 to turn it off. Transactions linked to transfers, loans, or investments are not counted as large expenses."
            )
        }
    }

    private func deliveryModeRow(_ mode: TransactionAlertDeliveryMode) -> some View {
        let digestUnavailable = mode == .digest && appService.reminderTimesMinutes.isEmpty

        return Button {
            saveDeliveryMode(mode)
        } label: {
            HStack(alignment: .top, spacing: ManotiSpacing.small) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.displayName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)

                    Text(
                        digestUnavailable
                            ? "Unavailable until you add at least one reminder time."
                            : mode.detail
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if appService.transactionAlertDeliveryMode == mode {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(digestUnavailable)
        .accessibilityValue(
            appService.transactionAlertDeliveryMode == mode ? "Selected" : "Not selected"
        )
    }

    private var privacySection: some View {
        Section {
            Picker("Notification detail", selection: privacyLevelBinding) {
                ForEach(NotificationPrivacyLevel.allCases) { level in
                    Text(level.displayName).tag(level)
                }
            }

            Text(appService.notificationPrivacyLevel.detail)
                .font(.caption)
                .foregroundStyle(.secondary)

            if appService.privacyModeEnabled {
                Label(
                    "Privacy Mode is on, so Manoti always uses Private text in notifications.",
                    systemImage: "eye.slash"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        } header: {
            Text("Notification privacy")
        } footer: {
            Text(
                "This only controls the text Manoti writes. iOS Show Previews remains authoritative for what appears on the Lock Screen, and Manoti cannot override it. Turning Privacy Mode on always forces Private notification text."
            )
        }
    }

    private var budgetSection: some View {
        Section {
            Toggle(isOn: budgetAlertsBinding) {
                categoryLabel(
                    "Budget warnings",
                    detail: "Alert once when a budget reaches 80% and again when it is exceeded.",
                    symbol: "chart.pie"
                )
            }
        } header: {
            Text("Budget alerts")
        } footer: {
            Text("Budget alerts fire once per threshold in each budget period, not on every purchase.")
        }
    }

    private func categoryLabel(_ title: String, detail: String, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
        }
    }

    // MARK: - Actions

    private var masterNotificationBinding: Binding<Bool> {
        Binding(
            get: { appService.notificationsEnabled },
            set: { enabled in
                do {
                    try appService.setNotificationsEnabled(enabled)

                    if enabled {
                        Task { await enableNotifications() }
                    } else {
                        notificationService.cancelAll()
                        Task { await refreshAuthorization() }
                    }
                } catch {
                    errorMessage = "Could not change notification settings."
                }
            }
        )
    }

    private var dailyReminderBinding: Binding<Bool> {
        categoryBinding(
            get: { appService.dailyReminderEnabled },
            set: { try appService.setDailyReminderEnabled($0) },
            error: "Could not change the daily reminder."
        )
    }

    private var inboxReminderBinding: Binding<Bool> {
        categoryBinding(
            get: { appService.inboxReminderEnabled },
            set: { try appService.setInboxReminderEnabled($0) },
            error: "Could not change the Inbox reminder."
        )
    }

    private var weeklySummaryBinding: Binding<Bool> {
        categoryBinding(
            get: { appService.weeklySummaryEnabled },
            set: { try appService.setWeeklySummaryEnabled($0) },
            error: "Could not change the weekly summary."
        )
    }

    private var budgetAlertsBinding: Binding<Bool> {
        categoryBinding(
            get: { appService.budgetAlertsEnabled },
            set: { try appService.setBudgetAlertsEnabled($0) },
            error: "Could not change budget alerts."
        )
    }

    private var transactionDailyCapBinding: Binding<Int> {
        Binding(
            get: { appService.transactionAlertDailyCap },
            set: { cap in
                do {
                    try appService.setTransactionAlertDailyCap(cap)
                    refreshPlan()
                } catch {
                    errorMessage = "Could not change the transaction alert limit."
                }
            }
        )
    }

    private var privacyLevelBinding: Binding<NotificationPrivacyLevel> {
        Binding(
            get: { appService.notificationPrivacyLevel },
            set: { level in
                do {
                    try appService.setNotificationPrivacyLevel(level)
                    refreshPlan()
                } catch {
                    errorMessage = "Could not change notification privacy."
                }
            }
        )
    }

    private var reviewTransactionBinding: Binding<Bool> {
        categoryBinding(
            get: { appService.transactionReviewAlertsEnabled },
            set: { try appService.setTransactionReviewAlertsEnabled($0) },
            error: "Could not change review alerts."
        )
    }

    private var largeTransactionBinding: Binding<Bool> {
        categoryBinding(
            get: { appService.largeTransactionAlertsEnabled },
            set: { try appService.setLargeTransactionAlertsEnabled($0) },
            error: "Could not change large transaction alerts."
        )
    }

    private func categoryBinding(
        get: @escaping @MainActor @Sendable () -> Bool,
        set: @escaping @MainActor @Sendable (Bool) throws -> Void,
        error message: String
    ) -> Binding<Bool> {
        Binding(
            get: {
                MainActor.assumeIsolated { get() }
            },
            set: { enabled in
                MainActor.assumeIsolated {
                    do {
                        try set(enabled)

                        if enabled {
                            Task { await requestPermissionIfNeeded() }
                        } else {
                            Task { await notificationService.refresh() }
                        }
                    } catch {
                        errorMessage = message
                    }
                }
            }
        )
    }

    private func enableNotifications() async {
        let state = await notificationService.authorizationState()

        if state.status == .notDetermined {
            _ = await notificationService.requestAuthorization()
        }

        await notificationService.refresh(promptForPermission: false)
        await refreshAuthorization()
    }

    private func requestPermissionIfNeeded() async {
        let state = await notificationService.authorizationState()

        if state.status == .notDetermined {
            _ = await notificationService.requestAuthorization()
        }

        await notificationService.refresh(promptForPermission: false)
        await refreshAuthorization()
    }

    private func refreshAuthorization() async {
        authorization = await notificationService.authorizationState()
    }

    private func refreshAfterSettings() async {
        await notificationService.refresh(promptForPermission: false)
        await refreshAuthorization()
    }

    private func openSystemSettings() {
        #if os(iOS)
        // Open Manoti's notification page directly. openSettingsURLString can land on the
        // Settings root, which makes the user hunt for the app.
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else {
            return
        }

        // SwiftUI's openURL can drop the special notification-settings URL and land on the
        // Settings root; UIApplication preserves the deep link.
        UIApplication.shared.open(url)
        #endif
    }

    // MARK: - Routine schedule

    private var customReminderTimes: [Int] {
        appService.reminderTimesMinutes.filter { !NotificationSchedule.presetMinutes.contains($0) }
    }

    private var customReminderTimeBinding: Binding<Date> {
        Binding(
            get: { dateForMinutes(customReminderMinutes) },
            set: { customReminderMinutes = minutes(from: $0) }
        )
    }

    private func weekdayName(_ weekday: NotificationWeekday) -> String {
        weekday.shortName
    }

    private func weekdayBinding(_ weekday: NotificationWeekday) -> Binding<Bool> {
        Binding(
            get: {
                appService.activeWeekdays.contains(NotificationWeekdays(weekday))
            },
            set: { enabled in
                var days = appService.activeWeekdays

                if enabled {
                    days.insert(NotificationWeekdays(weekday))
                } else {
                    days.remove(NotificationWeekdays(weekday))
                }

                saveActiveWeekdays(days)
            }
        )
    }

    private var dayPresetBinding: Binding<ReminderDayPreset?> {
        Binding(
            get: {
                let days = appService.activeWeekdays

                if days == .weekdays {
                    return .weekdays
                }

                if days == .weekends {
                    return .weekends
                }

                if days == .everyDay {
                    return .everyDay
                }

                return nil
            },
            set: { preset in
                guard let preset else {
                    return
                }

                switch preset {
                    case .weekdays:
                        saveActiveWeekdays(.weekdays)
                    case .weekends:
                        saveActiveWeekdays(.weekends)
                    case .everyDay:
                        saveActiveWeekdays(.everyDay)
                }
            }
        )
    }

    private var dailyCapBinding: Binding<Int> {
        Binding(
            get: { appService.routineReminderDailyCap },
            set: { cap in
                do {
                    try appService.setRoutineReminderDailyCap(cap)
                    refreshPlan()
                } catch {
                    errorMessage = "Could not change the daily reminder limit."
                }
            }
        )
    }

    private var quietHoursEnabledBinding: Binding<Bool> {
        Binding(
            get: { appService.quietHoursEnabled },
            set: { enabled in
                do {
                    try appService.setQuietHoursEnabled(enabled)
                    refreshPlan()
                } catch {
                    errorMessage = "Could not change quiet hours."
                }
            }
        )
    }

    private var quietStartBinding: Binding<Date> {
        Binding(
            get: { dateForMinutes(appService.quietHoursStartMinutes) },
            set: { value in
                saveQuietHours(start: minutes(from: value), end: appService.quietHoursEndMinutes)
            }
        )
    }

    private var quietEndBinding: Binding<Date> {
        Binding(
            get: { dateForMinutes(appService.quietHoursEndMinutes) },
            set: { value in
                saveQuietHours(start: appService.quietHoursStartMinutes, end: minutes(from: value))
            }
        )
    }

    private func toggleReminderTime(_ minute: Int) {
        var times = appService.reminderTimesMinutes

        if let index = times.firstIndex(of: minute) {
            times.remove(at: index)
        } else {
            times.append(minute)
        }

        saveReminderTimes(times)
    }

    private func addReminderTime(_ minute: Int) {
        guard !appService.reminderTimesMinutes.contains(minute) else {
            return
        }

        saveReminderTimes(appService.reminderTimesMinutes + [minute])
    }

    private func removeReminderTime(_ minute: Int) {
        saveReminderTimes(appService.reminderTimesMinutes.filter { $0 != minute })
    }

    private func saveReminderTimes(_ times: [Int]) {
        do {
            try appService.setReminderTimesMinutes(times)
            refreshPlan()
        } catch {
            errorMessage = "Could not save the reminder times."
        }
    }

    private func saveActiveWeekdays(_ days: NotificationWeekdays) {
        do {
            try appService.setActiveWeekdaysMask(days.rawValue)
            refreshPlan()
        } catch {
            errorMessage = "Could not save the active reminder days."
        }
    }

    private func saveQuietHours(start: Int, end: Int) {
        do {
            try appService.setQuietHours(startMinutes: start, endMinutes: end)
            refreshPlan()
        } catch {
            errorMessage = "Could not save quiet hours."
        }
    }

    private func saveDeliveryMode(_ mode: TransactionAlertDeliveryMode) {
        guard !(mode == .digest && appService.reminderTimesMinutes.isEmpty) else {
            return
        }

        do {
            try appService.setTransactionAlertDeliveryMode(mode)

            if mode == .off {
                Task { await notificationService.refresh() }
            } else {
                Task { await requestPermissionIfNeeded() }
            }
        } catch {
            errorMessage = "Could not change transaction alerts."
        }
    }

    private func refreshPlan() {
        Task { await notificationService.refresh() }
    }

    private func dateForMinutes(_ minute: Int) -> Date {
        NotificationSchedule.date(forMinutes: minute, on: Date(), calendar: .current) ?? Date()
    }

    private func minutes(from date: Date) -> Int {
        NotificationSchedule.minutes(from: date, calendar: .current)
    }

    // MARK: - Threshold

    private var thresholdText: String {
        let money = Money(
            minorUnits: appService.largeTransactionThresholdMinor,
            currency: appService.displayCurrency
        )
        return "\(money.decimalValue)"
    }

    private func saveLargeTransactionThreshold() {
        let trimmed = largeThresholdText.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            applyLargeTransactionThreshold(0)
            return
        }

        guard let parsed = MoneyParser.parse(trimmed, defaultCurrency: appService.displayCurrency)?.money,
            parsed.minorUnits >= 0
        else {
            largeThresholdText = thresholdText
            errorMessage = "Enter a valid threshold in \(appService.displayCurrency.code)."
            return
        }

        applyLargeTransactionThreshold(parsed.minorUnits)
    }

    private func applyLargeTransactionThreshold(_ minorUnits: Int64) {
        do {
            try appService.setLargeTransactionThresholdMinor(minorUnits)
            largeThresholdText = thresholdText
            Task { await notificationService.refresh() }
        } catch {
            errorMessage = "Could not save the large transaction threshold."
        }
    }
}
