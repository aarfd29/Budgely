import XCTest
import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyBudgets

final class BudgetAndHealthTests: XCTestCase {
    private let userID = UUIDv7.generate()
    private let t0 = Date(timeIntervalSince1970: 1_735_300_000)

    private func makeRule(
        categoryID: UUID = UUIDv7.generate(),
        period: BudgetPeriod = .monthly,
        limitMinor: Int64 = 1_000_000,
        rolloverEnabled: Bool = false,
        previousUnspentMinor: Int64 = 0
    ) -> BudgetRuleDTO {
        BudgetRuleDTO(
            id: UUIDv7.generate(),
            userID: userID,
            categoryAccountID: categoryID,
            period: period,
            limit: Money(amountMinor: limitMinor, currency: .idr),
            rolloverEnabled: rolloverEnabled,
            previousPeriodUnspentMinor: previousUnspentMinor
        )
    }

    func testBudgetThresholdTransitionsAcrossPeriods() throws {
        let weekly = makeRule(period: .weekly, limitMinor: 1_000_000)
        let healthy = try BudgetEvaluator.evaluate(rule: weekly, spentMinor: 699_999)
        XCTAssertEqual(healthy.status, .healthy)
        XCTAssertEqual(healthy.remainingMinor, 300_001)

        let monthly = makeRule(period: .monthly, limitMinor: 1_000_000)
        let cautionStart = try BudgetEvaluator.evaluate(rule: monthly, spentMinor: 700_000)
        XCTAssertEqual(cautionStart.status, .caution)
        XCTAssertEqual(cautionStart.usageRatio, Decimal(sign: .plus, exponent: -2, significand: 70))

        let cautionEnd = try BudgetEvaluator.evaluate(rule: monthly, spentMinor: 899_999)
        XCTAssertEqual(cautionEnd.status, .caution)

        let yearly = makeRule(period: .yearly, limitMinor: 1_000_000)
        let dangerStart = try BudgetEvaluator.evaluate(rule: yearly, spentMinor: 900_000)
        XCTAssertEqual(dangerStart.status, .danger)

        let dangerExact = try BudgetEvaluator.evaluate(rule: yearly, spentMinor: 1_000_000)
        XCTAssertEqual(dangerExact.status, .danger)
        XCTAssertEqual(dangerExact.remainingMinor, 0)

        let exceeded = try BudgetEvaluator.evaluate(rule: yearly, spentMinor: 1_000_001)
        XCTAssertEqual(exceeded.status, .exceeded)
        XCTAssertEqual(exceeded.remainingMinor, -1)
    }

    func testBudgetRolloverMath() throws {
        let withRollover = makeRule(limitMinor: 1_000_000, rolloverEnabled: true, previousUnspentMinor: 250_000)
        let util = try BudgetEvaluator.evaluate(rule: withRollover, spentMinor: 800_000)
        XCTAssertEqual(util.rolloverMinor, 250_000)
        XCTAssertEqual(util.effectiveLimitMinor, 1_250_000)
        XCTAssertEqual(util.remainingMinor, 450_000)
        // 800,000 / 1,250,000 = 0.64 -> healthy
        XCTAssertEqual(util.usageRatio, Decimal(sign: .plus, exponent: -2, significand: 64))
        XCTAssertEqual(util.status, .healthy)

        let negativePrevious = makeRule(limitMinor: 1_000_000, rolloverEnabled: true, previousUnspentMinor: -100_000)
        let clamped = try BudgetEvaluator.evaluate(rule: negativePrevious, spentMinor: 500_000)
        XCTAssertEqual(clamped.rolloverMinor, 0)
        XCTAssertEqual(clamped.effectiveLimitMinor, 1_000_000)

        let disabled = makeRule(limitMinor: 1_000_000, rolloverEnabled: false, previousUnspentMinor: 250_000)
        let ignored = try BudgetEvaluator.evaluate(rule: disabled, spentMinor: 800_000)
        XCTAssertEqual(ignored.rolloverMinor, 0)
        XCTAssertEqual(ignored.status, .caution)
    }

    func testBudgetLedgerIntegrationRespectsPeriodAndReversals() async throws {
        let engine = LedgerEngine()
        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA", type: .asset, subtype: .bank, currency: .idr)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Food", type: .expense, subtype: .food, currency: .idr)
        try await engine.registerAccount(bca)
        try await engine.registerAccount(food)

        let e1 = try await engine.post(JournalBuilders.expense(
            userID: userID,
            occurredAt: t0,
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 400_000, currency: .idr)
        ))
        _ = try await engine.post(JournalBuilders.expense(
            userID: userID,
            occurredAt: t0.addingTimeInterval(60),
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 350_000, currency: .idr)
        ))
        // Reverse e1 inside the period -> net spent should be 350,000
        _ = try await engine.reverse(
            entryID: e1.id,
            idempotencyKey: UUIDv7.generate(),
            occurredAt: t0.addingTimeInterval(120),
            memo: "Cancel e1"
        )
        // Out-of-window expense ignored
        _ = try await engine.post(JournalBuilders.expense(
            userID: userID,
            occurredAt: t0.addingTimeInterval(100_000),
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 500_000, currency: .idr)
        ))

        let rule = makeRule(categoryID: food.id, limitMinor: 500_000)
        let util = try BudgetEvaluator.evaluate(
            rule: rule,
            accounts: [bca, food],
            entries: await engine.allEntries(),
            from: t0,
            to: t0.addingTimeInterval(3_600)
        )
        XCTAssertEqual(util.spentMinor, 350_000)
        XCTAssertEqual(util.remainingMinor, 150_000)
        XCTAssertEqual(util.status, .caution)
    }

    func testFinancialHealthEvaluatorScenariosAndBounds() throws {
        let healthyBudget = try BudgetEvaluator.evaluate(rule: makeRule(limitMinor: 1_000_000), spentMinor: 500_000)
        let exceededBudget = try BudgetEvaluator.evaluate(rule: makeRule(limitMinor: 1_000_000), spentMinor: 1_200_000)

        let excellent = FinancialHealthEvaluator.evaluate(
            monthlyIncomeMinor: 10_000_000,
            monthlyExpenseMinor: 7_000_000,
            liquidAssetsMinor: 50_000_000,
            totalAssetsMinor: 100_000_000,
            totalLiabilitiesMinor: 0,
            budgetUtilizations: [healthyBudget]
        )
        XCTAssertEqual(excellent.savingsRate, Decimal(sign: .plus, exponent: -1, significand: 3))
        XCTAssertEqual(excellent.debtToAssetRatio, Decimal(0))
        XCTAssertEqual(excellent.budgetAdherenceRate, Decimal(1))
        XCTAssertEqual(excellent.overallScore, 100)

        let stressed = FinancialHealthEvaluator.evaluate(
            monthlyIncomeMinor: 5_000_000,
            monthlyExpenseMinor: 6_000_000,
            liquidAssetsMinor: 0,
            totalAssetsMinor: 10_000_000,
            totalLiabilitiesMinor: 12_000_000,
            budgetUtilizations: [exceededBudget]
        )
        XCTAssertEqual(stressed.overallScore, 0)

        let balanced = FinancialHealthEvaluator.evaluate(
            monthlyIncomeMinor: 10_000_000,
            monthlyExpenseMinor: 9_000_000,
            liquidAssetsMinor: 27_000_000,   // 3 months runway -> 15 pts
            totalAssetsMinor: 100_000_000,
            totalLiabilitiesMinor: 50_000_000, // 0.5 debt/asset -> 10 pts
            budgetUtilizations: [healthyBudget, exceededBudget] // 0.5 adherence -> 10 pts
        )
        // Savings rate = 10% (half of 20% target) -> 15 pts; total = 15 + 15 + 10 + 10 = 50
        XCTAssertEqual(balanced.overallScore, 50)

        let zeroCase = FinancialHealthEvaluator.evaluate(
            monthlyIncomeMinor: 0,
            monthlyExpenseMinor: 0,
            liquidAssetsMinor: 0,
            totalAssetsMinor: 0,
            totalLiabilitiesMinor: 0,
            budgetUtilizations: []
        )
        XCTAssertEqual(zeroCase.savingsRate, Decimal(0))
        XCTAssertEqual(zeroCase.emergencyRunwayMonths, Decimal(0))
        XCTAssertEqual(zeroCase.debtToAssetRatio, Decimal(0))
        XCTAssertEqual(zeroCase.budgetAdherenceRate, Decimal(1))
        XCTAssertEqual(zeroCase.overallScore, 40) // 0 + 0 + 20 (zero debt) + 20 (empty budgets)
    }

    func testBudgetEvaluatorRejectsInvalidDateRangeAndCurrencyMismatch() {
        let foodUSD = AccountDTO(
            id: UUIDv7.generate(),
            userID: userID,
            name: "Food USD",
            type: .expense,
            subtype: .food,
            currency: .usd
        )
        let ruleIDR = makeRule(categoryID: foodUSD.id, limitMinor: 500_000)

        XCTAssertThrowsError(
            try BudgetEvaluator.evaluate(
                rule: ruleIDR,
                accounts: [foodUSD],
                entries: [],
                from: t0.addingTimeInterval(60),
                to: t0
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .invalidDateRange(from: t0.addingTimeInterval(60), to: t0))
        }

        XCTAssertThrowsError(
            try BudgetEvaluator.evaluate(
                rule: ruleIDR,
                accounts: [foodUSD],
                entries: [],
                from: t0,
                to: t0.addingTimeInterval(60)
            )
        ) { error in
            XCTAssertEqual(error as? LedgerError, .currencyMismatch(expected: "IDR", actual: "USD"))
        }
    }
}
