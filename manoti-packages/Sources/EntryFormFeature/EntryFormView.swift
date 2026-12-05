//
//  EntryFormView.swift
//  EntryFormFeature
//

import AppModels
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

private enum AmountTarget: Hashable, Identifiable {
    case amount
    case fee
    case counterpart
    case line(UUID)

    var id: String {
        switch self {
            case .amount: "amount"
            case .fee: "fee"
            case .counterpart: "counterpart"
            case .line(let id): id.uuidString
        }
    }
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

    @FocusState private var focusedText: TextFieldTarget?
    @State private var tagPickerTarget: TagPickerTarget?
    @State private var categoryPickerTarget: CategoryPickerTarget?
    @State private var activeAmount: AmountTarget?
    @State private var calculator = AmountCalculator(
        text: "",
        currency: CurrencyCatalog.defaultCurrency
    )
    @State private var calculatorInitialText = ""
    @State private var isConfirmingOneLine = false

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
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let target = activeAmount {
                    CalculatorKeypad(
                        title: amountTitle(for: target),
                        calculator: $calculator,
                        onCancel: cancelAmountEntry,
                        onConfirm: commitAmountEntry
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .task {
                // The amount keypad is the first thing the form opens with.
                guard !state.isLinkedEntry else {
                    return
                }

                beginAmountEntry(.amount)
            }
            .onChange(of: focusedText) { _, target in
                if target != nil {
                    activeAmount = nil
                }
            }
            .onChange(of: calculator) { _, value in
                guard let target = activeAmount, value.errorMessage == nil else {
                    return
                }

                setAmountText(value.formText, for: target)
            }
            .onChange(of: activeAmount) { _, target in
                guard let target else {
                    return
                }

                withAnimation(.snappy(duration: 0.2)) {
                    proxy.scrollTo(amountAnchor(for: target), anchor: .top)
                }
            }
            .animation(.snappy(duration: 0.25), value: activeAmount)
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
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(
                    state.isTransferForm
                        ? "\(state.transferAmountLabel) · \(state.currency.code)"
                        : state.currency.code
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

                Button {
                    beginAmountEntry(.amount)
                } label: {
                    Text(state.amountText.isEmpty ? "0" : AmountEntry.groupedText(state.amountText))
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .overlay(alignment: .bottom) {
                            if activeAmount == .amount {
                                Rectangle()
                                    .frame(height: 2)
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Amount")
                .accessibilityValue(
                    state.amountText.isEmpty ? "0" : AmountEntry.groupedText(state.amountText)
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 8) {
                feeField

                if state.supportsSignToggle {
                    Button {
                        if activeAmount == .amount {
                            calculator.press(.sign)
                        } else {
                            state.toggleAmountSign()
                        }
                    } label: {
                        Image(systemName: "plus.forwardslash.minus")
                            .font(.caption.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Change amount sign")
                }
            }
        }
        .id("amount-anchor")
    }

    // MARK: - Amount keypad

    private func amountAnchor(for target: AmountTarget) -> String {
        switch target {
            case .amount, .fee:
                return "amount-anchor"
            case .counterpart:
                return "counterpart-anchor"
            case .line(let id):
                return "line-\(id.uuidString)"
        }
    }

    private func amountTitle(for target: AmountTarget) -> String {
        switch target {
            case .amount:
                return state.isTransferForm ? state.transferAmountLabel : "Amount"
            case .fee:
                return "Fee"
            case .counterpart:
                return state.transferCounterpartAmountLabel
            case .line(let id):
                let index = state.lineDrafts?.firstIndex(where: { $0.id == id }) ?? 0
                return "Line \(index + 1) amount"
        }
    }

    private func amountCurrency(for target: AmountTarget) -> Currency {
        switch target {
            case .amount:
                return state.currency
            case .fee:
                return state.isTransferForm ? state.transferFeeCurrency : state.currency
            case .counterpart:
                return state.transferCounterpartCurrency
            case .line:
                return state.currency
        }
    }

    private func amountText(for target: AmountTarget) -> String {
        switch target {
            case .amount:
                return state.amountText
            case .fee:
                return state.feeText
            case .counterpart:
                return state.counterpartAmountText
            case .line(let id):
                return state.lineDrafts?.first { $0.id == id }?.amountText ?? ""
        }
    }

    private func allowsNegativeAmount(for target: AmountTarget) -> Bool {
        target == .amount && state.supportsSignToggle
    }

    private func setAmountText(_ text: String, for target: AmountTarget) {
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
            case .line(let id):
                guard let index = state.lineDrafts?.firstIndex(where: { $0.id == id }) else {
                    return
                }

                state.lineDrafts?[index].amountText = sanitised
        }
    }

    private func beginAmountEntry(_ target: AmountTarget) {
        guard !state.isLinkedEntry, activeAmount != target else {
            return
        }

        finishActiveAmount(commit: true)
        focusedText = nil

        let text = amountText(for: target)
        calculatorInitialText = text
        calculator = AmountCalculator(
            text: text,
            currency: amountCurrency(for: target),
            allowsNegative: allowsNegativeAmount(for: target)
        )
        activeAmount = target
    }

    private func finishActiveAmount(commit: Bool) {
        guard let target = activeAmount else {
            return
        }

        if commit {
            if let text = calculator.finish() {
                setAmountText(text, for: target)
            }
        } else {
            setAmountText(calculatorInitialText, for: target)
        }

        activeAmount = nil
    }

    private func commitAmountEntry() {
        finishActiveAmount(commit: true)
    }

    private func cancelAmountEntry() {
        finishActiveAmount(commit: false)
    }

    private func dismissAmountEntryForSheet() {
        finishActiveAmount(commit: true)
    }

    private var feeField: some View {
        let isActive = activeAmount == .fee
        let value = state.feeText.isEmpty ? "0" : AmountEntry.groupedText(state.feeText)

        return Button {
            beginAmountEntry(.fee)
        } label: {
            HStack(spacing: 5) {
                Text("Fee")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text(value)
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(isActive ? .primary : .secondary)
                    .frame(minWidth: 34, alignment: .trailing)
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 36)
            .background(
                isActive ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.10),
                in: .capsule
            )
            .overlay {
                Capsule()
                    .strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 1.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Fee, \(value)")
    }

    private var accountPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Account")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if state.accounts.isEmpty {
                Text("Add an account first.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(state.accounts) { account in
                            AccountChip(
                                account: account,
                                isSelected: state.selectedAccountID == account.id
                            )
                            .onTapGesture { state.selectedAccountID = account.id }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private var transferCounterpartAmountField: some View {
        let isActive = activeAmount == .counterpart
        let value = state.counterpartAmountText.isEmpty ? "0" : AmountEntry.groupedText(state.counterpartAmountText)

        return Button {
            beginAmountEntry(.counterpart)
        } label: {
            HStack(spacing: 10) {
                Text(state.transferCounterpartAmountLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 8)

                Text(value)
                    .font(.headline)
                    .monospacedDigit()
                    .lineLimit(1)

                Text(state.transferCounterpartCurrency.code)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .background(
                isActive ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08),
                in: .rect(cornerRadius: 14)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isActive ? Color.accentColor : .clear, lineWidth: 1.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(state.transferCounterpartAmountLabel), \(value)")
        .id("counterpart-anchor")
    }

    /// Two account strips, the same account cards the one-account form uses. From and To
    /// each take one tap; there is no menu to open first.
    private var transferAccountsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            accountChipRow(
                title: "From",
                accounts: transferSourceAccounts,
                selectedID: state.transferSourceID,
                disabledID: nil
            ) { id in
                state.selectTransferSource(id)
            }

            accountChipRow(
                title: "To",
                accounts: transferDestinationAccounts,
                selectedID: state.transferDestinationID,
                disabledID: state.transferSourceID
            ) { id in
                state.selectTransferDestination(id)
            }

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

    private func accountChipRow(
        title: String,
        accounts: [Account],
        selectedID: UUID?,
        disabledID: UUID?,
        onSelect: @escaping (UUID) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if accounts.isEmpty {
                Text(title == "To" ? "Add another account to transfer to." : "Add an account first.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(accounts) { account in
                            let isDisabled = account.id == disabledID

                            AccountChip(
                                account: account,
                                isSelected: selectedID == account.id
                            )
                            .opacity(isDisabled ? 0.35 : 1)
                            .disabled(isDisabled)
                            .allowsHitTesting(!isDisabled)
                            .onTapGesture {
                                guard !isDisabled else {
                                    return
                                }

                                onSelect(account.id)
                            }
                            .accessibilityHint(
                                isDisabled ? "Already selected on the other side." : ""
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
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
        let isActive = activeAmount == .line(draft.id)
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

            VStack(spacing: 0) {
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
                .detailRow()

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
                .detailRow()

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
            .background(.quaternary.opacity(0.25), in: .rect(cornerRadius: 14))
        }
    }
}

extension View {
    fileprivate func detailRow() -> some View {
        padding(.horizontal, 14)
            .frame(minHeight: 46)
    }
}
