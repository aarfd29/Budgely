#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyDesignSystem
import BudgelyMotion3D
import BudgelyCharts

/// Tab 3 — Analytics surface with period selector, Income/Expense/Net summary cards,
/// InteractiveDonutChartView, CashflowBarChartView, Financial Health Score, and Budi analyst hero.
public struct AnalyticsView: View {
    public let viewModel: AnalyticsViewModel
    public let leaseManager: BudiViewportLeaseManager
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let locale: BudgelyLocaleMode
    public let isBalanceHidden: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedSliceID: UUID?
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: AnalyticsViewModel,
        leaseManager: BudiViewportLeaseManager,
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        locale: BudgelyLocaleMode = .idID,
        isBalanceHidden: Bool = false
    ) {
        self.viewModel = viewModel
        self.leaseManager = leaseManager
        self.accounts = accounts
        self.entries = entries
        self.locale = locale
        self.isBalanceHidden = isBalanceHidden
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
                    periodPicker
                    summaryGrid
                    donutSection
                    barChartSection
                    healthScoreCard
                }
                .padding(CGFloat(BudgelySpacing.lg))
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Analitik" : "Analytics")
        }
        .onAppear {
            selectedSliceID = viewModel.selectedSliceID
        }
    }

    private var periodPicker: some View {
        HStack(spacing: CGFloat(BudgelySpacing.xs)) {
            periodButton(title: locale == .idID ? "Minggu" : "Week", target: .week)
            periodButton(title: locale == .idID ? "Bulan" : "Month", target: .month)
            periodButton(title: locale == .idID ? "Tahun" : "Year", target: .year)
        }
        .padding(4)
        .background(colors.surfaceCard, in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous))
    }

    private func periodButton(title: String, target: AnalyticsPeriod) -> some View {
        let isActive = viewModel.period == target
        return Button {
            viewModel.setPeriod(target)
            viewModel.refresh(accounts: accounts, entries: entries)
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

    private var summaryGrid: some View {
        HStack(spacing: CGFloat(BudgelySpacing.sm)) {
            summaryCard(
                title: locale == .idID ? "Pemasukan" : "Income",
                amountMinor: viewModel.incomeTotalMinor,
                accent: colors.semanticIncome
            )
            summaryCard(
                title: locale == .idID ? "Pengeluaran" : "Expense",
                amountMinor: viewModel.expenseTotalMinor,
                accent: colors.semanticExpense
            )
            summaryCard(
                title: locale == .idID ? "Bersih" : "Net",
                amountMinor: viewModel.netTotalMinor,
                accent: viewModel.netTotalMinor > 0
                    ? colors.semanticIncome
                    : (viewModel.netTotalMinor < 0 ? colors.semanticExpense : colors.textPrimary)
            )
        }
    }

    private func summaryCard(title: String, amountMinor: Int64, accent: Color) -> some View {
        let money = Money(amountMinor: amountMinor, currency: viewModel.currency)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
            Text(BudgelyMoneyFormatter.displayString(for: money, locale: locale, isHidden: isBalanceHidden))
                .font(BudgelyTypography.pillNumber)
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
    }

    private var donutSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            Text(locale == .idID ? "Pengeluaran per Kategori" : "Spending by Category")
                .font(BudgelyTypography.headline)
                .foregroundStyle(colors.textPrimary)

            #if canImport(Charts)
            InteractiveDonutChartView(
                slices: viewModel.categorySlices,
                mode: mode,
                selectedSliceID: $selectedSliceID
            )
            .onChange(of: selectedSliceID) { _, newValue in
                viewModel.selectedSliceID = newValue
            }
            #else
            Text(locale == .idID ? "Grafik donat tersedia di iOS/macOS." : "Donut chart available on iOS/macOS.")
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
            #endif
        }
        .budgelyCardStyle(.standard)
    }

    private var barChartSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            Text(locale == .idID ? "Arus Kas Bulanan" : "Monthly Cashflow")
                .font(BudgelyTypography.headline)
                .foregroundStyle(colors.textPrimary)

            #if canImport(Charts)
            CashflowBarChartView(points: viewModel.cashflowPoints, mode: mode)
            #else
            Text(locale == .idID ? "Grafik batang tersedia di iOS/macOS." : "Bar chart available on iOS/macOS.")
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
            #endif
        }
        .budgelyCardStyle(.standard)
    }

    private var healthScoreCard: some View {
        HStack(spacing: CGFloat(BudgelySpacing.md)) {
            BudiMascotViewportView(
                state: viewModel.budiState,
                mode: mode,
                ownerID: "analytics_analyst",
                leaseManager: leaseManager,
                locale: locale
            )
            .scaleEffect(0.72)
            .frame(width: 108, height: 108)

            VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs)) {
                Text(locale == .idID ? "Skor Kesehatan Finansial" : "Financial Health Score")
                    .font(BudgelyTypography.headline)
                    .foregroundStyle(colors.textPrimary)
                Text("\(viewModel.healthReport?.overallScore ?? 0) / 100")
                    .font(BudgelyTypography.cardBalance)
                    .foregroundStyle(colors.brandAccent)
                Text(
                    locale == .idID
                        ? "Transfer antar akun tidak dihitung sebagai pengeluaran."
                        : "Inter-account transfers are excluded from expenses."
                )
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .budgelyCardStyle(.hero)
    }
}
#endif
