import Foundation
import CoreContracts
import BudgelyDesignSystem
import BudgelyMotion3D

#if canImport(SwiftUI) && canImport(WidgetKit)
import SwiftUI
import WidgetKit

// MARK: - Timeline Entry & Provider

public struct BudgelyWidgetEntry: TimelineEntry, Sendable {
    public let date: Date
    public let snapshot: WidgetSnapshot
    public let isRedactedPlaceholder: Bool

    public init(
        date: Date,
        snapshot: WidgetSnapshot,
        isRedactedPlaceholder: Bool = false
    ) {
        self.date = date
        self.snapshot = snapshot
        self.isRedactedPlaceholder = isRedactedPlaceholder
    }
}

private struct SendableCompletionBox<Value>: @unchecked Sendable {
    let call: (Value) -> Void
}

public struct BudgelyWidgetTimelineProvider: TimelineProvider {
    private let store: AppGroupContainerStore

    public init(store: AppGroupContainerStore = AppGroupContainerStore()) {
        self.store = store
    }

    public func placeholder(in context: Context) -> BudgelyWidgetEntry {
        BudgelyWidgetEntry(date: Date(), snapshot: Self.fallbackSnapshot, isRedactedPlaceholder: true)
    }

    public func getSnapshot(in context: Context, completion: @escaping (BudgelyWidgetEntry) -> Void) {
        if context.isPreview {
            completion(BudgelyWidgetEntry(date: Date(), snapshot: Self.fallbackSnapshot))
            return
        }
        let store = self.store
        let box = SendableCompletionBox(call: completion)
        Task {
            let loaded = (try? await store.loadWidgetSnapshot()) ?? Self.fallbackSnapshot
            box.call(BudgelyWidgetEntry(date: Date(), snapshot: loaded))
        }
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<BudgelyWidgetEntry>) -> Void) {
        let store = self.store
        let box = SendableCompletionBox(call: completion)
        Task {
            let loaded = (try? await store.loadWidgetSnapshot()) ?? Self.fallbackSnapshot
            let now = Date()
            let nextRefresh = Calendar.current.date(byAdding: .hour, value: 1, to: now)
                ?? now.addingTimeInterval(3_600)
            let entry = BudgelyWidgetEntry(date: now, snapshot: loaded)
            box.call(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    private static var fallbackSnapshot: WidgetSnapshot {
        WidgetSnapshot(
            currency: .idr,
            netWorthMinor: 0,
            todaySpendMinor: 0,
            remainingDailyBudgetMinor: 0,
            monthlyBudgetUsedRatio: 0,
            monthlyBudgetStatus: .healthy,
            budiMoodState: .neutral,
            topAccounts: [],
            recentTransactions: [],
            quickAddPresets: [],
            hideAllBalances: false,
            hideBalancesOnLockScreen: true,
            localeMode: .idID
        )
    }
}

// MARK: - Shared Styling Helpers (Zero Live 3D Viewports!)

private enum WidgetPalette {
    static let emerald = Color(red: 0.06, green: 0.62, blue: 0.45)
    static let amber = Color(red: 0.90, green: 0.58, blue: 0.10)
    static let crimson = Color(red: 0.85, green: 0.20, blue: 0.24)
    static let obsidian = Color(red: 0.07, green: 0.08, blue: 0.10)

    static func color(for status: BudgetStatus) -> Color {
        switch status {
        case .healthy: return emerald
        case .caution: return amber
        case .danger, .exceeded: return crimson
        }
    }

    static func moodSymbol(for state: BudiMascotState) -> String {
        switch state {
        case .thriving, .celebrate: return "sparkles"
        case .cautious: return "exclamationmark.shield.fill"
        case .vaultGuard: return "lock.shield.fill"
        default: return "wallet.pass.fill"
        }
    }

    static func percentInt(for ratio: Decimal) -> Int {
        var scaled = ratio * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let str = NSDecimalString(&rounded, Locale(identifier: "en_US_POSIX"))
        return max(0, Int(str) ?? 0)
    }

    static func progressFraction(for ratio: Decimal) -> Double {
        let clamped = max(Decimal(0), min(Decimal(1), ratio))
        return NSDecimalNumber(decimal: clamped).doubleValue
    }
}

// MARK: - 1. systemSmall: Saldo & Harian + Static Budi Mood

public struct BudgelySmallWidgetView: View {
    public let snapshot: WidgetSnapshot
    @Environment(\.redactionReasons) private var redactionReasons

    public init(snapshot: WidgetSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        let isMasked = snapshot.hideAllBalances || redactionReasons.contains(.privacy)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: WidgetPalette.moodSymbol(for: snapshot.budiMoodState))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(WidgetPalette.color(for: snapshot.monthlyBudgetStatus))
                    .accessibilityLabel(BudiMascotController.accessibilityDescription(
                        for: snapshot.budiMoodState,
                        locale: snapshot.localeMode
                    ))
                Spacer()
                Text("Budgely")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 2)

            Text(snapshot.localeMode == .idID ? "Saldo Bersih" : "Net Worth")
                .font(.caption2)
                .foregroundStyle(.secondary)

            Text(isMasked
                ? BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
                : WidgetSnapshotBuilder.formattedNetWorth(for: snapshot))
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .privacySensitive()

            Divider()

            HStack {
                Text(snapshot.localeMode == .idID ? "Hari ini" : "Today")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(isMasked
                    ? BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
                    : WidgetSnapshotBuilder.formattedTodaySpend(for: snapshot))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .privacySensitive()
            }
        }
        .padding(14)
        .widgetURL(BudgelyAppGroupConfig.dashboardURL)
    }
}

// MARK: - 2. systemMedium: Dompet & Anggaran + Quick Add Link

public struct BudgelyMediumWidgetView: View {
    public let snapshot: WidgetSnapshot
    @Environment(\.redactionReasons) private var redactionReasons

    public init(snapshot: WidgetSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        let isMasked = snapshot.hideAllBalances || redactionReasons.contains(.privacy)
        let pct = WidgetPalette.percentInt(for: snapshot.monthlyBudgetUsedRatio)
        let barColor = WidgetPalette.color(for: snapshot.monthlyBudgetStatus)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.localeMode == .idID ? "Dompet & Anggaran" : "Wallets & Budget")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(isMasked
                        ? BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
                        : WidgetSnapshotBuilder.formattedNetWorth(for: snapshot))
                        .font(.title3.weight(.bold))
                        .monospacedDigit()
                        .privacySensitive()
                }
                Spacer()
                if let quickAddURL = BudgelyAppGroupConfig.quickAddURL {
                    Link(destination: quickAddURL) {
                        Label(
                            snapshot.localeMode == .idID ? "Catat" : "Add",
                            systemImage: "plus.circle.fill"
                        )
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WidgetPalette.emerald.opacity(0.16), in: Capsule())
                        .foregroundStyle(WidgetPalette.emerald)
                    }
                }
            }

            // Top 3 Accounts
            HStack(spacing: 8) {
                ForEach(snapshot.topAccounts.prefix(3)) { account in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(account.name)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(isMasked
                            ? BudgelyMoneyFormatter.maskedAmount(for: account.currency, locale: snapshot.localeMode)
                            : BudgelyMoneyFormatter.format(
                                amountMinor: account.balanceMinor,
                                currency: account.currency,
                                locale: snapshot.localeMode
                            ))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .privacySensitive()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            // Monthly budget bar
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(snapshot.localeMode == .idID ? "Anggaran Bulan Ini" : "Monthly Budget")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(pct)%")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(barColor)
                }
                ProgressView(value: WidgetPalette.progressFraction(for: snapshot.monthlyBudgetUsedRatio))
                    .tint(barColor)
            }
        }
        .padding(14)
        .widgetURL(BudgelyAppGroupConfig.budgetsURL)
    }
}

// MARK: - 3. systemLarge: Ringkasan Keuangan + 3 Quick-Add Preset Slots

public struct BudgelyLargeWidgetView: View {
    public let snapshot: WidgetSnapshot
    public let presetActionURL: ((WidgetQuickLogPreset) -> URL?)?
    @Environment(\.redactionReasons) private var redactionReasons

    public init(
        snapshot: WidgetSnapshot,
        presetActionURL: ((WidgetQuickLogPreset) -> URL?)? = nil
    ) {
        self.snapshot = snapshot
        self.presetActionURL = presetActionURL
    }

    public var body: some View {
        let isMasked = snapshot.hideAllBalances || redactionReasons.contains(.privacy)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(snapshot.localeMode == .idID ? "Ringkasan Keuangan" : "Financial Summary")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(isMasked
                        ? BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
                        : WidgetSnapshotBuilder.formattedNetWorth(for: snapshot))
                        .font(.title2.weight(.bold))
                        .monospacedDigit()
                        .privacySensitive()
                }
                Spacer()
                Image(systemName: WidgetPalette.moodSymbol(for: snapshot.budiMoodState))
                    .font(.title2)
                    .foregroundStyle(WidgetPalette.color(for: snapshot.monthlyBudgetStatus))
            }

            Divider()

            Text(snapshot.localeMode == .idID ? "Transaksi Terbaru" : "Recent Transactions")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            if snapshot.recentTransactions.isEmpty {
                Text(snapshot.localeMode == .idID ? "Belum ada transaksi." : "No transactions yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(snapshot.recentTransactions.prefix(3)) { tx in
                    HStack {
                        Image(systemName: tx.isTransfer
                            ? "arrow.left.arrow.right"
                            : (tx.isExpense ? "arrow.up.right" : "arrow.down.left"))
                            .font(.caption2)
                            .foregroundStyle(tx.isTransfer ? .secondary : (tx.isExpense ? WidgetPalette.crimson : WidgetPalette.emerald))
                        Text(tx.title)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(isMasked
                            ? BudgelyMoneyFormatter.maskedAmount(for: tx.currency, locale: snapshot.localeMode)
                            : BudgelyMoneyFormatter.format(
                                amountMinor: tx.amountMinor,
                                currency: tx.currency,
                                locale: snapshot.localeMode
                            ))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .privacySensitive()
                    }
                }
            }

            Spacer(minLength: 4)

            if !snapshot.quickAddPresets.isEmpty {
                Text(snapshot.localeMode == .idID ? "Catat Cepat" : "Quick Log")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    ForEach(snapshot.quickAddPresets.prefix(3)) { preset in
                        let targetURL = presetActionURL?(preset) ?? BudgelyAppGroupConfig.quickAddURL
                        if let url = targetURL {
                            Link(destination: url) {
                                VStack(spacing: 2) {
                                    Text(preset.emojiOrSymbol)
                                        .font(.callout)
                                    Text(preset.title)
                                        .font(.caption2.weight(.semibold))
                                        .lineLimit(1)
                                    Text(BudgelyMoneyFormatter.format(
                                        amountMinor: preset.amountMinor,
                                        currency: preset.currency,
                                        locale: snapshot.localeMode
                                    ))
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 4)
                                .background(WidgetPalette.emerald.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .widgetURL(BudgelyAppGroupConfig.dashboardURL)
    }
}

// MARK: - 4. accessoryCircular: Lock Screen Budget Ring

public struct BudgelyCircularBudgetWidgetView: View {
    public let snapshot: WidgetSnapshot

    public init(snapshot: WidgetSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        let pct = WidgetPalette.percentInt(for: snapshot.monthlyBudgetUsedRatio)
        let frac = WidgetPalette.progressFraction(for: snapshot.monthlyBudgetUsedRatio)
        Gauge(value: frac) {
            Text(snapshot.localeMode == .idID ? "Angg" : "Budg")
                .font(.caption2)
        } currentValueLabel: {
            Text("\(pct)%")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
        }
        .gaugeStyle(.accessoryCircular)
        .tint(WidgetPalette.color(for: snapshot.monthlyBudgetStatus))
    }
}

// MARK: - 5. accessoryRectangular: Lock Screen Cashflow Glance (Privacy Masked)

public struct BudgelyRectangularCashflowWidgetView: View {
    public let snapshot: WidgetSnapshot
    @Environment(\.redactionReasons) private var redactionReasons

    public init(snapshot: WidgetSnapshot) {
        self.snapshot = snapshot
    }

    public var body: some View {
        let isLockMasked = WidgetSnapshotBuilder.shouldMaskBalances(for: snapshot, isLockScreen: true)
            || redactionReasons.contains(.privacy)

        VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.localeMode == .idID ? "Budgely · Hari Ini" : "Budgely · Today")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(isLockMasked
                ? BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
                : WidgetSnapshotBuilder.formattedTodaySpend(for: snapshot, isLockScreen: true))
                .font(.headline.weight(.bold))
                .monospacedDigit()
                .privacySensitive()
            Text(
                "\(snapshot.localeMode == .idID ? "Sisa/hari" : "Daily left"): "
                + (isLockMasked
                    ? BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
                    : WidgetSnapshotBuilder.formattedRemainingDailyBudget(for: snapshot, isLockScreen: true))
            )
            .font(.caption2)
            .monospacedDigit()
            .lineLimit(1)
            .privacySensitive()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
#endif
