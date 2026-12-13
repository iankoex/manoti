//
//  EntryFormView.swift
//  EntryFormFeature
//

import AppModels
import AppServices
import Modifiers
import SwiftUI

/// The shared money-entry form: keypad first, then account and category, then details.
///
/// Used by Add, Inbox review and Ledger edit. The caller supplies the navigation chrome
/// and, for review, a footer with the original message and the ignore action.
private enum TextFieldTarget: Hashable {
    case payee
    case note
}

private enum TagPickerTarget: Identifiable {
    case single
    case line(UUID)

    var id: String {
        switch self {
            case .single: "single"
            case .line(let id): id.uuidString
        }
    }
}

private enum CategoryPickerTarget: Identifiable {
    case single
    case line(UUID)

    var id: String {
        switch self {
            case .single: "single-category"
            case .line(let id): id.uuidString
        }
    }
}

public struct EntryFormView: View {
    @Bindable private var state: EntryFormState
    private let showsKindControl: Bool
    private let reviewOptions: AnyView
    private let footer: AnyView
    private let splitTemplate: SplitTemplate?

    @Environment(LoanService.self) private var loanService

    @FocusState private var focusedText: TextFieldTarget?
    @State private var tagPickerTarget: TagPickerTarget?
    @State private var categoryPickerTarget: CategoryPickerTarget?
    @State private var amountEntry: AmountEntryController
    @State private var isConfirmingOneLine = false
    @State private var isConfirmingLoanLink = false

    /// Starts the amount keypad in the same frame the form appears.
    ///
    /// The form is swapped when Add switches between payment and transfer. Opening the
    /// keypad from `.task` left it missing for the first frames of the new form, which read
    /// as the keyboard flashing as the two forms cross over.
    private static func initialAmountEntry(for state: EntryFormState) -> AmountEntryController {
        let controller = AmountEntryController()

        guard !state.isLinkedEntry else {
            return controller
        }

        controller.begin(
            .amount,
            text: state.amountText,
            currency: state.currency,
            allowsNegative: state.supportsSignToggle
        )
        return controller
    }

    public init(
        state: EntryFormState,
        showsKindControl: Bool = false,
        splitTemplate: SplitTemplate? = nil
    ) {
        _state = Bindable(state)
        self.showsKindControl = showsKindControl
        self.splitTemplate = splitTemplate
        self.reviewOptions = AnyView(EmptyView())
        self.footer = AnyView(EmptyView())
        _amountEntry = State(initialValue: Self.initialAmountEntry(for: state))
    }

    public init<Footer: View>(
        state: EntryFormState,
        showsKindControl: Bool = false,
        splitTemplate: SplitTemplate? = nil,
        @ViewBuilder footer: () -> Footer
    ) {
        _state = Bindable(state)
        self.showsKindControl = showsKindControl
        self.splitTemplate = splitTemplate
        self.reviewOptions = AnyView(EmptyView())
        self.footer = AnyView(footer())
        _amountEntry = State(initialValue: Self.initialAmountEntry(for: state))
    }

    public init<ReviewOptions: View, Footer: View>(
        state: EntryFormState,
        showsKindControl: Bool = false,
        splitTemplate: SplitTemplate? = nil,
        @ViewBuilder reviewOptions: () -> ReviewOptions,
        @ViewBuilder footer: () -> Footer
    ) {
        _state = Bindable(state)
        self.showsKindControl = showsKindControl
        self.splitTemplate = splitTemplate
        self.reviewOptions = AnyView(reviewOptions())
        self.footer = AnyView(footer())
        _amountEntry = State(initialValue: Self.initialAmountEntry(for: state))
    }

    public var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if state.isLinkedEntry {
                        linkedNotice
                    } else {
                        if showsKindControl {
                            kindSection
                        }

                        amountDisplay

                        if state.isTransferForm, state.transferNeedsCounterpartAmount {
                            transferCounterpartAmountField
                        }

                        if state.isTransferForm {
                            transferAccountsSection
                        } else {
                            accountPicker

                            if showsLinkSection {
                                linkSection

                                if state.link == .loan {
                                    loanSection
                                }
                            }
                        }

                        if state.showsCategory, !state.isSplit,
                            let template = splitTemplate,
                            let summary = splitTemplateSummary(template)
                        {
                            splitTemplateButton(template, summary: summary)
                        }

                        if let validationHint {
                            Text(validationHint)
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        if state.isTransferForm {
                            Text("A transfer has no category.")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        if state.showsCategory {
                            categoryAndTagsSection
                        }

                        detailsSection
                        reviewOptions
                        footer
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .amountKeypad(
                controller: amountEntry,
                title: amountTitle(for:),
                onApply: { target, text in setAmountText(text, for: target) }
            )
            .task {
                guard !state.isLinkedEntry else {
                    return
                }

                state.reloadLoans(loanService: loanService)
            }
            .onChange(of: state.selectedAccountID) { _, _ in
                state.reloadLoans(loanService: loanService)

                if amountEntry.active == .amount,
                    amountEntry.calculator.currency != state.currency
                {
                    amountEntry.refreshCurrency(state.currency)
                }
            }
            .onChange(of: focusedText) { _, target in
                guard target != nil else {
                    return
                }

                amountEntry.dismiss()
            }
            .onChange(of: amountEntry.active) { _, target in
                guard let target else {
                    return
                }

                withAnimation(.snappy(duration: 0.2)) {
                    proxy.scrollTo(amountAnchor(for: target), anchor: .top)
                }
            }
            .sheet(item: $tagPickerTarget) { target in
                switch target {
                    case .single:
                        TagPickerSheet(
                            selection: Binding(
                                get: { state.selectedTagIDs },
                                set: { state.selectedTagIDs = $0 }
                            ),
                            onCreated: { state.availableTags.append($0) }
                        )

                    case .line(let id):
                        TagPickerSheet(
                            selection: Binding(
                                get: { state.lineDrafts?.first { $0.id == id }?.tagIDs ?? [] },
                                set: { newValue in
                                    guard let index = state.lineDrafts?.firstIndex(where: { $0.id == id }) else {
                                        return
                                    }

                                    state.lineDrafts?[index].tagIDs = newValue
                                }
                            ),
                            onCreated: { state.availableTags.append($0) }
                        )
                }
            }
            .sheet(item: $categoryPickerTarget) { target in
                switch target {
                    case .single:
                        CategoryPickerSheet(
                            groups: state.groups,
                            currentCategory: state.selectedCategory,
                            categoryKind: state.kind.categoryKind,
                            onCategorySaved: state.registerCategory,
                            selectedCategoryID: $state.selectedCategoryID
                        )

                    case .line(let id):
                        CategoryPickerSheet(
                            groups: state.groups,
                            currentCategory: lineCategory(for: id),
                            categoryKind: state.kind.categoryKind,
                            onCategorySaved: state.registerCategory,
                            selectedCategoryID: categoryBinding(for: id)
                        )
                }
            }
            .alert("Turn this into one line?", isPresented: $isConfirmingOneLine) {
                Button("Discard lines", role: .destructive) {
                    beginAmountEntry(.amount)
                    state.endSplit()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "The split will be discarded. The entry total stays, and only the first line's category and tags will remain. This can't be undone."
                )
            }
            .confirmationDialog(
                "Turn this entry into a loan?",
                isPresented: $isConfirmingLoanLink,
                titleVisibility: .visible
            ) {
                Button("Convert to loan", role: .destructive) { state.setLink(.loan) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The category, split lines and tags on this entry will be removed. A loan has no categories.")
            }
        }
    }

    /// Explains why the primary action is disabled. Hidden on Add until the user starts.
    private var validationHint: String? {
        guard !state.canSave else {
            return nil
        }

        if state.purpose == .create, state.amountText.isEmpty {
            return nil
        }

        // The split editor's footer already shows the running total and the difference.
        if state.isSplit, !state.isTransferForm, state.splitValidationMessage != nil {
            return nil
        }

        return state.validationMessage
    }

    private var linkedNotice: some View {
        Label {
            Text("This entry belongs to a transfer, loan or investment. Change it from its own screen.")
        } icon: {
            Image(systemName: "link")
        }
        .foregroundStyle(.secondary)
    }

    private var kindSection: some View {
        Group {
            if state.isTypeEditable {
                Picker(
                    "Type",
                    selection: Binding(
                        get: { state.type },
                        set: { state.setType($0) }
                    )
                ) {
                    ForEach(state.typeOptions) { type in
                        Text(type.displayName).tag(type)
                    }
                }
                .pickerStyle(.segmented)
            } else {
                HStack {
                    Text("Type")
                        .font(.subheadline)

                    Spacer(minLength: 12)

                    Text(state.kind.displayName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var amountDisplay: some View {
        AmountEntryField(
            controller: amountEntry,
            amountText: $state.amountText,
            feeText: $state.feeText,
            currency: state.currency,
            amountLabel: state.isTransferForm ? state.transferAmountLabel : nil,
            allowsNegative: state.supportsSignToggle,
            onActivate: beginAmountEntry
        )
        .id("amount-anchor")
    }

    // MARK: - Amount keypad

    private func amountAnchor(for target: AmountEntryController.Target) -> String {
        switch target {
            case .amount, .fee, .received:
                return "amount-anchor"
            case .counterpart:
                return "counterpart-anchor"
            case .line(let id):
                return "line-\(id.uuidString)"
        }
    }

    private func amountTitle(for target: AmountEntryController.Target) -> String {
        switch target {
            case .amount:
                return state.isTransferForm ? state.transferAmountLabel : "Amount"
            case .fee:
                return "Fee"
            case .counterpart:
                return state.transferCounterpartAmountLabel
            case .received:
                return "Received"
            case .line(let id):
                let index = state.lineDrafts?.firstIndex(where: { $0.id == id }) ?? 0
                return "Line \(index + 1) amount"
        }
    }

    private func amountCurrency(for target: AmountEntryController.Target) -> Currency {
        switch target {
            case .amount, .received:
                return state.currency
            case .fee:
                return state.isTransferForm ? state.transferFeeCurrency : state.currency
            case .counterpart:
                return state.transferCounterpartCurrency
            case .line:
                return state.currency
        }
    }

    private func amountText(for target: AmountEntryController.Target) -> String {
        switch target {
            case .amount:
                return state.amountText
            case .fee:
                return state.feeText
            case .counterpart:
                return state.counterpartAmountText
            case .received:
                return ""
            case .line(let id):
                return state.lineDrafts?.first { $0.id == id }?.amountText ?? ""
        }
    }

    private func allowsNegativeAmount(for target: AmountEntryController.Target) -> Bool {
        target == .amount && state.supportsSignToggle
    }

    private func setAmountText(_ text: String, for target: AmountEntryController.Target) {
        let sanitised = EntryFormState.sanitisedAmountText(
            text,
            exponent: amountCurrency(for: target).exponent,
            allowsNegative: allowsNegativeAmount(for: target)
        )

        switch target {
            case .amount:
                state.amountText = sanitised
            case .fee:
                state.feeText = sanitised
            case .counterpart:
                state.counterpartAmountText = sanitised
            case .received:
                return
            case .line(let id):
                guard let index = state.lineDrafts?.firstIndex(where: { $0.id == id }) else {
                    return
                }

                state.lineDrafts?[index].amountText = sanitised
        }
    }

    private func beginAmountEntry(_ target: AmountEntryController.Target) {
        guard !state.isLinkedEntry, amountEntry.active != target else {
            return
        }

        if let previous = amountEntry.finish(commit: true) {
            setAmountText(previous.1, for: previous.0)
        }
        focusedText = nil
        amountEntry.begin(
            target,
            text: amountText(for: target),
            currency: amountCurrency(for: target),
            allowsNegative: allowsNegativeAmount(for: target)
        )
    }

    private func dismissAmountEntryForSheet() {
        guard let finished = amountEntry.finish(commit: true) else {
            // An invalid expression would leave the keypad up over the sheet.
            amountEntry.dismiss()
            return
        }

        setAmountText(finished.1, for: finished.0)
    }

    private var accountPicker: some View {
        AccountChipPicker(
            title: "Account",
            accounts: state.accounts,
            selection: $state.selectedAccountID,
            emptyMessage: "Add an account first."
        )
    }

    /// Link controls are offered only where a link can still be chosen: an ordinary
    /// expense or income, outside a transfer and outside an entry another feature owns.
    private var showsLinkSection: Bool {
        !state.isLinkedEntry
            && !state.isTransferForm
            && (state.kind == .expense || state.kind == .income)
    }

    private var linkSection: some View {
        Menu {
            Button("None") { linkSelection.wrappedValue = .none }
            Button("Loan") { linkSelection.wrappedValue = .loan }
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(linkDisplayName)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            } label: {
                Label("Link", systemImage: "link")
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
        .accessibilityLabel("Link, \(linkDisplayName)")
    }

    private var linkDisplayName: String {
        state.link == .loan ? "Loan" : "None"
    }

    /// Asks before a Loan link throws away an existing entry's lines or tags. A new entry
    /// has nothing to lose, so it switches straight away.
    private var linkSelection: Binding<TransactionLink> {
        Binding(
            get: { state.link },
            set: { newValue in
                if newValue == .loan, state.linkConversionWouldDiscardContent {
                    isConfirmingLoanLink = true
                } else {
                    state.setLink(newValue)
                }
            }
        )
    }

    private var loanSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Loan")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: 0) {
                HStack {
                    Text("Action")
                        .font(.subheadline)

                    Spacer(minLength: 12)

                    Picker(
                        "Action",
                        selection: $state.loanAction
                    ) {
                        Text(lendActionLabel).tag(LoanLinkAction.lendOrBorrow)
                        Text(repaymentActionLabel).tag(LoanLinkAction.repayment)
                    }
                    .labelsHidden()
                }
                .formRow()

                Divider()
                    .padding(.leading, 14)

                if let directionCaption {
                    HStack {
                        Text(directionCaption)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        Spacer(minLength: 0)
                    }
                    .formRow()

                    Divider()
                        .padding(.leading, 14)
                }

                HStack {
                    Text("Loan")
                        .font(.subheadline)

                    Spacer(minLength: 12)

                    loanPicker
                }
                .formRow()

                if isCreatingNewLoan {
                    Divider()
                        .padding(.leading, 14)

                    Toggle(isOn: dueDateEnabled) {
                        Text("Due date")
                            .font(.subheadline)
                    }
                    .formRow()

                    if state.loanDueAt != nil {
                        Divider()
                            .padding(.leading, 14)

                        HStack {
                            Text("Due")
                                .font(.subheadline)

                            Spacer(minLength: 12)

                            DatePicker(
                                "",
                                selection: dueDateValue,
                                displayedComponents: .date
                            )
                            .labelsHidden()
                        }
                        .formRow()
                    }
                }
            }
            .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))

            Text("A loan is not spending and is not counted in budgets.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var loanPicker: some View {
        if state.loanAction == .repayment {
            if state.selectableLoans.isEmpty {
                Text("No matching loans")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Loan", selection: $state.selectedLoanID) {
                    if state.selectedLoanID == nil {
                        Text("Choose a loan").tag(Optional<UUID>.none)
                    }

                    ForEach(state.selectableLoans) { loan in
                        loanOption(loan)
                    }
                }
                .labelsHidden()
            }
        } else {
            Picker("Loan", selection: $state.selectedLoanID) {
                Text("New loan").tag(Optional<UUID>.none)

                ForEach(state.selectableLoans) { loan in
                    loanOption(loan)
                }
            }
            .labelsHidden()
        }
    }

    private func loanOption(_ loan: Loan) -> some View {
        Text("\(loan.counterparty) · \(loan.outstanding.formatted())")
            .tag(Optional(loan.id))
    }

    /// True while the form records new principal or a new loan, and so may take a due date.
    private var isCreatingNewLoan: Bool {
        state.loanAction == .lendOrBorrow && state.selectedLoanID == nil
    }

    private var defaultLoanDueDate: Date {
        Calendar.current.date(byAdding: .month, value: 1, to: state.occurredAt) ?? state.occurredAt
    }

    private var dueDateEnabled: Binding<Bool> {
        Binding(
            get: { state.loanDueAt != nil },
            set: { isOn in
                if isOn {
                    state.loanDueAt = state.loanDueAt ?? defaultLoanDueDate
                } else {
                    state.loanDueAt = nil
                }
            }
        )
    }

    private var dueDateValue: Binding<Date> {
        Binding(
            get: { state.loanDueAt ?? defaultLoanDueDate },
            set: { state.loanDueAt = $0 }
        )
    }

    private var lendActionLabel: String {
        state.kind == .income ? "Borrow money" : "Lend money"
    }

    private var repaymentActionLabel: String {
        state.kind == .income ? "Receive a repayment" : "Repay a loan"
    }

    private var directionCaption: String? {
        guard let direction = state.loanDirection else {
            return nil
        }

        switch direction {
            case .lent:
                return "Lent · Owed to me"
            case .borrowed:
                return "Borrowed · I owe"
        }
    }

    private var hidesPayeeForLoan: Bool {
        state.link == .loan && (state.loanAction == .repayment || state.selectedLoan != nil)
    }

    private var transferCounterpartAmountField: some View {
        SecondaryAmountField(
            label: state.transferCounterpartAmountLabel,
            text: $state.counterpartAmountText,
            currency: state.transferCounterpartCurrency,
            isActive: amountEntry.active == .counterpart,
            style: .field,
            onTap: { beginAmountEntry(.counterpart) }
        )
        .id("counterpart-anchor")
    }

    /// Two account strips, the same account cards the one-account form uses. From and To
    /// each take one tap; there is no menu to open first.
    private var transferAccountsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            AccountChipPicker(
                title: "From",
                accounts: transferSourceAccounts,
                selection: Binding(
                    get: { state.transferSourceID },
                    set: { id in
                        guard let id else {
                            return
                        }

                        state.selectTransferSource(id)
                    }
                ),
                emptyMessage: "Add an account first."
            )

            AccountChipPicker(
                title: "To",
                accounts: transferDestinationAccounts,
                selection: Binding(
                    get: { state.transferDestinationID },
                    set: { id in
                        guard let id else {
                            return
                        }

                        state.selectTransferDestination(id)
                    }
                ),
                disabledID: state.transferSourceID,
                emptyMessage: "Add another account to transfer to."
            )

            if state.knownSideAccounts.isEmpty {
                Text("Add an account in \(state.currency.code) first.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var transferSourceAccounts: [Account] {
        state.kind == .transferOut ? state.knownSideAccounts : state.counterpartAccounts
    }

    private var transferDestinationAccounts: [Account] {
        state.kind == .transferIn ? state.knownSideAccounts : state.counterpartAccounts
    }

    private var categoryAndTagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(state.isSplit ? "Lines" : "Category and tags")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()
            }
            .overlay(alignment: .bottomTrailing) {
                Button {
                    if state.isSplit {
                        if state.splitWouldDiscardContent {
                            isConfirmingOneLine = true
                        } else {
                            beginAmountEntry(.amount)
                            state.endSplit()
                        }
                    } else {
                        beginAmountEntry(.amount)
                        state.beginSplit()
                    }
                } label: {
                    Text(state.isSplit ? "One line" : "Split into lines")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 8)
                        .frame(height: 32, alignment: .bottom)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }

            if state.isSplit {
                splitContent
            } else {
                categoryAndTagsCard

                if let suggestionNote = state.suggestionNote {
                    Text(suggestionNote)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var categoryAndTagsCard: some View {
        VStack(spacing: 0) {
            categoryActionRow(category: state.selectedCategory) {
                dismissAmountEntryForSheet()
                categoryPickerTarget = .single
            }

            Divider()
                .padding(.leading, 14)

            tagsActionRow(tagIDs: state.selectedTagIDs) {
                dismissAmountEntryForSheet()
                tagPickerTarget = .single
            }
        }
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
    }

    private func categoryActionRow(
        category: SpendingCategory?,
        action: @escaping () -> Void
    ) -> some View {
        let tint = category.map { ManotiColor.forHex($0.colorHex) } ?? Color.secondary

        return Button(action: action) {
            LabeledContent {
                HStack(spacing: 6) {
                    if let category {
                        Image(systemName: category.symbolName)
                            .font(.caption2)
                            .foregroundStyle(tint)
                    }

                    Text(category?.name ?? "Choose")
                        .foregroundStyle(tint)
                        .lineLimit(1)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            } label: {
                Label("Category", systemImage: "square.grid.2x2")
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.map { "Category, \($0.name)" } ?? "Category, choose")
    }

    private func tagsActionRow(
        tagIDs: Set<UUID>,
        action: @escaping () -> Void
    ) -> some View {
        labeledActionRow(
            "Tags",
            systemImage: "tag",
            value: tagSummary(for: tagIDs),
            action: action
        )
    }

    private func labeledActionRow(
        _ title: String,
        systemImage: String,
        value: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(value)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            } label: {
                Label(title, systemImage: systemImage)
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(value)")
    }

    private func lineCategory(for id: UUID) -> SpendingCategory? {
        guard let categoryID = state.lineDrafts?.first(where: { $0.id == id })?.categoryID else {
            return nil
        }

        return state.categories.first { $0.id == categoryID }
    }

    private func splitTemplateSummary(_ template: SplitTemplate) -> String? {
        let names = Dictionary(uniqueKeysWithValues: state.categories.map { ($0.id, $0.name) })
        return template.summary(categoryNames: names)
    }

    private func splitTemplateButton(_ template: SplitTemplate, summary: String) -> some View {
        Button {
            beginAmountEntry(.amount)
            state.applySplitTemplate(template)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Split like last time")
                        .font(.subheadline.weight(.medium))

                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var splitContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array((state.lineDrafts ?? []).enumerated()), id: \.element.id) { index, draft in
                splitLineSection(draft, index: index)
            }

            splitAddButtons

            Text(remainderText)
                .font(.caption)
                .foregroundStyle(AnyShapeStyle(state.splitRemainderMinor == 0 ? Color.secondary : Color.orange))
        }
    }

    private var splitAddButtons: some View {
        VStack(spacing: 8) {
            Button {
                if let id = state.addLine() {
                    beginAmountEntry(.line(id))
                }
            } label: {
                Label("Add line", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)

            if state.splitRemainderMinor > 0 {
                Button {
                    if let id = state.addRemainderLine() {
                        beginAmountEntry(.line(id))
                    }
                } label: {
                    Label("Add remainder line", systemImage: "plus.circle")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func splitLineSection(_ draft: LineDraft, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Line \(index + 1)")
                    .font(.subheadline.weight(.semibold))

                Spacer()

                if (state.lineDrafts?.count ?? 0) > 1 {
                    Button {
                        state.removeLine(draft.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove line \(index + 1)")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)

            Divider()
                .padding(.leading, 14)

            lineAmountRow(draft, index: index)

            Divider()
                .padding(.leading, 14)

            categoryActionRow(category: lineCategory(for: draft.id)) {
                dismissAmountEntryForSheet()
                categoryPickerTarget = .line(draft.id)
            }

            Divider()
                .padding(.leading, 14)

            tagsActionRow(tagIDs: draft.tagIDs) {
                dismissAmountEntryForSheet()
                tagPickerTarget = .line(draft.id)
            }
        }
        .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
        .id("line-\(draft.id.uuidString)")
    }

    private func lineAmountRow(_ draft: LineDraft, index: Int) -> some View {
        let isActive = amountEntry.active == .line(draft.id)
        let text = state.lineDrafts?.first { $0.id == draft.id }?.amountText ?? ""
        let displayText = text.isEmpty ? "0" : AmountEntry.groupedText(text)

        return Button {
            beginAmountEntry(.line(draft.id))
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    Text(displayText)
                        .monospacedDigit()
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)

                    Text(state.currency.code)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            } label: {
                Label("Amount", systemImage: "banknote")
            }
            .font(.subheadline)
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            .background(isActive ? Color.accentColor.opacity(0.10) : Color.clear)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Line \(index + 1) amount, \(displayText)")
    }

    private var remainderText: String {
        let total = Money(minorUnits: state.linesTotalMinor, currency: state.currency).formatted()
        let entry = Money(minorUnits: state.parsedAmount?.minorUnits ?? 0, currency: state.currency).formatted()

        guard state.splitRemainderMinor != 0 else {
            return "Lines add up to \(total)"
        }

        let remaining = Money(minorUnits: abs(state.splitRemainderMinor), currency: state.currency)
            .formatted()
        return state.splitRemainderMinor > 0
            ? "Lines add up to \(total) of \(entry) · \(remaining) left"
            : "Lines add up to \(total) of \(entry) · \(remaining) over"
    }

    private func tagSummary(for ids: Set<UUID>) -> String {
        let names = state.tagObjects(for: ids).map(\.name)
        return names.isEmpty ? "None" : names.joined(separator: ", ")
    }

    private func categoryBinding(for id: UUID) -> Binding<UUID?> {
        Binding(
            get: { state.lineDrafts?.first { $0.id == id }?.categoryID },
            set: { newValue in
                guard let index = state.lineDrafts?.firstIndex(where: { $0.id == id }) else {
                    return
                }

                state.lineDrafts?[index].categoryID = newValue
            }
        )
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Details")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            FormCard {
                HStack {
                    Text("Date")
                        .font(.subheadline)

                    Spacer(minLength: 12)

                    DatePicker(
                        "",
                        selection: $state.occurredAt,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .labelsHidden()
                }
                .formRow()

                if !hidesPayeeForLoan {
                    Divider()
                        .padding(.leading, 14)

                    HStack {
                        Text("Payee")
                            .font(.subheadline)

                        Spacer(minLength: 12)

                        VStack(alignment: .trailing, spacing: 2) {
                            TextField("Optional", text: $state.payee)
                                .multilineTextAlignment(.trailing)
                                .focused($focusedText, equals: .payee)

                            if !state.channelName.isEmpty {
                                Text("via \(state.channelName)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else if state.entry?.isConfirmationOnly == true {
                                Text("From a bank receipt")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .formRow()
                }

                Divider()
                    .padding(.leading, 14)

                HStack(alignment: .top) {
                    Text("Note")
                        .font(.subheadline)

                    Spacer(minLength: 12)

                    TextField("Optional", text: $state.note, axis: .vertical)
                        .lineLimit(1...3)
                        .multilineTextAlignment(.trailing)
                        .focused($focusedText, equals: .note)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
        }
    }
}
