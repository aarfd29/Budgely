import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyBudgets
import BudgelyDesignSystem
import BudgelyMotion3D

/// Pure-`Foundation` snapshot projector computing a lightweight `WidgetSnapshot` directly from
/// `AccountBalanceCalculator`, `BudgetEvaluator`, and `BudiMascotController`.
///
/// Inter-account asset-to-asset transfers are strictly excluded from daily/monthly spend totals.
public enum WidgetSnapshotBuilder: Sendable {
    public static let maxTopAccounts = 3
    public static let maxRecentTransactions = 3
    public static let maxQuickAddPresets = 3

    /// Builds a read-optimized `WidgetSnapshot` using `Asia/Jakarta` day and month boundaries.
    public static func buildSnapshot(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        monthlyBudgets: [BudgetRuleDTO],
        currency: Currency,
        quickAddPresets: [WidgetQuickLogPreset] = [],
        hideAllBalances: Bool = false,
        hideBalancesOnLockScreen: Bool = true,
        localeMode: BudgelyLocaleMode = .idID,
        now: Date = Date()
    ) throws -> WidgetSnapshot {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .gmt

        let startOfDay = calendar.startOfDay(for: now)
        let endOfDay = (calendar.date(byAdding: .day, value: 1, to: startOfDay) ?? now)
            .addingTimeInterval(-0.001)

        let monthComps = calendar.dateComponents([.year, .month, .day], from: now)
        var startComps = DateComponents()
        startComps.year = monthComps.year
        startComps.month = monthComps.month
        startComps.day = 1
        let startOfMonth = calendar.date(from: startComps) ?? startOfDay
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth) ?? endOfDay
        let endOfMonth = nextMonth.addingTimeInterval(-0.001)

        let totalDaysInMonth = calendar.range(of: .day, in: .month, for: startOfMonth)?.count ?? 30
        let currentDay = max(1, min(totalDaysInMonth, monthComps.day ?? 1))
        let remainingDaysInclusive = max(1, totalDaysInMonth - currentDay + 1)

        // 1. Net worth (assets - liabilities) from immutable ledger
        let currencyAccounts = accounts.filter { $0.currency == currency }
        let netWorth = try AccountBalanceCalculator.netWorth(
            accounts: currencyAccounts,
            entries: entries,
            baseCurrency: currency,
            asOf: now
        )

        // 2. Today & monthly cashflow (transfers strictly excluded)
        let todayCashflow = try AccountBalanceCalculator.cashflowSummary(
            accounts: currencyAccounts,
            entries: entries,
            from: startOfDay,
            to: endOfDay,
            baseCurrency: currency
        )
        let monthCashflow = try AccountBalanceCalculator.cashflowSummary(
            accounts: currencyAccounts,
            entries: entries,
            from: startOfMonth,
            to: endOfMonth,
            baseCurrency: currency
        )

        let todaySpendMinor = max(0, todayCashflow.totalExpenseMinor)
        let savingsRate: Decimal
        if monthCashflow.totalIncomeMinor > 0 {
            let net = try monthCashflow.checkedNetCashflowMinor()
            savingsRate = max(0, Decimal(net) / Decimal(monthCashflow.totalIncomeMinor))
        } else {
            savingsRate = Decimal(0)
        }

        // 3. Monthly budget aggregation via BudgetEvaluator
        var totalBudgetSpentMinor: Int64 = 0
        var totalEffectiveLimitMinor: Int64 = 0
        var maxCategoryUsageRatio: Decimal = 0

        for rule in monthlyBudgets where rule.limit.currency == currency {
            guard currencyAccounts.contains(where: { $0.id == rule.categoryAccountID && $0.type == .expense }) else {
                continue
            }
            let utilization = try BudgetEvaluator.evaluate(
                rule: rule,
                accounts: currencyAccounts,
                entries: entries,
                from: startOfMonth,
                to: endOfMonth
            )
            let (nextSpent, spentOverflow) = totalBudgetSpentMinor.addingReportingOverflow(utilization.spentMinor)
            guard !spentOverflow else { throw LedgerError.arithmeticOverflow }
            totalBudgetSpentMinor = nextSpent

            let (nextLimit, limitOverflow) = totalEffectiveLimitMinor.addingReportingOverflow(utilization.effectiveLimitMinor)
            guard !limitOverflow else { throw LedgerError.arithmeticOverflow }
            totalEffectiveLimitMinor = nextLimit

            if utilization.usageRatio > maxCategoryUsageRatio {
                maxCategoryUsageRatio = utilization.usageRatio
            }
        }

        let monthlyBudgetUsedRatio: Decimal
        let monthlyBudgetStatus: BudgetStatus
        let remainingDailyBudgetMinor: Int64

        if totalEffectiveLimitMinor > 0 {
            monthlyBudgetUsedRatio = Decimal(totalBudgetSpentMinor) / Decimal(totalEffectiveLimitMinor)
            monthlyBudgetStatus = budgetStatus(for: monthlyBudgetUsedRatio)
            let (remainingMonth, remOverflow) = totalEffectiveLimitMinor.subtractingReportingOverflow(totalBudgetSpentMinor)
            guard !remOverflow else { throw LedgerError.arithmeticOverflow }
            let clampedRemaining = max(0, remainingMonth)
            remainingDailyBudgetMinor = clampedRemaining / Int64(remainingDaysInclusive)
        } else {
            monthlyBudgetUsedRatio = Decimal(0)
            monthlyBudgetStatus = .healthy
            remainingDailyBudgetMinor = 0
        }

        // 4. Budi mascot mood resolved strictly from Decimal ratios
        let moodState = BudiMascotController.resolveDashboardState(
            savingsRate: savingsRate,
            maxBudgetUsageRatio: max(maxCategoryUsageRatio, monthlyBudgetUsedRatio)
        )

        // 5. Top 3 non-archived asset wallets (excluding receivables)
        let accountsByID = Dictionary(
            currencyAccounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let topAccounts: [WidgetAccountSnapshot] = try currencyAccounts
            .filter { $0.type == .asset && !$0.isArchived && $0.subtype != .receivable }
            .map { account in
                let balance = try AccountBalanceCalculator.balance(for: account, entries: entries, asOf: now)
                return WidgetAccountSnapshot(
                    id: account.id,
                    name: account.name,
                    subtype: account.subtype,
                    balanceMinor: balance.amountMinor,
                    currency: account.currency
                )
            }
            .sorted { lhs, rhs in
                if lhs.balanceMinor != rhs.balanceMinor {
                    return lhs.balanceMinor > rhs.balanceMinor
                }
                return lhs.name < rhs.name
            }
            .prefix(maxTopAccounts)
            .map { $0 }

        // 6. Top 3 recent posted transactions (excluding reversal internals if possible)
        let recentTransactions: [WidgetTransactionSnapshot] = entries
            .filter { $0.occurredAt <= now }
            .sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt {
                    return lhs.occurredAt > rhs.occurredAt
                }
                return lhs.id.uuidString > rhs.id.uuidString
            }
            .prefix(maxRecentTransactions)
            .compactMap { entry in
                projectTransaction(entry: entry, accountsByID: accountsByID, defaultCurrency: currency)
            }

        let presets = Array(
            quickAddPresets
                .filter { $0.currency == currency && $0.amountMinor > 0 }
                .prefix(maxQuickAddPresets)
        )

        return WidgetSnapshot(
            schemaVersion: 1,
            generatedAt: now,
            currency: currency,
            netWorthMinor: netWorth.amountMinor,
            todaySpendMinor: todaySpendMinor,
            remainingDailyBudgetMinor: remainingDailyBudgetMinor,
            monthlyBudgetUsedRatio: monthlyBudgetUsedRatio,
            monthlyBudgetStatus: monthlyBudgetStatus,
            budiMoodState: moodState,
            topAccounts: topAccounts,
            recentTransactions: recentTransactions,
            quickAddPresets: presets,
            hideAllBalances: hideAllBalances,
            hideBalancesOnLockScreen: hideBalancesOnLockScreen,
            localeMode: localeMode
        )
    }

    // MARK: - Privacy-Aware Formatting Helpers

    /// Returns whether nominal currency values MUST be masked for the given surface context.
    public static func shouldMaskBalances(for snapshot: WidgetSnapshot, isLockScreen: Bool) -> Bool {
        snapshot.hideAllBalances || (isLockScreen && snapshot.hideBalancesOnLockScreen)
    }

    /// Formats net worth honoring `hideAllBalances` and Lock Screen `hideBalancesOnLockScreen`.
    public static func formattedNetWorth(for snapshot: WidgetSnapshot, isLockScreen: Bool = false) -> String {
        if shouldMaskBalances(for: snapshot, isLockScreen: isLockScreen) {
            return BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
        }
        return BudgelyMoneyFormatter.format(
            amountMinor: snapshot.netWorthMinor,
            currency: snapshot.currency,
            locale: snapshot.localeMode
        )
    }

    /// Formats today's spend honoring `hideAllBalances` and Lock Screen `hideBalancesOnLockScreen`.
    public static func formattedTodaySpend(for snapshot: WidgetSnapshot, isLockScreen: Bool = false) -> String {
        if shouldMaskBalances(for: snapshot, isLockScreen: isLockScreen) {
            return BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
        }
        return BudgelyMoneyFormatter.format(
            amountMinor: snapshot.todaySpendMinor,
            currency: snapshot.currency,
            locale: snapshot.localeMode
        )
    }

    /// Formats remaining daily budget honoring privacy masking preferences.
    public static func formattedRemainingDailyBudget(for snapshot: WidgetSnapshot, isLockScreen: Bool = false) -> String {
        if shouldMaskBalances(for: snapshot, isLockScreen: isLockScreen) {
            return BudgelyMoneyFormatter.maskedAmount(for: snapshot.currency, locale: snapshot.localeMode)
        }
        return BudgelyMoneyFormatter.format(
            amountMinor: snapshot.remainingDailyBudgetMinor,
            currency: snapshot.currency,
            locale: snapshot.localeMode
        )
    }

    // MARK: - Private Helpers

    private static func budgetStatus(for ratio: Decimal) -> BudgetStatus {
        let caution = Decimal(sign: .plus, exponent: -2, significand: 70)
        let danger = Decimal(sign: .plus, exponent: -2, significand: 90)
        if ratio < caution {
            return .healthy
        } else if ratio < danger {
            return .caution
        } else if ratio <= Decimal(1) {
            return .danger
        } else {
            return .exceeded
        }
    }

    private static func projectTransaction(
        entry: PostedJournalEntry,
        accountsByID: [UUID: AccountDTO],
        defaultCurrency: Currency
    ) -> WidgetTransactionSnapshot? {
        guard !entry.lines.isEmpty else { return nil }
        let expenseLines = entry.lines.filter { accountsByID[$0.accountID]?.type == .expense }
        let incomeLines = entry.lines.filter { accountsByID[$0.accountID]?.type == .income }

        let isExpense: Bool
        let isTransfer: Bool
        let amountMinor: Int64
        let currency: Currency

        if !expenseLines.isEmpty {
            isExpense = true
            isTransfer = false
            amountMinor = expenseLines.reduce(Int64(0)) { sum, line in
                sum &+ line.amount.amountMinor
            }
            currency = expenseLines[0].amount.currency
        } else if !incomeLines.isEmpty {
            isExpense = false
            isTransfer = false
            amountMinor = incomeLines.reduce(Int64(0)) { sum, line in
                sum &+ line.amount.amountMinor
            }
            currency = incomeLines[0].amount.currency
        } else {
            isExpense = false
            isTransfer = true
            let debitLine = entry.lines.first(where: { $0.side == .debit }) ?? entry.lines[0]
            amountMinor = debitLine.amount.amountMinor
            currency = debitLine.amount.currency
        }

        guard currency == defaultCurrency else {
            return nil
        }

        let title = entry.memo.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = title.isEmpty ? (isTransfer ? "Transfer" : (isExpense ? "Expense" : "Income")) : title

        return WidgetTransactionSnapshot(
            id: entry.id,
            title: resolvedTitle,
            amountMinor: abs(amountMinor),
            currency: currency,
            isExpense: isExpense,
            isTransfer: isTransfer,
            occurredAt: entry.occurredAt
        )
    }
}
