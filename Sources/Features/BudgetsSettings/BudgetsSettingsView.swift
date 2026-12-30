#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyPersistence
import BudgelyDesignSystem
import BudgelyComponents

/// Tab 4 — Budgets & Settings surface featuring color-shifting progress bars,
/// savings goals, recurring bills, Sync/Import/Shortcuts/Collab/Export/Widgets hub rows,
/// and appearance/privacy/locale controls.
public struct BudgetsSettingsView: View {
    public let viewModel: BudgetsSettingsViewModel
    public let stagingViewModel: StagingQueueViewModel?
    public let splitBillViewModel: SplitBillCollabViewModel?
    public let exportCenterViewModel: ExportCenterViewModel?
    public let widgetGalleryViewModel: WidgetGalleryViewModel?
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let ledgerStore: LocalFirstLedgerStore?
    public let onOpenVirtualCardVault: () -> Void
    public let onLedgerChanged: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isShortcutsHubPresented: Bool = false
    @State private var isSplitBillHubPresented: Bool = false
    @State private var isExportHubPresented: Bool = false
    @State private var isWidgetGalleryPresented: Bool = false
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: BudgetsSettingsViewModel,
        stagingViewModel: StagingQueueViewModel? = nil,
        splitBillViewModel: SplitBillCollabViewModel? = nil,
        exportCenterViewModel: ExportCenterViewModel? = nil,
        widgetGalleryViewModel: WidgetGalleryViewModel? = nil,
        accounts: [AccountDTO] = [],
        entries: [PostedJournalEntry] = [],
        ledgerStore: LocalFirstLedgerStore? = nil,
        onOpenVirtualCardVault: @escaping () -> Void = {},
        onLedgerChanged: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.stagingViewModel = stagingViewModel
        self.splitBillViewModel = splitBillViewModel
        self.exportCenterViewModel = exportCenterViewModel
        self.widgetGalleryViewModel = widgetGalleryViewModel
        self.accounts = accounts
        self.entries = entries
        self.ledgerStore = ledgerStore
        self.onOpenVirtualCardVault = onOpenVirtualCardVault
        self.onLedgerChanged = onLedgerChanged
    }

    private var mode: BudgelyColorSchemeMode {
        colorScheme == .dark ? .dark : .light
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    private var locale: BudgelyLocaleMode {
        viewModel.localeMode
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            List {
                Section(locale == .idID ? "Anggaran Aktif" : "Active Budgets") {
                    if viewModel.budgetRows.isEmpty {
                        Text(locale == .idID ? "Belum ada anggaran." : "No budgets set yet.")
                            .font(BudgelyTypography.subheadline)
                            .foregroundStyle(colors.textSecondary)
                    } else {
                        ForEach(Array(viewModel.budgetRows.enumerated()), id: \.element.id) { index, row in
                            VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
                                HStack {
                                    Text(row.categoryName)
                                        .font(BudgelyTypography.headline)
                                        .foregroundStyle(colors.textPrimary)
                                    Spacer()
                                    Text(
                                        BudgelyMoneyFormatter.displayString(
                                            for: Money(amountMinor: row.utilization.remainingMinor, currency: row.utilization.currency),
                                            locale: locale,
                                            isHidden: viewModel.isBalanceHidden
                                        )
                                    )
                                    .font(BudgelyTypography.pillNumber)
                                    .foregroundStyle(statusColor(for: row.utilization.status))
                                }

                                BudgelyProgressBarView(
                                    ratio: row.utilization.usageRatio,
                                    mode: mode,
                                    rowIndex: index,
                                    label: row.categoryName
                                )
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                if !viewModel.savingsGoals.isEmpty {
                    Section(locale == .idID ? "Target Tabungan" : "Savings Targets") {
                        ForEach(Array(viewModel.savingsGoals.enumerated()), id: \.element.id) { index, goal in
                            VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs)) {
                                Text(goal.title)
                                    .font(BudgelyTypography.subheadline.weight(.semibold))
                                    .foregroundStyle(colors.textPrimary)
                                BudgelyProgressBarView(
                                    ratio: goal.progressRatio,
                                    mode: mode,
                                    rowIndex: index,
                                    label: goal.title
                                )
                            }
                        }
                    }
                }

                if !viewModel.recurringBills.isEmpty {
                    Section(locale == .idID ? "Pengingat Tagihan" : "Bill Reminders") {
                        ForEach(viewModel.recurringBills) { bill in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(bill.title)
                                        .font(BudgelyTypography.subheadline.weight(.semibold))
                                    Text(locale == .idID ? "Jatuh tempo tgl \(bill.dueDayOfMonth)" : "Due day \(bill.dueDayOfMonth)")
                                        .font(BudgelyTypography.caption)
                                        .foregroundStyle(colors.textSecondary)
                                }
                                Spacer()
                                Text(BudgelyMoneyFormatter.displayString(for: bill.amount, locale: locale, isHidden: viewModel.isBalanceHidden))
                                    .font(BudgelyTypography.rowAmount)
                            }
                        }
                    }
                }

                Section(locale == .idID ? "Hub Fitur & Keamanan" : "Tools & Security") {
                    Button {
                        onOpenVirtualCardVault()
                    } label: {
                        Label(locale == .idID ? "Kartu Virtual" : "Virtual Cards", systemImage: "creditcard.fill")
                    }
                    Button {
                        isShortcutsHubPresented = true
                    } label: {
                        Label(locale == .idID ? "Sinkronisasi & Impor" : "Sync & Import", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button {
                        isShortcutsHubPresented = true
                    } label: {
                        Label(locale == .idID ? "Pintasan Apple Shortcuts" : "Apple Shortcuts", systemImage: "sparkles")
                    }
                    Button {
                        isSplitBillHubPresented = true
                    } label: {
                        Label(locale == .idID ? "Patungan & Utang-Piutang" : "Split Bill & Debts", systemImage: "person.2.fill")
                    }
                    Button {
                        isExportHubPresented = true
                    } label: {
                        Label(locale == .idID ? "Ekspor Data" : "Export Data", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        isWidgetGalleryPresented = true
                    } label: {
                        Label(locale == .idID ? "Galeri Widget" : "Widget Gallery", systemImage: "square.grid.2x2.fill")
                    }
                }

                Section(locale == .idID ? "Preferensi" : "Preferences") {
                    Toggle(
                        locale == .idID ? "Sembunyikan Saldo" : "Hide Balances",
                        isOn: Binding(
                            get: { viewModel.isBalanceHidden },
                            set: { _ in
                                viewModel.toggleBalanceHidden()
                                refreshRevision += 1
                            }
                        )
                    )
                    Toggle(
                        locale == .idID ? "Kunci Biometrik (Face ID)" : "Biometric Lock (Face ID)",
                        isOn: Binding(
                            get: { viewModel.biometricEnabled },
                            set: { _ in
                                viewModel.toggleBiometricEnabled()
                                refreshRevision += 1
                            }
                        )
                    )
                    HStack {
                        Text(locale == .idID ? "Tema" : "Theme")
                        Spacer()
                        Text(BudgelyTheme.displayName)
                            .font(BudgelyTypography.caption)
                            .foregroundStyle(colors.textSecondary)
                    }
                }
            }
            .budgelyInsetGroupedListStyle()
            .scrollContentBackground(.hidden)
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Anggaran" : "Budgets")
            .sheet(isPresented: $isShortcutsHubPresented) {
                if let stagingViewModel {
                    ShortcutsImportHubView(
                        stagingViewModel: stagingViewModel,
                        accounts: accounts,
                        existingEntries: entries,
                        locale: locale
                    )
                } else {
                    unavailableHubSheet(
                        title: locale == .idID ? "Pintasan & Impor" : "Shortcuts & Import",
                        message: locale == .idID
                            ? "Modul Antrean Review belum dikonfigurasi pada sesi ini."
                            : "Review Queue module is not configured in this session.",
                        onClose: { isShortcutsHubPresented = false }
                    )
                }
            }
            .sheet(isPresented: $isSplitBillHubPresented) {
                if let splitBillViewModel {
                    SplitBillCollabHubView(
                        viewModel: splitBillViewModel,
                        accounts: accounts,
                        entries: entries,
                        store: ledgerStore,
                        locale: locale,
                        onLedgerChanged: onLedgerChanged
                    )
                } else {
                    unavailableHubSheet(
                        title: locale == .idID ? "Patungan & Utang" : "Split Bill & Debts",
                        message: locale == .idID
                            ? "Modul Split Bill belum dikonfigurasi pada sesi ini."
                            : "Split Bill module is not configured in this session.",
                        onClose: { isSplitBillHubPresented = false }
                    )
                }
            }
            .sheet(isPresented: $isExportHubPresented) {
                if let exportCenterViewModel {
                    ExportCenterHubView(
                        viewModel: exportCenterViewModel,
                        accounts: accounts,
                        entries: entries,
                        budgets: viewModel.budgetRows.map(\.rule),
                        splitGroups: splitBillViewModel?.groups ?? []
                    )
                } else {
                    unavailableHubSheet(
                        title: locale == .idID ? "Ekspor & Cadangan" : "Export & Backup",
                        message: locale == .idID
                            ? "Modul Ekspor Data belum dikonfigurasi pada sesi ini."
                            : "Export Data module is not configured in this session.",
                        onClose: { isExportHubPresented = false }
                    )
                }
            }
            .sheet(isPresented: $isWidgetGalleryPresented) {
                if let widgetGalleryViewModel {
                    WidgetGalleryHubView(
                        viewModel: widgetGalleryViewModel,
                        accounts: accounts,
                        entries: entries,
                        monthlyBudgets: viewModel.budgetRows.map(\.rule),
                        ledgerStore: ledgerStore,
                        onLedgerChanged: onLedgerChanged
                    )
                } else {
                    unavailableHubSheet(
                        title: locale == .idID ? "Galeri Widget" : "Widget Gallery",
                        message: locale == .idID
                            ? "Modul Galeri Widget belum dikonfigurasi pada sesi ini."
                            : "Widget Gallery module is not configured in this session.",
                        onClose: { isWidgetGalleryPresented = false }
                    )
                }
            }
        }
    }

    private func unavailableHubSheet(title: String, message: String, onClose: @escaping () -> Void) -> some View {
        NavigationStack {
            VStack(spacing: CGFloat(BudgelySpacing.md)) {
                Image(systemName: "info.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(colors.textSecondary)
                Text(message)
                    .font(BudgelyTypography.subheadline)
                    .foregroundStyle(colors.textSecondary)
                    .multilineTextAlignment(.center)
                Button(action: onClose) {
                    Text(locale == .idID ? "Tutup" : "Close")
                        .font(BudgelyTypography.headline)
                        .foregroundStyle(colors.brandAccentOnPrimary)
                        .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                        .background(
                            colors.brandAccent,
                            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(CGFloat(BudgelySpacing.xl))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close", action: onClose)
                        .budgelyMinTouchTarget()
                }
            }
        }
    }

    private func statusColor(for status: BudgetStatus) -> Color {
        switch status {
        case .healthy: return colors.semanticIncome
        case .caution: return colors.semanticCaution
        case .danger, .exceeded: return colors.semanticExpense
        }
    }
}
#endif
