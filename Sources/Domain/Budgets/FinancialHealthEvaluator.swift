import Foundation
import CoreContracts

/// Pure `Decimal` financial health score calculator computing savings rate, emergency runway,
/// debt-to-asset ratio, budget adherence rate, and a `0...100` composite score.
public enum FinancialHealthEvaluator: Sendable {
    private static let zero = Decimal(0)
    private static let one = Decimal(1)
    private static let savingsTarget = Decimal(sign: .plus, exponent: -2, significand: 20) // 20%
    private static let runwayTargetMonths = Decimal(6)
    private static let savingsWeight = Decimal(30)
    private static let runwayWeight = Decimal(30)
    private static let debtWeight = Decimal(20)
    private static let budgetWeight = Decimal(20)

    /// Evaluates financial health indicators using exact `Decimal` math.
    public static func evaluate(
        monthlyIncomeMinor: Int64,
        monthlyExpenseMinor: Int64,
        liquidAssetsMinor: Int64,
        totalAssetsMinor: Int64,
        totalLiabilitiesMinor: Int64,
        budgetUtilizations: [BudgetUtilization]
    ) -> FinancialHealthMetrics {
        let savingsRate: Decimal
        if monthlyIncomeMinor <= 0 {
            savingsRate = zero
        } else {
            let income = Decimal(monthlyIncomeMinor)
            let expense = Decimal(monthlyExpenseMinor)
            let rawRate = (income - expense) / income
            savingsRate = clamp(rawRate, min: Decimal(-1), max: one)
        }

        let emergencyRunwayMonths: Decimal
        if monthlyExpenseMinor <= 0 {
            emergencyRunwayMonths = zero
        } else {
            let rawRunway = Decimal(liquidAssetsMinor) / Decimal(monthlyExpenseMinor)
            emergencyRunwayMonths = max(zero, rawRunway)
        }

        let debtToAssetRatio: Decimal
        if totalAssetsMinor <= 0 {
            debtToAssetRatio = zero
        } else {
            let rawRatio = Decimal(totalLiabilitiesMinor) / Decimal(totalAssetsMinor)
            debtToAssetRatio = max(zero, rawRatio)
        }

        let budgetAdherenceRate: Decimal
        if budgetUtilizations.isEmpty {
            budgetAdherenceRate = one
        } else {
            let adheredCount = budgetUtilizations.filter { $0.usageRatio <= one }.count
            budgetAdherenceRate = Decimal(adheredCount) / Decimal(budgetUtilizations.count)
        }

        let savingsScore = clamp(savingsRate / savingsTarget, min: zero, max: one) * savingsWeight
        let runwayScore = clamp(emergencyRunwayMonths / runwayTargetMonths, min: zero, max: one) * runwayWeight
        let debtScore = clamp(one - debtToAssetRatio, min: zero, max: one) * debtWeight
        let budgetScore = clamp(budgetAdherenceRate, min: zero, max: one) * budgetWeight

        var rawTotal = savingsScore + runwayScore + debtScore + budgetScore
        var rounded = Decimal()
        NSDecimalRound(&rounded, &rawTotal, 0, .plain)

        let rawInt = decimalToInt(rounded)
        let overallScore = min(100, max(0, rawInt))

        return FinancialHealthMetrics(
            savingsRate: savingsRate,
            emergencyRunwayMonths: emergencyRunwayMonths,
            debtToAssetRatio: debtToAssetRatio,
            budgetAdherenceRate: budgetAdherenceRate,
            overallScore: overallScore
        )
    }

    private static func clamp(_ value: Decimal, min lower: Decimal, max upper: Decimal) -> Decimal {
        if value < lower { return lower }
        if value > upper { return upper }
        return value
    }

    private static func decimalToInt(_ value: Decimal) -> Int {
        var copy = value
        let raw = NSDecimalString(&copy, nil)
        let intString: String
        if let dot = raw.firstIndex(of: ".") {
            intString = String(raw[..<dot])
        } else {
            intString = raw
        }
        return Int(intString) ?? 0
    }
}
