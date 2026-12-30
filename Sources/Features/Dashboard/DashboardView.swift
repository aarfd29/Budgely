#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyDesignSystem
import BudgelyMotion3D
import BudgelyComponents

/// Tab 1 — Concept-parity Dashboard surface featuring:
/// - Greeting header (`Halo, Budi!`) with avatar, notification bell, and compact sync status dot
/// - Hero Net Worth card (white card in Light, obsidian-gold gradient + warm gold border/text in Dark)
///   paired with the sculpted `BudiMascotViewportView`
/// - 3-button Quick Actions bar (`Kirim`, `Top Up`, `Lainnya`)
/// - `Rekening & Dompet` horizontal carousel with distinct colored bank/e-wallet pill badges
/// - `Transaksi Terakhir` rounded list with category icons, date subtitles, and signed amounts
/// - Compact savings target progress card
public struct DashboardView: View {
    public let viewModel: DashboardViewModel
    public let leaseManager: BudiViewportLeaseManager
    public let locale: BudgelyLocaleMode
    public let userDisplayName: String
    public let onOpenVirtualCardVault: () -> Void
    public let onSeeAllTransactions: () -> Void
    public let onOpenQuickTransfer: (() -> Void)?
    public let onOpenMore: (() -> Void)?
    public let dataRevision: Int

    @Environment(\.colorScheme) private var colorScheme
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: DashboardViewModel,
        leaseManager: BudiViewportLeaseManager,
        locale: BudgelyLocaleMode = .idID,
        userDisplayName: String = "Budi",
        onOpenVirtualCardVault: @escaping () -> Void,
        onSeeAllTransactions: @escaping () -> Void,
        onOpenQuickTransfer: (() -> Void)? = nil,
        onOpenMore: (() -> Void)? = nil,
        dataRevision: Int = 0
    ) {
        self.viewModel = viewModel
        self.leaseManager = leaseManager
        self.locale = locale
        self.userDisplayName = userDisplayName
        self.onOpenVirtualCardVault = onOpenVirtualCardVault
        self.onSeeAllTransactions = onSeeAllTransactions
        self.onOpenQuickTransfer = onOpenQuickTransfer
        self.onOpenMore = onOpenMore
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
                    greetingHeader
                    netWorthHeroCard
                    quickActionsBar
                    accountsCarouselSection
                    recentTransactionsSection
                    savingsSnapshotCard
                }
                .padding(.horizontal, CGFloat(BudgelySpacing.lg))
                .padding(.top, CGFloat(BudgelySpacing.sm))
                .padding(.bottom, CGFloat(BudgelySpacing.xxl))
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            #if os(iOS)
            .toolbar(.hidden, for: .navigationBar)
            #endif
        }
    }

    // MARK: - Greeting Header

    private var greetingHeader: some View {
        HStack(spacing: CGFloat(BudgelySpacing.md)) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 38))
                .foregroundStyle(colors.brandAccent)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(locale == .idID ? "Halo, \(userDisplayName)!" : "Hello, \(userDisplayName)!")
                    .font(BudgelyTypography.title)
                    .foregroundStyle(colors.textPrimary)
                    .lineLimit(1)

                compactSyncIndicator
            }

            Spacer(minLength: 0)

            Button {
                onSeeAllTransactions()
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "bell.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(colors.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(colors.surfaceCard, in: Circle())
                        .overlay(Circle().strokeBorder(colors.borderSubtle, lineWidth: 1))

                    Circle()
                        .fill(colors.brandAccent)
                        .frame(width: 8, height: 8)
                        .offset(x: -10, y: 10)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(locale == .idID ? "Notifikasi dan aktivitas terbaru" : "Notifications and recent activity")
        }
    }

    private var compactSyncIndicator: some View {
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
        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
            Text(label)
                .font(BudgelyTypography.caption.weight(.medium))
                .foregroundStyle(colors.textSecondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Hero Net Worth Card

    private var netWorthHeroCard: some View {
        let shape = RoundedRectangle(
            cornerRadius: CGFloat(BudgelyErgonomics.heroCardRadius),
            style: .continuous
        )
        let strokeColor: Color = isDark ? colors.brandAccent.opacity(0.35) : colors.borderSubtle
        let strokeWidth: CGFloat = isDark ? 1.2 : 1

        return HStack(alignment: .center, spacing: CGFloat(BudgelySpacing.md)) {
            heroBalanceColumn
            Spacer(minLength: 0)
            heroMascotView
        }
        .padding(CGFloat(BudgelySpacing.lg))
        .background(heroCardBackground)
        .clipShape(shape)
        .overlay(shape.strokeBorder(strokeColor, lineWidth: strokeWidth))
        .shadow(
            color: Color.black.opacity(isDark ? 0.42 : 0.06),
            radius: isDark ? 16 : 12,
            x: 0,
            y: 6
        )
    }

    private var heroBalanceColumn: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs) + 2) {
            HStack(spacing: CGFloat(BudgelySpacing.xs)) {
                Text(locale == .idID ? "Total Saldo Bersih" : "Total Net Balance")
                    .font(BudgelyTypography.subheadline.weight(.medium))
                    .foregroundStyle(isDark ? Color.white.opacity(0.75) : colors.textSecondary)
                    .lineLimit(1)

                Button {
                    viewModel.toggleBalanceVisibility()
                    refreshRevision += 1
                } label: {
                    Image(systemName: viewModel.isBalanceHidden ? "eye.slash.fill" : "eye.fill")
                        .font(.subheadline)
                        .foregroundStyle(isDark ? colors.brandAccent.opacity(0.9) : colors.textSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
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
                    .foregroundStyle(isDark ? colors.brandAccent : colors.textPrimary)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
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
                    foregroundColor: isDark ? colors.brandAccent : colors.textPrimary,
                    accessibilityLabel: locale == .idID ? "Total Saldo Bersih" : "Total Net Balance"
                )
                .minimumScaleFactor(0.68)
                .lineLimit(1)
            }

            Text(
                locale == .idID
                    ? "Double-entry • Real-time"
                    : "Double-entry • Live"
            )
            .font(BudgelyTypography.caption)
            .foregroundStyle(isDark ? Color.white.opacity(0.62) : colors.textSecondary)
            .lineLimit(1)
        }
    }

    private var heroMascotView: some View {
        BudiMascotViewportView(
            state: viewModel.budiState,
            mode: mode,
            ownerID: "dashboard_hero",
            leaseManager: leaseManager,
            locale: locale
        )
        .scaleEffect(0.70)
        .frame(width: 104, height: 104)
    }

    @ViewBuilder
    private var heroCardBackground: some View {
        if isDark {
            LinearGradient(
                colors: [Color(budgelyHex: 0x1C1C1E), Color(budgelyHex: 0x2B2212)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            colors.surfaceCard
        }
    }

    // MARK: - 3-Button Quick Actions Bar

    private var quickActionsBar: some View {
        HStack(spacing: 0) {
            quickActionButton(
                title: locale == .idID ? "Kirim" : "Send",
                systemImage: "paperplane.fill",
                action: { onOpenQuickTransfer?() }
            )
            Divider()
                .frame(height: 28)
                .overlay(colors.borderSubtle)
            quickActionButton(
                title: locale == .idID ? "Top Up" : "Cards",
                systemImage: "creditcard.fill",
                action: { onOpenVirtualCardVault() }
            )
            Divider()
                .frame(height: 28)
                .overlay(colors.borderSubtle)
            quickActionButton(
                title: locale == .idID ? "Lainnya" : "More",
                systemImage: "ellipsis",
                action: { onOpenMore?() }
            )
        }
        .padding(.vertical, CGFloat(BudgelySpacing.xs))
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.xs))
    }

    private func quickActionButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(colors.brandAccent)
                    .frame(width: 34, height: 34)
                    .background(colors.brandAccent.opacity(isDark ? 0.16 : 0.10), in: Circle())
                Text(title)
                    .font(BudgelyTypography.caption.weight(.semibold))
                    .foregroundStyle(colors.textPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: - Rekening & Dompet Carousel

    private var accountsCarouselSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            HStack {
                Text(locale == .idID ? "Rekening & Dompet" : "Accounts & Wallets")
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
                        let badge = accountBadgeStyle(for: card)
                        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
                            HStack(spacing: 6) {
                                Text(badge.shortCode)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(badge.foreground)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(badge.color, in: Capsule())
                                Spacer(minLength: 4)
                                Image(systemName: accountSymbol(for: card.subtype))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(colors.textSecondary)
                                    .accessibilityHidden(true)
                            }

                            VStack(alignment: .leading, spacing: 2) {
                                Text(card.name)
                                    .font(BudgelyTypography.caption.weight(.medium))
                                    .foregroundStyle(colors.textSecondary)
                                    .lineLimit(1)
                                Text(
                                    BudgelyMoneyFormatter.displayString(
                                        for: card.balance,
                                        locale: locale,
                                        isHidden: viewModel.isBalanceHidden
                                    )
                                )
                                .font(BudgelyTypography.rowAmount)
                                .foregroundStyle(colors.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                            }
                        }
                        .frame(width: 158, alignment: .leading)
                        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
                    }
                }
            }
        }
    }

    private func accountBadgeStyle(for card: DashboardAccountCard) -> (shortCode: String, color: Color, foreground: Color) {
        let lower = card.name.lowercased()
        if lower.contains("bca") {
            return ("BCA", Color(budgelyHex: 0x0060AF), .white)
        } else if lower.contains("gopay") {
            return ("GoPay", Color(budgelyHex: 0x00AED6), .white)
        } else if lower.contains("mandiri") {
            return ("Mandiri", Color(budgelyHex: 0x003D79), .white)
        } else if lower.contains("bni") {
            return ("BNI", Color(budgelyHex: 0xF15A22), .white)
        } else if lower.contains("bri") {
            return ("BRI", Color(budgelyHex: 0x00529C), .white)
        } else if lower.contains("ovo") {
            return ("OVO", Color(budgelyHex: 0x4C3494), .white)
        } else if lower.contains("dana") {
            return ("DANA", Color(budgelyHex: 0x108EE9), .white)
        } else if card.subtype == .savings || card.subtype == .emergencyFund || lower.contains("tabungan") {
            return (locale == .idID ? "Tabungan" : "Savings", Color(budgelyHex: 0x4F46E5), .white)
        } else if card.subtype == .cash || lower.contains("tunai") || lower.contains("kas") {
            return (locale == .idID ? "Tunai" : "Cash", Color(budgelyHex: 0x16A34A), .white)
        }
        return (card.subtype.rawValue.prefix(6).uppercased(), colors.brandAccent, colors.brandAccentOnPrimary)
    }

    private func accountSymbol(for subtype: AccountSubtype) -> String {
        switch subtype {
        case .bank: return "building.columns.fill"
        case .ewallet: return "bolt.fill"
        case .savings, .emergencyFund: return "leaf.fill"
        case .cash: return "banknote.fill"
        case .creditCard: return "creditcard.fill"
        default: return "wallet.pass.fill"
        }
    }

    // MARK: - Transaksi Terakhir

    private var recentTransactionsSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            HStack {
                Text(locale == .idID ? "Transaksi Terakhir" : "Recent Transactions")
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
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.recentRows.enumerated()), id: \.element.id) { index, row in
                        recentRowView(row)
                        if index < viewModel.recentRows.count - 1 {
                            Divider()
                                .padding(.leading, 52)
                                .overlay(colors.borderSubtle)
                        }
                    }
                }
                .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
            }
        }
    }

    private func recentRowView(_ row: DashboardRecentRow) -> some View {
        let entry = row.entry
        let style = recentVisualStyle(for: row)

        return HStack(spacing: CGFloat(BudgelySpacing.md)) {
            Image(systemName: style.icon)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(style.tint)
                .frame(width: 40, height: 40)
                .background(style.tint.opacity(isDark ? 0.18 : 0.12), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.memo.isEmpty ? entry.source.rawValue.capitalized : entry.memo)
                    .font(BudgelyTypography.subheadline.weight(.semibold))
                    .foregroundStyle(colors.textPrimary)
                    .strikethrough(entry.status == .reversed)
                    .lineLimit(1)
                Text(compactDateSubtitle(entry.occurredAt, isTransfer: row.isTransfer, isReversed: entry.status == .reversed))
                    .font(BudgelyTypography.caption)
                    .foregroundStyle(colors.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let amount = row.primaryAmount {
                let signedMinor: Int64 = style.isIncome ? amount.amountMinor : (row.isTransfer ? amount.amountMinor : -amount.amountMinor)
                let signedMoney = Money(amountMinor: signedMinor, currency: amount.currency)
                Text(
                    BudgelyMoneyFormatter.displayString(
                        for: signedMoney,
                        locale: locale,
                        isHidden: viewModel.isBalanceHidden,
                        showSign: !row.isTransfer
                    )
                )
                .font(BudgelyTypography.rowAmount)
                .foregroundStyle(style.amountColor)
                .lineLimit(1)
            }
        }
        .padding(.vertical, CGFloat(BudgelySpacing.sm))
        .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
    }

    private func recentVisualStyle(for row: DashboardRecentRow) -> (icon: String, tint: Color, amountColor: Color, isIncome: Bool) {
        let memoLower = row.entry.memo.lowercased()
        if row.isTransfer {
            return ("arrow.left.arrow.right", colors.semanticTransfer, colors.semanticTransfer, false)
        }
        if memoLower.contains("gaji") || memoLower.contains("salary") || memoLower.contains("bonus") || memoLower.contains("refund") || memoLower.contains("masuk") {
            return ("arrow.down.left", colors.semanticIncome, colors.semanticIncome, true)
        }
        let muted: Color = row.entry.status == .reversed ? colors.textSecondary : colors.textPrimary
        if memoLower.contains("kopi") || memoLower.contains("coffee") || memoLower.contains("cafe") {
            return ("cup.and.saucer.fill", Color(budgelyHex: 0xD97706), muted, false)
        }
        if memoLower.contains("goride") || memoLower.contains("gojek") || memoLower.contains("grab") || memoLower.contains("transport") || memoLower.contains("bensin") {
            return ("car.fill", colors.semanticTransfer, muted, false)
        }
        if memoLower.contains("makan") || memoLower.contains("food") || memoLower.contains("resto") {
            return ("fork.knife", Color(budgelyHex: 0xEA580C), muted, false)
        }
        return ("bag.fill", colors.brandAccent, muted, false)
    }

    private func compactDateSubtitle(_ date: Date, isTransfer: Bool, isReversed: Bool) -> String {
        if isReversed {
            return locale == .idID ? "Dibalik (Audit)" : "Reversed (Audit)"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale == .idID ? "id_ID" : "en_US")
        formatter.dateFormat = "d MMM, HH:mm"
        let formatted = formatter.string(from: date)
        if isTransfer {
            return (locale == .idID ? "Transfer • " : "Transfer • ") + formatted
        }
        return formatted
    }

    // MARK: - Savings Snapshot (Compact)

    private var savingsSnapshotCard: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            HStack {
                Label(
                    locale == .idID ? "Target Tabungan" : "Savings Targets",
                    systemImage: "leaf.fill"
                )
                .font(BudgelyTypography.subheadline.weight(.semibold))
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
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
    }
}
#endif
