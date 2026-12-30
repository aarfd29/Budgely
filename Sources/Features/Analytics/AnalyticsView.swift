#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyDesignSystem
import BudgelyMotion3D
import BudgelyCharts

/// Tab 3 — Concept-parity Analytics surface featuring:
/// - Centered `"Analisis Keuangan"` inline header + crisp segmented `Minggu | Bulan | Tahun` pill
/// - Summary metric pills (Pemasukan, Pengeluaran, Bersih)
/// - Donut Breakdown Card (`Swift Charts`) with horizontal dot legend
/// - `Arus Kas` Bar Chart Card
/// - `Skor Kesehatan Keuangan` Card with circular progress ring gauge (`84/100`, `"Sangat Sehat"`)
public struct AnalyticsView: View {
    public let viewModel: AnalyticsViewModel
    public let leaseManager: BudiViewportLeaseManager
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let locale: BudgelyLocaleMode
    public let isBalanceHidden: Bool
    public let dataRevision: Int

    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedSliceID: UUID?
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: AnalyticsViewModel,
        leaseManager: BudiViewportLeaseManager,
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        locale: BudgelyLocaleMode = .idID,
        isBalanceHidden: Bool = false,
        dataRevision: Int = 0
    ) {
        self.viewModel = viewModel
        self.leaseManager = leaseManager
        self.accounts = accounts
        self.entries = entries
        self.locale = locale
        self.isBalanceHidden = isBalanceHidden
        self.dataRevision = dataRevision
    }

    private var mode: BudgelyColorSchemeMode {
        colorScheme == .dark ? BudgelyColorSchemeMode.dark : BudgelyColorSchemeMode.light
    }

    private var isDark: Bool {
        mode == BudgelyColorSchemeMode.dark
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    public var body: some View {
        let _ = (refreshRevision, dataRevision)
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.lg)) {
                    periodPicker
                    summaryGrid
                    donutSection
                    barChartSection
                    healthScoreCard
                }
                .padding(.horizontal, CGFloat(BudgelySpacing.lg))
                .padding(.top, CGFloat(BudgelySpacing.sm))
                .padding(.bottom, CGFloat(BudgelySpacing.xxl))
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Analisis Keuangan" : "Financial Analysis")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .onAppear {
            selectedSliceID = viewModel.selectedSliceID
        }
    }

    private var periodPicker: some View {
        HStack(spacing: 4) {
            periodButton(title: locale == .idID ? "Minggu" : "Week", target: .week)
            periodButton(title: locale == .idID ? "Bulan" : "Month", target: .month)
            periodButton(title: locale == .idID ? "Tahun" : "Year", target: .year)
        }
        .padding(4)
        .background(
            isDark ? colors.surfaceCard : Color(budgelyHex: 0xE5E5EA),
            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
        )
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
                .foregroundStyle(
                    isActive
                        ? (isDark ? colors.brandAccentOnPrimary : colors.textPrimary)
                        : colors.textSecondary
                )
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(
                    isActive
                        ? (isDark ? colors.brandAccent : Color.white)
                        : Color.clear,
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
                .shadow(color: Color.black.opacity(isActive && !isDark ? 0.08 : 0), radius: 4, y: 1)
        }
        .buttonStyle(.plain)
        .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
        .contentShape(Rectangle())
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
                .minimumScaleFactor(0.70)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
    }

    private var donutSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.md)) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(locale == .idID ? "Rincian Pengeluaran" : "Spending Breakdown")
                        .font(BudgelyTypography.headline)
                        .foregroundStyle(colors.textPrimary)
                    Text("Swift Charts")
                        .font(BudgelyTypography.caption)
                        .foregroundStyle(colors.textSecondary)
                }
                Spacer()
                Text(
                    BudgelyMoneyFormatter.displayString(
                        for: Money(amountMinor: viewModel.expenseTotalMinor, currency: viewModel.currency),
                        locale: locale,
                        isHidden: isBalanceHidden
                    )
                )
                .font(BudgelyTypography.pillNumber)
                .foregroundStyle(colors.textPrimary)
            }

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
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.md)) {
            HStack {
                Text(locale == .idID ? "Arus Kas" : "Cashflow")
                    .font(BudgelyTypography.headline)
                    .foregroundStyle(colors.textPrimary)
                Spacer()
                HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                    legendDot(color: colors.semanticIncome, label: locale == .idID ? "Masuk" : "In")
                    legendDot(color: colors.semanticExpense, label: locale == .idID ? "Keluar" : "Out")
                }
            }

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

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
        }
    }

    // MARK: - Circular Financial Health Score Ring

    private var healthScoreCard: some View {
        let score = min(100, max(0, viewModel.healthReport?.overallScore ?? 0))
        // Visual-only arc trim ratio derived from integer 0...100 score (never money).
        let visualTrim = CGFloat(score) / 100.0
        let ringColor: Color = isDark ? colors.brandAccent : colors.semanticIncome
        let badgeText = healthLabel(for: score)

        return HStack(spacing: CGFloat(BudgelySpacing.lg)) {
            ZStack {
                Circle()
                    .stroke(ringColor.opacity(0.18), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: visualTrim)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text("\(score)")
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(colors.textPrimary)
                    Text("/100")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(colors.textSecondary)
                }
            }
            .frame(width: 86, height: 86)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(locale == .idID ? "Skor Kesehatan Keuangan" : "Financial Health Score")
            .accessibilityValue("\(score) dari 100, \(badgeText)")

            VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs) + 2) {
                Text(locale == .idID ? "Skor Kesehatan Keuangan" : "Financial Health Score")
                    .font(BudgelyTypography.headline)
                    .foregroundStyle(colors.textPrimary)

                Text(badgeText)
                    .font(BudgelyTypography.caption.weight(.bold))
                    .foregroundStyle(ringColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(ringColor.opacity(0.15), in: Capsule())

                Text(
                    locale == .idID
                        ? "Rasio tabungan & anggaran terjaga. Transfer antar akun tidak dihitung sebagai beban."
                        : "Healthy savings & budget adherence. Transfers are excluded from expenses."
                )
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .budgelyCardStyle(.hero)
    }

    private func healthLabel(for score: Int) -> String {
        if score >= 80 {
            return locale == .idID ? "Sangat Sehat" : "Excellent"
        } else if score >= 60 {
            return locale == .idID ? "Cukup Sehat" : "Good"
        }
        return locale == .idID ? "Perlu Perhatian" : "Needs Attention"
    }
}
#endif
