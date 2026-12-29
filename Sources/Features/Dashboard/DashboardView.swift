#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyDesignSystem
import BudgelyMotion3D
import BudgelyComponents

/// Tab 1 — Dashboard surface with net worth Number Ticker, hide-balance toggle,
/// account cards carousel, Virtual Card Vault trigger, savings progress, single Budi hero slot,
/// recent transactions, and sync status pill.
public struct DashboardView: View {
    public let viewModel: DashboardViewModel
    public let leaseManager: BudiViewportLeaseManager
    public let locale: BudgelyLocaleMode
    public let onOpenVirtualCardVault: () -> Void
    public let onSeeAllTransactions: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: DashboardViewModel,
        leaseManager: BudiViewportLeaseManager,
        locale: BudgelyLocaleMode = .idID,
        onOpenVirtualCardVault: @escaping () -> Void,
        onSeeAllTransactions: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.leaseManager = leaseManager
        self.locale = locale
        self.onOpenVirtualCardVault = onOpenVirtualCardVault
        self.onSeeAllTransactions = onSeeAllTransactions
    }

    private var mode: BudgelyColorSchemeMode {
        colorScheme == .dark ? .dark : .light
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.lg)) {
                    syncStatusPill
                    netWorthHeroCard
                    accountsCarouselSection
                    savingsSnapshotCard
                    recentTransactionsSection
                }
                .padding(CGFloat(BudgelySpacing.lg))
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle("Budgely")
        }
    }

    private var syncStatusPill: some View {
        let label: String
        let dotColor: Color
        switch viewModel.syncState {
        case .idle:
            label = locale == .idID ? "Tersinkron" : "Synced"
            dotColor = colors.semanticIncome
        case .syncing:
            label = locale == .idID ? "Menyinkronkan…" : "Syncing…"
            dotColor = colors.semanticTransfer
        case .queuedOffline(let count):
            label = locale == .idID ? "\(count) antre offline" : "\(count) queued offline"
            dotColor = colors.semanticCaution
        case .failed(let message):
            label = message
            dotColor = colors.semanticExpense
        }
        return HStack(spacing: CGFloat(BudgelySpacing.sm)) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
            Text(label)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(colors.textSecondary)
        }
        .padding(.horizontal, CGFloat(BudgelySpacing.md))
        .padding(.vertical, CGFloat(BudgelySpacing.xs) + 2)
        .background(colors.surfaceCard, in: Capsule())
        .overlay(Capsule().strokeBorder(colors.borderSubtle, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var netWorthHeroCard: some View {
        HStack(alignment: .center, spacing: CGFloat(BudgelySpacing.md)) {
            VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
                HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                    Text(locale == .idID ? "Total Saldo Bersih" : "Total Net Balance")
                        .font(BudgelyTypography.subheadline)
                        .foregroundStyle(colors.textSecondary)
                    Button {
                        viewModel.toggleBalanceVisibility()
                        refreshRevision += 1
                    } label: {
                        Image(systemName: viewModel.isBalanceHidden ? "eye.slash.fill" : "eye.fill")
                            .foregroundStyle(colors.textSecondary)
                            .budgelyMinTouchTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        viewModel.isBalanceHidden
                            ? (locale == .idID ? "Tampilkan saldo" : "Show balances")
                            : (locale == .idID ? "Sembunyikan saldo" : "Hide balances")
                    )
                }

                if viewModel.isBalanceHidden {
                    Text(BudgelyMoneyFormatter.maskedAmount(for: viewModel.baseCurrency, locale: locale))
                        .font(BudgelyTypography.heroBalance)
                        .foregroundStyle(colors.textPrimary)
                        .accessibilityValue(
                            BudgelyMoneyFormatter.voiceOverDescription(
                                for: viewModel.netWorthMoney,
                                locale: locale,
                                isHidden: true
                            )
                        )
                } else {
                    NumberTickerView(
                        money: viewModel.netWorthMoney,
                        fontStyle: .title,
                        fontWeight: .bold,
                        foregroundColor: colors.textPrimary,
                        accessibilityLabel: locale == .idID ? "Total Saldo Bersih" : "Total Net Balance"
                    )
                }
            }

            Spacer(minLength: 0)

            BudiMascotViewportView(
                state: viewModel.budiState,
                mode: mode,
                ownerID: "dashboard_hero",
                leaseManager: leaseManager,
                locale: locale
            )
            .scaleEffect(0.72)
            .frame(width: 108, height: 108)
        }
        .budgelyCardStyle(.hero)
    }

    private var accountsCarouselSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            HStack {
                Text(locale == .idID ? "Akun & Dompet" : "Accounts & Wallets")
                    .font(BudgelyTypography.headline)
                    .foregroundStyle(colors.textPrimary)
                Spacer()
                Button {
                    onOpenVirtualCardVault()
                } label: {
                    Text(
                        locale == .idID
                            ? "Kartu Virtual (\(viewModel.virtualCardCount))"
                            : "Virtual Cards (\(viewModel.virtualCardCount))"
                    )
                    .font(BudgelyTypography.caption.weight(.semibold))
                    .foregroundStyle(colors.brandAccent)
                    .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                }
                .buttonStyle(.plain)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: CGFloat(BudgelySpacing.md)) {
                    ForEach(viewModel.accountCards) { card in
                        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs)) {
                            Text(card.name)
                                .font(BudgelyTypography.caption.weight(.semibold))
                                .foregroundStyle(colors.textSecondary)
                            Text(
                                BudgelyMoneyFormatter.displayString(
                                    for: card.balance,
                                    locale: locale,
                                    isHidden: viewModel.isBalanceHidden
                                )
                            )
                            .font(BudgelyTypography.rowAmount)
                            .foregroundStyle(colors.textPrimary)
                        }
                        .frame(minWidth: 148, alignment: .leading)
                        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
                    }
                }
            }
        }
    }

    private var savingsSnapshotCard: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            HStack {
                Text(locale == .idID ? "Target Tabungan" : "Savings Targets")
                    .font(BudgelyTypography.headline)
                    .foregroundStyle(colors.textPrimary)
                Spacer()
                Text(
                    BudgelyMoneyFormatter.displayString(
                        for: Money(amountMinor: viewModel.savingsCurrentMinor, currency: viewModel.baseCurrency),
                        locale: locale,
                        isHidden: viewModel.isBalanceHidden
                    )
                )
                .font(BudgelyTypography.pillNumber)
                .foregroundStyle(colors.textSecondary)
            }

            BudgelyProgressBarView(
                ratio: viewModel.savingsGoalProgress,
                mode: mode,
                rowIndex: 0,
                label: locale == .idID ? "Progres tabungan" : "Savings progress"
            )
        }
        .budgelyCardStyle(.standard)
    }

    private var recentTransactionsSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            HStack {
                Text(locale == .idID ? "Transaksi Terbaru" : "Recent Transactions")
                    .font(BudgelyTypography.headline)
                    .foregroundStyle(colors.textPrimary)
                Spacer()
                Button {
                    onSeeAllTransactions()
                } label: {
                    Text(locale == .idID ? "Lihat Semua" : "See All")
                        .font(BudgelyTypography.caption.weight(.semibold))
                        .foregroundStyle(colors.brandAccent)
                        .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                }
                .buttonStyle(.plain)
            }

            if viewModel.recentRows.isEmpty {
                Text(locale == .idID ? "Belum ada transaksi yang tercatat." : "No transactions recorded yet.")
                    .font(BudgelyTypography.subheadline)
                    .foregroundStyle(colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .budgelyCardStyle(.standard)
            } else {
                VStack(spacing: CGFloat(BudgelySpacing.sm)) {
                    ForEach(viewModel.recentRows) { row in
                        let entry = row.entry
                        let amountColor = row.isTransfer
                            ? colors.semanticTransfer
                            : (entry.status == .reversed ? colors.textSecondary : colors.textPrimary)
                        HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                            Image(systemName: row.isTransfer ? "arrow.left.arrow.right.circle.fill" : "doc.text.fill")
                                .foregroundStyle(row.isTransfer ? colors.semanticTransfer : colors.brandSecondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.memo.isEmpty ? entry.source.rawValue.capitalized : entry.memo)
                                    .font(BudgelyTypography.subheadline.weight(.semibold))
                                    .foregroundStyle(colors.textPrimary)
                                    .strikethrough(entry.status == .reversed)
                                Text(
                                    row.isTransfer
                                        ? (locale == .idID ? "Transfer antar akun" : "Account transfer")
                                        : (entry.status == .reversed ? "Reversed" : entry.source.rawValue.capitalized)
                                )
                                .font(BudgelyTypography.caption)
                                .foregroundStyle(colors.textSecondary)
                            }
                            Spacer()
                            if let amount = row.primaryAmount {
                                Text(
                                    BudgelyMoneyFormatter.displayString(
                                        for: amount,
                                        locale: locale,
                                        isHidden: viewModel.isBalanceHidden
                                    )
                                )
                                .font(BudgelyTypography.rowAmount)
                                .foregroundStyle(amountColor)
                            }
                        }
                        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
                    }
                }
            }
        }
    }
}
#endif
