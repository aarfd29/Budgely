import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyBudgets
import BudgelyCharts

/// Pure-`Foundation` ViewModel driving Tab 3 (Analytics & Financial Health Score).
///
/// Aggregates cashflow and category breakdowns strictly via `ChartDataTransformer`
/// so asset-to-asset transfers never inflate expense totals or donut slices.
@MainActor
public final class AnalyticsViewModel {
    public private(set) var period: AnalyticsPeriod
    public private(set) var currency: Currency
    public private(set) var cashflowPoints: [MonthlyCashflowPoint] = []
    public private(set) var categorySlices: [CategorySlicePoint] = []
    public private(set) var incomeTotalMinor: Int64 = 0
    public private(set) var expenseTotalMinor: Int64 = 0
    public private(set) var netTotalMinor: Int64 = 0
    public private(set) var healthReport: FinancialHealthMetrics?
    public var selectedSliceID: UUID?
    public let budiState: BudiMascotState = .analyst

    public init(currency: Currency = .idr, period: AnalyticsPeriod = .month) {
        self.currency = currency
        self.period = period
    }

    public func setPeriod(_ newPeriod: AnalyticsPeriod) {
        period = newPeriod
    }

    /// Recomputes period-filtered cashflow, category donut slices, and Financial Health Score.
    public func refresh(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        budgetUtilizations: [BudgetUtilization] = [],
        asOf: Date = Date(),
        calendar: Calendar = .current
    ) {
        let range = dateRange(for: period, asOf: asOf, calendar: calendar)
        let scopedEntries = entries.filter { $0.occurredAt >= range.from && $0.occurredAt <= range.to }

        cashflowPoints = ChartDataTransformer.monthlyCashflow(
            entries: scopedEntries,
            accounts: accounts,
            currency: currency,
            calendar: calendar
        )
        categorySlices = ChartDataTransformer.categorySlices(
            entries: scopedEntries,
            accounts: accounts,
            currency: currency,
            from: range.from,
            to: range.to
        )

        var incomeSum: Int64 = 0
        var expenseSum: Int64 = 0
        for point in cashflowPoints {
            incomeSum = saturatingAdd(incomeSum, point.incomeMinor)
            expenseSum = saturatingAdd(expenseSum, point.expenseMinor)
        }
        incomeTotalMinor = incomeSum
        expenseTotalMinor = expenseSum
        netTotalMinor = saturatingSubtract(incomeSum, expenseSum)

        if let selected = selectedSliceID, !categorySlices.contains(where: { $0.id == selected }) {
            selectedSliceID = nil
        }

        // Compute liquid/total assets and total liabilities strictly from ledger balances.
        var liquidAssetsMinor: Int64 = 0
        var totalAssetsMinor: Int64 = 0
        var totalLiabilitiesMinor: Int64 = 0

        for account in accounts where account.currency == currency {
            let bal = (try? AccountBalanceCalculator.balance(for: account, entries: entries, asOf: asOf))
                ?? Money.zero(currency)
            switch account.type {
            case .asset:
                let positive = max(0, bal.amountMinor)
                totalAssetsMinor = saturatingAdd(totalAssetsMinor, positive)
                if account.subtype == .cash || account.subtype == .bank || account.subtype == .ewallet || account.subtype == .savings || account.subtype == .emergencyFund {
                    liquidAssetsMinor = saturatingAdd(liquidAssetsMinor, positive)
                }
            case .liability:
                totalLiabilitiesMinor = saturatingAdd(totalLiabilitiesMinor, max(0, bal.amountMinor))
            default:
                break
            }
        }

        healthReport = FinancialHealthEvaluator.evaluate(
            monthlyIncomeMinor: incomeTotalMinor,
            monthlyExpenseMinor: expenseTotalMinor,
            liquidAssetsMinor: liquidAssetsMinor,
            totalAssetsMinor: totalAssetsMinor,
            totalLiabilitiesMinor: totalLiabilitiesMinor,
            budgetUtilizations: budgetUtilizations
        )
    }

    private func dateRange(
        for period: AnalyticsPeriod,
        asOf: Date,
        calendar: Calendar
    ) -> (from: Date, to: Date) {
        let startOfDay = calendar.startOfDay(for: asOf)
        let endOfDay = calendar.date(byAdding: DateComponents(day: 1, second: -1), to: startOfDay) ?? asOf
        let fromDate: Date
        switch period {
        case .week:
            fromDate = calendar.date(byAdding: .day, value: -6, to: startOfDay) ?? startOfDay
        case .month:
            fromDate = calendar.date(byAdding: .month, value: -5, to: startOfDay) ?? startOfDay
        case .year:
            fromDate = calendar.date(byAdding: .year, value: -1, to: startOfDay) ?? startOfDay
        }
        return (fromDate, endOfDay)
    }

    private func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        if overflow { return rhs >= 0 ? Int64.max : Int64.min }
        return sum
    }

    private func saturatingSubtract(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (diff, overflow) = lhs.subtractingReportingOverflow(rhs)
        if overflow { return rhs <= 0 ? Int64.max : Int64.min }
        return diff
    }
}
