#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyWidgets
import BudgelyDesignSystem

/// Widget Gallery & Lock Screen Privacy Hub previewing all 5 WidgetKit families
/// (`systemSmall`, `systemMedium`, `systemLarge`, `accessoryCircular`, `accessoryRectangular`)
/// with static Budi mood glyphs (zero live 3D), Hybrid A/C contrast, and Quick-Add preset controls.
public struct WidgetGalleryHubView: View {
    public let viewModel: WidgetGalleryViewModel
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let monthlyBudgets: [BudgetRuleDTO]
    public let ledgerStore: LocalFirstLedgerStore?
    public let onLedgerChanged: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var presetTitles: [String] = []
    @State private var presetAmounts: [String] = []
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: WidgetGalleryViewModel,
        accounts: [AccountDTO] = [],
        entries: [PostedJournalEntry] = [],
        monthlyBudgets: [BudgetRuleDTO] = [],
        ledgerStore: LocalFirstLedgerStore? = nil,
        onLedgerChanged: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.accounts = accounts
        self.entries = entries
        self.monthlyBudgets = monthlyBudgets
        self.ledgerStore = ledgerStore
        self.onLedgerChanged = onLedgerChanged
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
                if let statusMessage = viewModel.statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(BudgelyTypography.caption.weight(.semibold))
                            .foregroundStyle(colors.semanticIncome)
                    }
                }
                if let errorMessage = viewModel.errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(BudgelyTypography.caption.weight(.semibold))
                            .foregroundStyle(colors.semanticExpense)
                    }
                }

                privacyAndQueueSection
                previewsSection
                presetsSection
            }
            .budgelyInsetGroupedListStyle()
            .scrollContentBackground(.hidden)
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Galeri Widget" : "Widget Gallery")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        dismiss()
                    }
                    .budgelyMinTouchTarget()
                }
            }
            .onAppear {
                syncPresetEditors()
                viewModel.onStateChanged = {
                    refreshRevision = viewModel.stateVersion
                }
            }
            .task {
                await viewModel.loadState()
                refreshRevision = viewModel.stateVersion
            }
            .onDisappear {
                viewModel.onStateChanged = nil
            }
        }
    }

    private var privacyAndQueueSection: some View {
        Section(locale == .idID ? "Privasi & Antrean Widget" : "Privacy & Widget Queue") {
            Toggle(
                locale == .idID
                    ? "Sembunyikan Nominal di Lock Screen"
                    : "Hide Balances on Lock Screen",
                isOn: Binding(
                    get: { viewModel.hideBalancesOnLockScreen },
                    set: { _ in
                        Task {
                            try? await viewModel.toggleLockScreenPrivacy(
                                accounts: accounts,
                                entries: entries,
                                monthlyBudgets: monthlyBudgets
                            )
                            refreshRevision = viewModel.stateVersion
                        }
                    }
                )
            )

            HStack {
                Text(locale == .idID ? "Antrean Quick-Log" : "Queued Quick-Logs")
                Spacer()
                Text("\(viewModel.queuedQuickLogCount)")
                    .font(BudgelyTypography.pillNumber)
                    .foregroundStyle(viewModel.queuedQuickLogCount > 0 ? colors.semanticCaution : colors.textSecondary)
            }

            Button {
                Task {
                    _ = try? await viewModel.refreshSnapshot(
                        accounts: accounts,
                        entries: entries,
                        monthlyBudgets: monthlyBudgets
                    )
                    refreshRevision = viewModel.stateVersion
                }
            } label: {
                Text(locale == .idID ? "Segarkan Snapshot Widget" : "Refresh Widget Snapshot")
                    .font(BudgelyTypography.subheadline.weight(.bold))
                    .foregroundStyle(colors.brandAccentOnPrimary)
                    .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                    .background(
                        colors.brandAccent,
                        in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                    )
            }
            .buttonStyle(.plain)

            if let ledgerStore {
                Button {
                    Task {
                        _ = try? await viewModel.drainQueuedQuickLogs(
                            accounts: accounts,
                            monthlyBudgets: monthlyBudgets,
                            into: ledgerStore
                        )
                        onLedgerChanged()
                        refreshRevision = viewModel.stateVersion
                    }
                } label: {
                    Text(locale == .idID ? "Proses Antrean ke Buku Besar" : "Process Queue to Ledger")
                        .font(BudgelyTypography.caption.weight(.semibold))
                        .foregroundStyle(colors.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                        .background(
                            colors.surfaceElevated,
                            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var previewsSection: some View {
        Section(locale == .idID ? "Pratinjau 5 Keluarga Widget" : "5 Widget Family Previews") {
            let netWorthText: String = {
                if let snapshot = viewModel.latestSnapshot {
                    return WidgetSnapshotBuilder.formattedNetWorth(for: snapshot, isLockScreen: false)
                }
                return BudgelyMoneyFormatter.maskedAmount(for: viewModel.currency, locale: locale)
            }()
            let lockScreenText: String = {
                if let snapshot = viewModel.latestSnapshot {
                    return WidgetSnapshotBuilder.formattedNetWorth(for: snapshot, isLockScreen: true)
                }
                return BudgelyMoneyFormatter.maskedAmount(for: viewModel.currency, locale: locale)
            }()
            let moodSymbol = staticMoodSymbol(viewModel.latestSnapshot?.budiMoodState ?? .neutral)

            // 1. systemSmall
            widgetPreviewCard(title: "Home Small (systemSmall)") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(locale == .idID ? "Saldo Bersih" : "Net Balance")
                            .font(BudgelyTypography.caption)
                            .foregroundStyle(colors.textSecondary)
                        Text(netWorthText)
                            .font(BudgelyTypography.rowAmount)
                            .foregroundStyle(colors.textPrimary)
                    }
                    Spacer()
                    Image(systemName: moodSymbol)
                        .font(.title2)
                        .foregroundStyle(colors.brandAccent)
                        .accessibilityHidden(true)
                }
            }

            // 2. systemMedium
            widgetPreviewCard(title: "Home Medium (systemMedium)") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(netWorthText)
                        .font(BudgelyTypography.rowAmount)
                        .foregroundStyle(colors.textPrimary)
                    HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                        ForEach((viewModel.latestSnapshot?.topAccounts ?? []).prefix(3)) { acct in
                            Text(acct.name)
                                .font(BudgelyTypography.caption)
                                .foregroundStyle(colors.textSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(colors.surfaceElevated, in: Capsule())
                        }
                    }
                }
            }

            // 3. systemLarge
            widgetPreviewCard(title: "Home Large (systemLarge)") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(netWorthText)
                            .font(BudgelyTypography.rowAmount)
                            .foregroundStyle(colors.textPrimary)
                        Spacer()
                        Image(systemName: moodSymbol)
                            .foregroundStyle(colors.brandAccent)
                    }
                    HStack(spacing: CGFloat(BudgelySpacing.xs)) {
                        ForEach(viewModel.presets.prefix(3)) { preset in
                            Text("+ \(preset.title)")
                                .font(BudgelyTypography.caption.weight(.semibold))
                                .foregroundStyle(colors.brandAccentOnPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(colors.brandAccent, in: Capsule())
                        }
                    }
                }
            }

            // 4. accessoryCircular
            widgetPreviewCard(title: "Lock Screen Circular (accessoryCircular)") {
                HStack(spacing: CGFloat(BudgelySpacing.md)) {
                    ZStack {
                        Circle()
                            .strokeBorder(colors.brandAccent, lineWidth: 3)
                            .frame(width: 44, height: 44)
                        Image(systemName: moodSymbol)
                            .font(.caption)
                            .foregroundStyle(colors.textPrimary)
                    }
                    Text(locale == .idID ? "Status anggaran ringkas" : "Compact budget ring")
                        .font(BudgelyTypography.caption)
                        .foregroundStyle(colors.textSecondary)
                }
            }

            // 5. accessoryRectangular
            widgetPreviewCard(title: "Lock Screen Rectangular (accessoryRectangular)") {
                VStack(alignment: .leading, spacing: 2) {
                    Text(locale == .idID ? "Arus Kas Hari Ini" : "Today's Cashflow")
                        .font(BudgelyTypography.caption.weight(.semibold))
                        .foregroundStyle(colors.textSecondary)
                    Text(lockScreenText)
                        .font(BudgelyTypography.rowAmount)
                        .foregroundStyle(colors.textPrimary)
                }
            }
        }
    }

    private func widgetPreviewCard<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs)) {
            Text(title)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(colors.textSecondary)
            content()
        }
        .padding(.vertical, 4)
    }

    private var presetsSection: some View {
        Section(locale == .idID ? "Preset Quick-Add Interaktif (Maks. 3)" : "Interactive Quick-Add Presets (Max 3)") {
            ForEach(Array(viewModel.presets.prefix(3).enumerated()), id: \.element.id) { index, preset in
                VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs)) {
                    if presetTitles.indices.contains(index) && presetAmounts.indices.contains(index) {
                        TextField(locale == .idID ? "Nama preset" : "Preset title", text: $presetTitles[index])
                        TextField(
                            locale == .idID ? "Nominal (\(preset.currency.code))" : "Amount (\(preset.currency.code))",
                            text: $presetAmounts[index]
                        )
                        HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                            Button {
                                _ = viewModel.updatePreset(
                                    at: index,
                                    title: presetTitles[index],
                                    amountInput: presetAmounts[index],
                                    currency: preset.currency
                                )
                                refreshRevision = viewModel.stateVersion
                            } label: {
                                Text(locale == .idID ? "Simpan" : "Save")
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
                                Task {
                                    _ = try? await viewModel.queuePreset(preset)
                                    refreshRevision = viewModel.stateVersion
                                }
                            } label: {
                                Text(locale == .idID ? "Uji Antre" : "Queue Tap")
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
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func syncPresetEditors() {
        presetTitles = viewModel.presets.prefix(3).map(\.title)
        presetAmounts = viewModel.presets.prefix(3).map {
            BudgelyMoneyFormatter.format(amountMinor: $0.amountMinor, currency: $0.currency, locale: locale)
        }
    }

    private func staticMoodSymbol(_ mood: BudiMascotState) -> String {
        switch mood {
        case .thriving: return "leaf.fill"
        case .cautious: return "exclamationmark.triangle.fill"
        case .celebrate: return "trophy.fill"
        case .analyst: return "chart.line.uptrend.xyaxis"
        case .vaultGuard: return "lock.shield.fill"
        case .searchCoin: return "magnifyingglass.circle.fill"
        case .wave: return "hand.wave.fill"
        case .neutral: return "face.smiling.fill"
        }
    }
}
#endif
