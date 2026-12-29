#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyDesignSystem
import BudgelyComponents

/// Center Action — Quick Add Modal detent sheet with Expense/Income/Transfer toggle,
/// capture input tabs, account/category pickers, optional transfer fee picker,
/// NumberTickerView live readout, custom tactile numpad, and Hybrid A/C high-contrast CTA.
public struct QuickAddSheetView: View {
    public let viewModel: QuickAddViewModel
    public let accounts: [AccountDTO]
    public let locale: BudgelyLocaleMode
    public let onCommitted: (PostedJournalEntry) -> Void
    public let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var noteText: String = ""
    @State private var feeText: String = ""
    @State private var captureInputText: String = ""
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: QuickAddViewModel,
        accounts: [AccountDTO],
        locale: BudgelyLocaleMode = .idID,
        onCommitted: @escaping (PostedJournalEntry) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.accounts = accounts
        self.locale = locale
        self.onCommitted = onCommitted
        self.onDismiss = onDismiss
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    private var activeAccounts: [AccountDTO] {
        accounts.filter { !$0.isArchived && $0.currency == viewModel.currency }
    }

    private var sourceAccounts: [AccountDTO] {
        switch viewModel.mode {
        case .expense:
            return activeAccounts.filter { $0.type == .asset || $0.type == .liability }
        case .income, .transfer:
            return activeAccounts.filter { $0.type == .asset }
        }
    }

    private var destinationAccounts: [AccountDTO] {
        activeAccounts.filter { $0.type == .asset && $0.id != viewModel.sourceAccountID }
    }

    private var categoryAccounts: [AccountDTO] {
        switch viewModel.mode {
        case .expense:
            return activeAccounts.filter { $0.type == .expense }
        case .income:
            return activeAccounts.filter { $0.type == .income }
        case .transfer:
            return []
        }
    }

    private var feeExpenseAccounts: [AccountDTO] {
        activeAccounts.filter { $0.type == .expense }
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            ScrollView {
                VStack(spacing: CGFloat(BudgelySpacing.md)) {
                    modeSegmentedControl
                    captureTabRow
                    if viewModel.captureTab != .manual {
                        liveCaptureInputCard
                    }
                    amountPreviewCard
                    accountPickersCard
                    TextField(locale == .idID ? "Catatan" : "Note", text: $noteText)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: noteText) { _, newValue in
                            viewModel.note = newValue
                        }
                    numpadGrid
                    if let errorMessage = viewModel.lastErrorMessage {
                        Text(errorMessage)
                            .font(BudgelyTypography.caption)
                            .foregroundStyle(colors.semanticExpense)
                    }
                    commitButton
                }
                .padding(CGFloat(BudgelySpacing.lg))
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Catat Cepat" : "Quick Add")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        onDismiss()
                    }
                    .budgelyMinTouchTarget()
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            noteText = viewModel.note
            feeText = viewModel.adminFeeMinor > 0 ? "\(viewModel.adminFeeMinor)" : ""
            syncDefaultSelections()
        }
    }

    private var modeSegmentedControl: some View {
        HStack(spacing: CGFloat(BudgelySpacing.xs)) {
            modeButton(title: locale == .idID ? "Pengeluaran" : "Expense", target: .expense)
            modeButton(title: locale == .idID ? "Pemasukan" : "Income", target: .income)
            modeButton(title: "Transfer", target: .transfer)
        }
        .padding(4)
        .background(colors.surfaceCard, in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous))
    }

    private func modeButton(title: String, target: QuickAddMode) -> some View {
        let isActive = viewModel.mode == target
        return Button {
            viewModel.mode = target
            syncDefaultSelections()
            refreshRevision += 1
        } label: {
            Text(title)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(isActive ? colors.brandAccentOnPrimary : colors.textSecondary)
                .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                .background(
                    isActive ? colors.brandAccent : Color.clear,
                    in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill) - 2, style: .continuous)
                )
        }
        .buttonStyle(.plain)
    }

    private var captureTabRow: some View {
        HStack(spacing: CGFloat(BudgelySpacing.xs)) {
            capturePill(title: "Manual", tab: .manual)
            capturePill(title: "OCR", tab: .ocr)
            capturePill(title: locale == .idID ? "Suara/Chat" : "Voice/Chat", tab: .voiceChat)
            capturePill(title: "Shortcuts", tab: .shortcut)
        }
    }

    private func capturePill(title: String, tab: CaptureInputTab) -> some View {
        let isActive = viewModel.captureTab == tab
        return Button {
            viewModel.captureTab = tab
            refreshRevision += 1
        } label: {
            Text(title)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(isActive ? colors.brandAccent : colors.textSecondary)
                .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                .background(colors.surfaceCard, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(isActive ? colors.brandAccent : colors.borderSubtle, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private var liveCaptureInputCard: some View {
        let placeholder: String
        let sampleText: String
        let sampleTitle: String
        switch viewModel.captureTab {
        case .ocr:
            placeholder = locale == .idID ? "Tempel teks struk OCR..." : "Paste OCR receipt text..."
            sampleText = "KOPI KENANGAN\nKopi Susu 35.000\nPPN 11% 3.850\nGRAND TOTAL 38.850\nGoPay"
            sampleTitle = locale == .idID ? "Contoh Struk" : "Sample Receipt"
        case .voiceChat:
            placeholder = locale == .idID ? "cth. kopi 35rb pakai gopay" : "e.g. coffee 35rb via gopay"
            sampleText = "kopi 35rb pakai gopay"
            sampleTitle = locale == .idID ? "Contoh NLP" : "Sample NLP"
        case .shortcut:
            placeholder = locale == .idID ? "Tempel teks alert bank / e-wallet..." : "Paste bank / e-wallet alert..."
            sampleText = "BCA: Transaksi Debit Rp 125.000,00 di KOPI KENANGAN SENOPATI pada 29/12/2026 10:15."
            sampleTitle = locale == .idID ? "Contoh Alert BCA" : "Sample BCA Alert"
        case .manual:
            placeholder = ""
            sampleText = ""
            sampleTitle = ""
        }

        return VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            TextEditor(text: $captureInputText)
                .frame(minHeight: 72, maxHeight: 110)
                .padding(6)
                .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        .strokeBorder(colors.borderSubtle, lineWidth: 1)
                )
                .accessibilityLabel(placeholder)

            HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                Button {
                    captureInputText = sampleText
                    runLiveParser()
                } label: {
                    Text(sampleTitle)
                        .font(BudgelyTypography.caption.weight(.semibold))
                        .foregroundStyle(colors.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                        .background(
                            colors.surfaceElevated,
                            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        )
                }
                .buttonStyle(.plain)

                Button {
                    runLiveParser()
                } label: {
                    Text(locale == .idID ? "Analisis" : "Parse")
                        .font(BudgelyTypography.caption.weight(.bold))
                        .foregroundStyle(colors.brandAccentOnPrimary)
                        .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                        .background(
                            colors.brandAccent,
                            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }

            if let preview = viewModel.parsedPreviewDraft {
                let previewMoney = Money(amountMinor: preview.amountMinor, currency: preview.currency)
                VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs)) {
                    HStack {
                        Text(preview.merchant)
                            .font(BudgelyTypography.subheadline.weight(.semibold))
                            .foregroundStyle(colors.textPrimary)
                        Spacer()
                        Text(BudgelyMoneyFormatter.format(previewMoney, locale: locale))
                            .font(BudgelyTypography.rowAmount)
                            .foregroundStyle(
                                preview.intentKind == .transfer
                                    ? colors.semanticTransfer
                                    : (preview.intentKind == .income ? colors.semanticIncome : colors.textPrimary)
                            )
                    }
                    Text("\(preview.intentKind.rawValue.capitalized) • \(preview.confidenceBps / 100)%")
                        .font(BudgelyTypography.caption)
                        .foregroundStyle(preview.isLowConfidence ? colors.semanticCaution : colors.textSecondary)

                    Button {
                        viewModel.applyCapturedDraft(preview, accounts: accounts)
                        noteText = viewModel.note
                        viewModel.captureTab = .manual
                        #if canImport(UIKit)
                        BudgelyHaptics.success()
                        #endif
                        refreshRevision += 1
                    } label: {
                        Text(locale == .idID ? "Terapkan ke Form" : "Apply to Form")
                            .font(BudgelyTypography.caption.weight(.bold))
                            .foregroundStyle(colors.brandAccentOnPrimary)
                            .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                            .background(
                                colors.brandAccent,
                                in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
                .padding(CGFloat(BudgelySpacing.sm))
                .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous))
            }
        }
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
    }

    private func runLiveParser() {
        switch viewModel.captureTab {
        case .ocr:
            _ = viewModel.parseReceiptText(captureInputText, accounts: accounts)
        case .voiceChat:
            _ = viewModel.parseNLPText(captureInputText, accounts: accounts)
        case .shortcut:
            _ = viewModel.parseShortcutAlert(captureInputText, accounts: accounts)
        case .manual:
            break
        }
        refreshRevision += 1
    }

    private var amountPreviewCard: some View {
        VStack(spacing: 4) {
            Text(locale == .idID ? "Nominal" : "Amount")
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
            NumberTickerView(
                money: viewModel.amountMoney,
                fontStyle: .largeTitle,
                fontWeight: .bold,
                foregroundColor: colors.textPrimary,
                accessibilityLabel: locale == .idID ? "Nominal transaksi" : "Transaction amount"
            )
        }
        .frame(maxWidth: .infinity)
        .budgelyCardStyle(.standard)
    }

    private var accountPickersCard: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            accountPickerRow(
                label: viewModel.mode == .income
                    ? (locale == .idID ? "Ke Akun" : "To Account")
                    : (locale == .idID ? "Dari Akun" : "From Account"),
                options: sourceAccounts,
                selectedID: Binding(
                    get: { viewModel.sourceAccountID },
                    set: { newValue in
                        viewModel.sourceAccountID = newValue
                        if viewModel.mode == .transfer && viewModel.destinationAccountID == newValue {
                            viewModel.destinationAccountID = destinationAccounts.first?.id
                        }
                        refreshRevision += 1
                    }
                )
            )

            if viewModel.mode == .transfer {
                accountPickerRow(
                    label: locale == .idID ? "Ke Akun Tujuan" : "Destination Account",
                    options: destinationAccounts,
                    selectedID: Binding(
                        get: { viewModel.destinationAccountID },
                        set: { newValue in
                            viewModel.destinationAccountID = newValue
                            refreshRevision += 1
                        }
                    )
                )

                TextField(
                    locale == .idID
                        ? "Biaya admin opsional (\(viewModel.currency.code))"
                        : "Optional admin fee (\(viewModel.currency.code))",
                    text: $feeText
                )
                .textFieldStyle(.roundedBorder)
                .onChange(of: feeText) { _, newValue in
                    viewModel.adminFeeMinor = BudgelyMoneyFormatter.parseMinorUnits(
                        from: newValue,
                        currency: viewModel.currency
                    ) ?? 0
                    if viewModel.adminFeeMinor > 0 && viewModel.feeExpenseAccountID == nil {
                        viewModel.feeExpenseAccountID = feeExpenseAccounts.first(where: { $0.subtype == .transferFee })?.id
                            ?? feeExpenseAccounts.first?.id
                    }
                    refreshRevision += 1
                }

                if viewModel.adminFeeMinor > 0 {
                    accountPickerRow(
                        label: locale == .idID ? "Kategori Biaya Admin" : "Fee Expense Category",
                        options: feeExpenseAccounts,
                        selectedID: Binding(
                            get: { viewModel.feeExpenseAccountID },
                            set: { newValue in
                                viewModel.feeExpenseAccountID = newValue
                                refreshRevision += 1
                            }
                        )
                    )
                }
            } else {
                accountPickerRow(
                    label: viewModel.mode == .income
                        ? (locale == .idID ? "Kategori Pemasukan" : "Income Category")
                        : (locale == .idID ? "Kategori Pengeluaran" : "Expense Category"),
                    options: categoryAccounts,
                    selectedID: Binding(
                        get: { viewModel.categoryAccountID },
                        set: { newValue in
                            viewModel.categoryAccountID = newValue
                            refreshRevision += 1
                        }
                    )
                )
            }
        }
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
    }

    private func accountPickerRow(
        label: String,
        options: [AccountDTO],
        selectedID: Binding<UUID?>
    ) -> some View {
        HStack {
            Text(label)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(colors.textSecondary)
            Spacer()
            if options.isEmpty {
                Text(locale == .idID ? "Tidak ada akun" : "No accounts")
                    .font(BudgelyTypography.caption)
                    .foregroundStyle(colors.textSecondary)
            } else {
                Picker(label, selection: selectedID) {
                    Text(locale == .idID ? "Pilih..." : "Select...")
                        .tag(Optional<UUID>.none)
                    ForEach(options) { account in
                        Text(account.name)
                            .tag(Optional(account.id))
                    }
                }
                .labelsHidden()
                .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
            }
        }
    }

    private var numpadGrid: some View {
        let rows: [[String]] = [
            ["1", "2", "3"],
            ["4", "5", "6"],
            ["7", "8", "9"],
            ["00", "0", "del"],
        ]
        return VStack(spacing: CGFloat(BudgelySpacing.sm)) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                    ForEach(row, id: \.self) { key in
                        Button {
                            handleKey(key)
                        } label: {
                            Group {
                                if key == "del" {
                                    Image(systemName: "delete.left.fill")
                                } else {
                                    Text(key)
                                        .font(BudgelyTypography.numpadDigit)
                                }
                            }
                            .foregroundStyle(colors.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(
                                colors.surfaceCard,
                                in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                                    .strokeBorder(colors.borderSubtle, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(key == "del" ? (locale == .idID ? "Hapus digit terakhir" : "Delete last digit") : key)
                    }
                }
            }
        }
    }

    private var commitButton: some View {
        Button {
            commit()
        } label: {
            Text(locale == .idID ? "Catat Transaksi" : "Post Entry")
                .font(BudgelyTypography.headline)
                .foregroundStyle(colors.brandAccentOnPrimary)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(
                    colors.brandAccent,
                    in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.card), style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isCommitting)
    }

    private func syncDefaultSelections() {
        let validSourceIDs = Set(sourceAccounts.map(\.id))
        if let current = viewModel.sourceAccountID, !validSourceIDs.contains(current) {
            viewModel.sourceAccountID = sourceAccounts.first?.id
        } else if viewModel.sourceAccountID == nil {
            viewModel.sourceAccountID = sourceAccounts.first?.id
        }

        if viewModel.mode == .transfer {
            let validDestIDs = Set(destinationAccounts.map(\.id))
            if let current = viewModel.destinationAccountID, !validDestIDs.contains(current) {
                viewModel.destinationAccountID = destinationAccounts.first?.id
            } else if viewModel.destinationAccountID == nil {
                viewModel.destinationAccountID = destinationAccounts.first?.id
            }
        } else {
            let validCategoryIDs = Set(categoryAccounts.map(\.id))
            if let current = viewModel.categoryAccountID, !validCategoryIDs.contains(current) {
                viewModel.categoryAccountID = categoryAccounts.first?.id
            } else if viewModel.categoryAccountID == nil {
                viewModel.categoryAccountID = categoryAccounts.first?.id
            }
        }
    }

    private func handleKey(_ key: String) {
        #if canImport(UIKit)
        BudgelyHaptics.numpadTap()
        #endif
        switch key {
        case "del":
            viewModel.backspace()
        case "00":
            viewModel.appendDoubleZero()
        default:
            if let digit = Int(key) {
                viewModel.appendDigit(digit)
            }
        }
        refreshRevision += 1
    }

    private func commit() {
        Task {
            do {
                let posted = try await viewModel.commitTransaction(accounts: accounts)
                #if canImport(UIKit)
                BudgelyHaptics.success()
                #endif
                noteText = ""
                feeText = ""
                refreshRevision += 1
                onCommitted(posted)
            } catch {
                #if canImport(UIKit)
                BudgelyHaptics.error()
                #endif
                refreshRevision += 1
            }
        }
    }
}
#endif
