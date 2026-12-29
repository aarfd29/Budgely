import Foundation
import CoreContracts
import BudgelyLedger

/// Animation timing and visual constants for Budgely's interactive Swift Charts.
public enum ChartMotionConstants: Sendable {
    public static let barStaggerMilliseconds: Int = 40
    public static let barSpringResponse: Double = 0.55
    public static let barSpringDampingFraction: Double = 0.80
    public static let unselectedSliceOpacity: Double = 0.55
    public static let selectedSliceRadiusBoostPt: Double = 8.0
}

/// Visual-only render projection for a monthly cashflow bar pair.
///
/// Converting `Int64`/`Decimal` to `Double` is permitted strictly here for SwiftUI `Charts`
/// coordinate geometry — never for accounting state.
public struct CashflowBarProjection: Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let year: Int
    public let month: Int
    public let incomeValue: Double
    public let expenseValue: Double
    public let netValue: Double

    public init(point: MonthlyCashflowPoint) {
        self.id = point.id
        self.label = point.label
        self.year = point.year
        self.month = point.month
        // Visual-only chart coordinate projection.
        self.incomeValue = ChartDataTransformer.visualDouble(
            amountMinor: point.incomeMinor,
            currency: point.currency
        )
        self.expenseValue = ChartDataTransformer.visualDouble(
            amountMinor: point.expenseMinor,
            currency: point.currency
        )
        self.netValue = ChartDataTransformer.visualDouble(
            amountMinor: point.netMinor,
            currency: point.currency
        )
    }
}

/// Visual-only render projection for an interactive `SectorMark` donut slice.
///
/// Converting `Int64`/`Decimal` to `Double` is permitted strictly here for SwiftUI `Charts`
/// arc angle geometry — never for accounting state.
public struct DonutSliceProjection: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let categoryName: String
    public let subtype: AccountSubtype
    public let amountValue: Double
    public let shareFraction: Double
    public let isDimmed: Bool
    public let outerRadiusBoostPt: Double

    public init(slice: CategorySlicePoint, isSelected: Bool, hasAnySelection: Bool) {
        self.id = slice.id
        self.categoryName = slice.categoryName
        self.subtype = slice.subtype
        // Visual-only chart angle and fraction projection.
        self.amountValue = ChartDataTransformer.visualDouble(
            amountMinor: slice.amountMinor,
            currency: slice.currency
        )
        self.shareFraction = NSDecimalNumber(decimal: slice.shareRatio).doubleValue
        self.isDimmed = hasAnySelection && !isSelected
        self.outerRadiusBoostPt = isSelected ? ChartMotionConstants.selectedSliceRadiusBoostPt : 0.0
    }
}

/// Pure-`Foundation` ledger-to-chart transformer enforcing double-entry reporting invariants.
public enum ChartDataTransformer: Sendable {
    private static let monthAbbreviations = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]

    private struct MonthBucketKey: Hashable {
        let year: Int
        let month: Int
    }

    private struct MonthTotals {
        var incomeMinor: Int64 = 0
        var expenseMinor: Int64 = 0
    }

    /// Aggregates monthly posted `.income` (`credit - debit`) and `.expense` (`debit - credit`)
    /// lines matching `currency`, sorted chronologically by `(year, month)`.
    ///
    /// Asset-to-asset transfers (cash, bank, e-wallet, savings, emergency fund, receivable,
    /// credit card, payable) and equity movements are strictly excluded.
    public static func monthlyCashflow(
        entries: [PostedJournalEntry],
        accounts: [AccountDTO],
        currency: Currency,
        calendar: Calendar = .current
    ) -> [MonthlyCashflowPoint] {
        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var buckets: [MonthBucketKey: MonthTotals] = [:]

        for entry in entries {
            let components = calendar.dateComponents([.year, .month], from: entry.occurredAt)
            guard let year = components.year, let month = components.month else {
                continue
            }
            let key = MonthBucketKey(year: year, month: month)

            for line in entry.lines {
                guard let account = accountsByID[line.accountID] else {
                    continue
                }
                // Strictly aggregate only income and expense accounts — exclude all transfers.
                guard account.type == .income || account.type == .expense else {
                    continue
                }
                guard line.amount.currency == currency else {
                    continue
                }

                var totals = buckets[key] ?? MonthTotals()
                switch account.type {
                case .income:
                    if line.side == .credit {
                        totals.incomeMinor = saturatingAdd(totals.incomeMinor, line.amount.amountMinor)
                    } else {
                        totals.incomeMinor = saturatingSubtract(totals.incomeMinor, line.amount.amountMinor)
                    }
                case .expense:
                    if line.side == .debit {
                        totals.expenseMinor = saturatingAdd(totals.expenseMinor, line.amount.amountMinor)
                    } else {
                        totals.expenseMinor = saturatingSubtract(totals.expenseMinor, line.amount.amountMinor)
                    }
                default:
                    continue
                }
                buckets[key] = totals
            }
        }

        let sortedKeys = buckets.keys.sorted { lhs, rhs in
            if lhs.year != rhs.year {
                return lhs.year < rhs.year
            }
            return lhs.month < rhs.month
        }

        return sortedKeys.map { key in
            let totals = buckets[key] ?? MonthTotals()
            let monthPadded = key.month < 10 ? "0\(key.month)" : "\(key.month)"
            let label: String
            if key.month >= 1 && key.month <= monthAbbreviations.count {
                label = monthAbbreviations[key.month - 1]
            } else {
                label = "M\(key.month)"
            }
            let netMinor = saturatingSubtract(totals.incomeMinor, totals.expenseMinor)
            return MonthlyCashflowPoint(
                id: "\(key.year)-\(monthPadded)",
                year: key.year,
                month: key.month,
                label: label,
                currency: currency,
                incomeMinor: totals.incomeMinor,
                expenseMinor: totals.expenseMinor,
                netMinor: netMinor
            )
        }
    }

    /// Computes net posted `.expense` totals (`debit - credit`) per category within optional `[from, to]`,
    /// filtered to `currency`. Drops zero/negative categories (e.g., fully reversed), computes exact
    /// `Decimal` `shareRatio`, and sorts descending by `amountMinor`.
    ///
    /// Asset-to-asset transfers and liability repayments are strictly excluded.
    public static func categorySlices(
        entries: [PostedJournalEntry],
        accounts: [AccountDTO],
        currency: Currency,
        from: Date? = nil,
        to: Date? = nil
    ) -> [CategorySlicePoint] {
        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var totalsByAccountID: [UUID: Int64] = [:]

        for entry in entries {
            if let lower = from, entry.occurredAt < lower {
                continue
            }
            if let upper = to, entry.occurredAt > upper {
                continue
            }

            for line in entry.lines {
                guard let account = accountsByID[line.accountID] else {
                    continue
                }
                // Strictly aggregate only expense accounts — exclude all transfers.
                guard account.type == .expense else {
                    continue
                }
                guard line.amount.currency == currency else {
                    continue
                }

                let current = totalsByAccountID[account.id] ?? 0
                if line.side == .debit {
                    totalsByAccountID[account.id] = saturatingAdd(current, line.amount.amountMinor)
                } else {
                    totalsByAccountID[account.id] = saturatingSubtract(current, line.amount.amountMinor)
                }
            }
        }

        let positiveTotals = totalsByAccountID.filter { $0.value > 0 }
        guard !positiveTotals.isEmpty else {
            return []
        }

        var totalMinor: Int64 = 0
        for amount in positiveTotals.values {
            totalMinor = saturatingAdd(totalMinor, amount)
        }
        guard totalMinor > 0 else {
            return []
        }

        let totalDecimal = Decimal(totalMinor)

        var slices: [CategorySlicePoint] = positiveTotals.compactMap { accountID, amountMinor in
            guard let account = accountsByID[accountID] else {
                return nil
            }
            let ratio = Decimal(amountMinor) / totalDecimal
            return CategorySlicePoint(
                id: account.id,
                categoryAccountID: account.id,
                categoryName: account.name,
                subtype: account.subtype,
                amountMinor: amountMinor,
                currency: currency,
                shareRatio: ratio
            )
        }

        slices.sort { lhs, rhs in
            if lhs.amountMinor != rhs.amountMinor {
                return lhs.amountMinor > rhs.amountMinor
            }
            if lhs.categoryName != rhs.categoryName {
                return lhs.categoryName < rhs.categoryName
            }
            return lhs.categoryAccountID.uuidString < rhs.categoryAccountID.uuidString
        }

        return slices
    }

    /// Maps monthly cashflow points into visual-only chart bar projections.
    public static func cashflowProjections(
        from points: [MonthlyCashflowPoint]
    ) -> [CashflowBarProjection] {
        points.map(CashflowBarProjection.init(point:))
    }

    /// Maps category slices into visual-only donut projections respecting active selection state.
    public static func donutProjections(
        from slices: [CategorySlicePoint],
        selectedID: UUID?
    ) -> [DonutSliceProjection] {
        let hasAnySelection = selectedID != nil && slices.contains(where: { $0.id == selectedID })
        return slices.map { slice in
            DonutSliceProjection(
                slice: slice,
                isSelected: hasAnySelection && slice.id == selectedID,
                hasAnySelection: hasAnySelection
            )
        }
    }

    /// Generates a concise VoiceOver summary for a monthly cashflow bar chart.
    public static func cashflowAccessibilitySummary(points: [MonthlyCashflowPoint]) -> String {
        guard let first = points.first, let latest = points.last else {
            return "No cashflow data recorded."
        }
        let currency = first.currency
        var totalIncome: Int64 = 0
        var totalExpense: Int64 = 0
        for point in points where point.currency == currency {
            totalIncome = saturatingAdd(totalIncome, point.incomeMinor)
            totalExpense = saturatingAdd(totalExpense, point.expenseMinor)
        }
        let netMinor = saturatingSubtract(totalIncome, totalExpense)
        let incomeText = Money(amountMinor: totalIncome, currency: currency).formattedPlain
        let expenseText = Money(amountMinor: totalExpense, currency: currency).formattedPlain
        let netText = Money(amountMinor: netMinor, currency: currency).formattedPlain
        let monthWord = points.count == 1 ? "month" : "months"
        return "Cashflow over \(points.count) \(monthWord) through \(latest.label) \(latest.year): income \(incomeText), expense \(expenseText), net \(netText)."
    }

    /// Generates a concise VoiceOver summary for an interactive category donut chart.
    public static func donutAccessibilitySummary(
        slices: [CategorySlicePoint],
        selectedID: UUID?
    ) -> String {
        guard !slices.isEmpty else {
            return "No expense categories recorded."
        }
        let target = selectedID.flatMap { id in slices.first(where: { $0.id == id }) } ?? slices[0]
        let amountText = Money(amountMinor: target.amountMinor, currency: target.currency).formattedPlain
        let percent = roundedPercentString(from: target.shareRatio)
        let prefix = (selectedID != nil && target.id == selectedID) ? "Selected" : "Top"
        let categoryWord = slices.count == 1 ? "category" : "categories"
        return "\(prefix) category: \(target.categoryName), \(amountText) (\(percent)%), across \(slices.count) \(categoryWord)."
    }

    // Visual-only conversion helper strictly for SwiftUI Charts coordinate geometry.
    static func visualDouble(amountMinor: Int64, currency: Currency) -> Double {
        let money = Money(amountMinor: amountMinor, currency: currency)
        return NSDecimalNumber(decimal: money.decimalValue).doubleValue
    }

    private static func saturatingAdd(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        if overflow {
            return rhs >= 0 ? Int64.max : Int64.min
        }
        return sum
    }

    private static func saturatingSubtract(_ lhs: Int64, _ rhs: Int64) -> Int64 {
        let (diff, overflow) = lhs.subtractingReportingOverflow(rhs)
        if overflow {
            return rhs <= 0 ? Int64.max : Int64.min
        }
        return diff
    }

    private static func roundedPercentString(from ratio: Decimal) -> String {
        var scaled = ratio * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return NSDecimalString(&rounded, nil)
    }
}
