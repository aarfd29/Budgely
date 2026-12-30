#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyDesignSystem
import BudgelyComponents

/// Center Action — Concept-parity Quick Add Modal detent sheet featuring:
/// - Clean `"Tambah Transaksi"` header + segmented `Pengeluaran | Pemasukan | Transfer`
/// - Spacious centered large `NumberTickerView` hero readout (`Rp 125.000`)
/// - Horizontal emoji category pills mapped to real ledger accounts
/// - Compact `Manual | OCR | Suara | Pintasan` capture tabs + account/fee pickers
/// - Rounded 3×4 tactile numeric keypad (white keys Light / `#2C2C2E` Dark)
/// - Full-width `Simpan Transaksi` CTA (`brandAccent` + `brandAccentOnPrimary`)
public struct QuickAddSheetView: View {
    public let viewModel: QuickAddViewModel
    public let accounts: [AccountDTO]
    public let locale: BudgelyLocaleMode
    public let onCommitted: (PostedJournalEntry) -> Void
    public let onDismiss: () -> Void
    public let dataRevision: Int

    @Environment(\.colorScheme) private var colorScheme
    @State private var noteText: String = ""
    @State private var feeText: String = ""
    @State private var captureInputText: String = ""
    @State private var showAccountDetails: Bool = false
    @State private var selectedDetent: PresentationDetent = .large
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: QuickAddViewModel,
        accounts: [AccountDTO],
        locale: BudgelyLocaleMode = .idID,
        onCommitted: @escaping (PostedJournalEntry) -> Void,
        onDismiss: @escaping () -> Void,
        dataRevision: Int = 0
    ) {
        self.viewModel = viewModel
        self.accounts = accounts
        self.locale = locale
        self.onCommitted = onCommitted
        self.onDismiss = onDismiss
        self.dataRevision = dataRevision
    }

    private var isDark: Bool {
        colorScheme == .dark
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
        let _ = (refreshRevision, dataRevision)
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: CGFloat(BudgelySpacing.md)) {
                    modeSegmentedControl
                    heroAmountDisplay
                    if viewModel.mode != .transfer && !categoryAccounts.isEmpty {
                        emojiCategoryPills
                    }
                    captureTabRow
                    if viewModel.captureTab != .manual {
                        liveCaptureInputCard
                    }
                    compactAccountBar
                    if showAccountDetails || viewModel.mode == .transfer {
                        accountPickersCard
                    }
                    TextField(locale == .idID ? "Catatan (opsional)" : "Note (optional)", text: $noteText)
                        .font(BudgelyTypography.subheadline)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            colors.surfaceCard,
                            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                                .strokeBorder(colors.borderSubtle, lineWidth: 1)
                        )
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
                .padding(.horizontal, CGFloat(BudgelySpacing.lg))
                .padding(.top, CGFloat(BudgelySpacing.xs))
                .padding(.bottom, CGFloat(BudgelySpacing.lg))
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Tambah Transaksi" : "Add Transaction")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        onDismiss()
                    }
                    .budgelyMinTouchTarget()
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $selectedDetent)
        .presentationDragIndicator(.visible)
        .onAppear {
            noteText = viewModel.note
            feeText = viewModel.adminFeeMinor > 0 ? "\(viewModel.adminFeeMinor)" : ""
            syncDefaultSelections()
        }
    }

    // MARK: - Segmented Mode Control

    private var modeSegmentedControl: some View {
        HStack(spacing: 4) {
            modeButton(title: locale == .idID ? "Pengeluaran" : "Expense", target: .expense)
            modeButton(title: locale == .idID ? "Pemasukan" : "Income", target: .income)
            modeButton(title: "Transfer", target: .transfer)
        }
        .padding(4)
        .background(
            isDark ? colors.surfaceCard : Color(budgelyHex: 0xE5E5EA),
            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
        )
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
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(
                    isActive ? colors.brandAccent : Color.clear,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
        .contentShape(Rectangle())
    }

    // MARK: - Centered Hero Amount Display

    private var heroAmountDisplay: some View {
        VStack(spacing: 4) {
            NumberTickerView(
                money: viewModel.amountMoney,
                fontStyle: .largeTitle,
                fontWeight: .bold,
                foregroundColor: isDark ? colors.brandAccent : colors.textPrimary,
                accessibilityLabel: locale == .idID ? "Nominal transaksi" : "Transaction amount"
            )
            .minimumScaleFactor(0.65)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, CGFloat(BudgelySpacing.md))
    }

    // MARK: - Horizontal Emoji Category Pills

    private var emojiCategoryPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                ForEach(categoryAccounts) { account in
                    let isSelected = viewModel.categoryAccountID == account.id
                    Button {
                        viewModel.categoryAccountID = account.id
                        #if canImport(UIKit)
                        BudgelyHaptics.numpadTap()
                        #endif
                        refreshRevision += 1
                    } label: {
                        HStack(spacing: 6) {
                            Text(emojiForCategory(account))
                            Text(account.name)
                                .font(BudgelyTypography.caption.weight(.semibold))
                        }
                        .foregroundStyle(isSelected ? colors.brandAccentOnPrimary : colors.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                        .background(
                            isSelected ? colors.brandAccent : colors.surfaceCard,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(isSelected ? colors.brandAccent : colors.borderSubtle, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func emojiForCategory(_ account: AccountDTO) -> String {
        let lower = account.name.lowercased()
        if lower.contains("kopi") || lower.contains("coffee") { return "☕" }
        switch account.subtype {
        case .food: return "🍔"
        case .transport: return "🚕"
        case .shopping: return "🛍️"
        case .bills: return "🧾"
        case .entertainment: return "🎬"
        case .health: return "💊"
        case .transferFee: return "💸"
        case .salary: return "💼"
        case .bonus: return "🎁"
        case .investment: return "📈"
        case .refund: return "↩️"
        default: return account.type == .income ? "💰" : "📌"
        }
    }

    // MARK: - Capture Mode Pills

    private var captureTabRow: some View {
        HStack(spacing: CGFloat(BudgelySpacing.xs)) {
            capturePill(title: "Manual", tab: .manual)
            capturePill(title: "OCR", tab: .ocr)
            capturePill(title: locale == .idID ? "Suara" : "Voice", tab: .voiceChat)
            capturePill(title: locale == .idID ? "Pintasan" : "Shortcut", tab: .shortcut)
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
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(colors.surfaceCard, in: Capsule())
                .overlay(
                    Capsule().strokeBorder(isActive ? colors.brandAccent : colors.borderSubtle, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
        .contentShape(Rectangle())
    }

    private var compactAccountBar: some View {
        let srcName = sourceAccounts.first(where: { $0.id == viewModel.sourceAccountID })?.name ?? (locale == .idID ? "Pilih Akun" : "Select Account")
        return Button {
            showAccountDetails.toggle()
            refreshRevision += 1
        } label: {
            HStack {
                Image(systemName: "building.columns.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(colors.brandAccent)
                Text(locale == .idID ? "Akun: \(srcName)" : "Account: \(srcName)")
                    .font(BudgelyTypography.caption.weight(.semibold))
                    .foregroundStyle(colors.textPrimary)
                Spacer()
                Image(systemName: showAccountDetails ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(colors.textSecondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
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

    // MARK: - 3x4 Tactile Rounded Keypad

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
                                        .font(.title3.weight(.medium))
                                } else {
                                    Text(key)
                                        .font(BudgelyTypography.numpadDigit)
                                }
                            }
                            .foregroundStyle(colors.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(
                                isDark ? colors.surfaceElevated : Color.white,
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .shadow(color: Color.black.opacity(isDark ? 0.25 : 0.05), radius: 3, y: 1)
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
            Text(locale == .idID ? "Simpan Transaksi" : "Save Transaction")
                .font(BudgelyTypography.headline)
                .foregroundStyle(colors.brandAccentOnPrimary)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(
                    colors.brandAccent,
                    in: RoundedRectangle(cornerRadius: CGFloat(BudgelyErgonomics.cardRadius), style: .continuous)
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
