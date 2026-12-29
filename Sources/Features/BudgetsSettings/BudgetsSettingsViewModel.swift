import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyBudgets

/// Evaluated budget row combining rule metadata, category label, and fixed-point utilization.
public struct EvaluatedBudgetRow: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let rule: BudgetRuleDTO
    public let categoryName: String
    public let utilization: BudgetUtilization

    public init(id: UUID, rule: BudgetRuleDTO, categoryName: String, utilization: BudgetUtilization) {
        self.id = id
        self.rule = rule
        self.categoryName = categoryName
        self.utilization = utilization
    }
}

/// Savings or emergency fund target displayed on Tab 4.
public struct SavingsGoalSummary: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let title: String
    public let currentMinor: Int64
    public let targetMinor: Int64
    public let currency: Currency

    public init(id: UUID, title: String, currentMinor: Int64, targetMinor: Int64, currency: Currency) {
        self.id = id
        self.title = title
        self.currentMinor = currentMinor
        self.targetMinor = targetMinor
        self.currency = currency
    }

    public var progressRatio: Decimal {
        guard targetMinor > 0 else { return 0 }
        return Decimal(max(0, currentMinor)) / Decimal(targetMinor)
    }
}

/// Recurring bill reminder item displayed on Tab 4.
public struct RecurringBillSummary: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let title: String
    public let amount: Money
    public let dueDayOfMonth: Int
    public let isPaidThisCycle: Bool

    public init(id: UUID, title: String, amount: Money, dueDayOfMonth: Int, isPaidThisCycle: Bool = false) {
        self.id = id
        self.title = title
        self.amount = amount
        self.dueDayOfMonth = dueDayOfMonth
        self.isPaidThisCycle = isPaidThisCycle
    }
}

/// Pure-`Foundation` ViewModel driving Tab 4 (Budgets & Settings).
@MainActor
public final class BudgetsSettingsViewModel {
    public var selectedPeriod: BudgetPeriod
    public private(set) var budgetRows: [EvaluatedBudgetRow] = []
    public var savingsGoals: [SavingsGoalSummary] = []
    public var recurringBills: [RecurringBillSummary] = []
    public var syncState: SyncBannerState = .idle
    public var isBalanceHidden: Bool
    public var biometricEnabled: Bool
    public var localeMode: BudgelyLocaleMode
    public var colorSchemeMode: BudgelyColorSchemeMode
    public private(set) var lastErrorMessage: String?

    public init(
        selectedPeriod: BudgetPeriod = .monthly,
        isBalanceHidden: Bool = false,
        biometricEnabled: Bool = true,
        localeMode: BudgelyLocaleMode = .idID,
        colorSchemeMode: BudgelyColorSchemeMode = .light
    ) {
        self.selectedPeriod = selectedPeriod
        self.isBalanceHidden = isBalanceHidden
        self.biometricEnabled = biometricEnabled
        self.localeMode = localeMode
        self.colorSchemeMode = colorSchemeMode
    }

    public var maxBudgetUsageRatio: Decimal {
        budgetRows.map(\.utilization.usageRatio).max() ?? 0
    }

    public var budgetUtilizations: [BudgetUtilization] {
        budgetRows.map(\.utilization)
    }

    public func toggleBalanceHidden() {
        isBalanceHidden.toggle()
    }

    public func toggleBiometricEnabled() {
        biometricEnabled.toggle()
    }

    public func setLocaleMode(_ mode: BudgelyLocaleMode) {
        localeMode = mode
    }

    public func setColorSchemeMode(_ mode: BudgelyColorSchemeMode) {
        colorSchemeMode = mode
    }

    /// Evaluates active budget rules matching `selectedPeriod` via `BudgetEvaluator`.
    public func refreshBudgets(
        rules: [BudgetRuleDTO],
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        from: Date,
        to: Date
    ) {
        lastErrorMessage = nil
        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var evaluated: [EvaluatedBudgetRow] = []
        for rule in rules where rule.period == selectedPeriod {
            do {
                let utilization = try BudgetEvaluator.evaluate(
                    rule: rule,
                    accounts: accounts,
                    entries: entries,
                    from: from,
                    to: to
                )
                let categoryName = accountsByID[rule.categoryAccountID]?.name ?? "Kategori"
                evaluated.append(
                    EvaluatedBudgetRow(
                        id: rule.id,
                        rule: rule,
                        categoryName: categoryName,
                        utilization: utilization
                    )
                )
            } catch {
                lastErrorMessage = "Sebagian anggaran gagal dievaluasi."
            }
        }
        budgetRows = evaluated.sorted { $0.utilization.usageRatio > $1.utilization.usageRatio }
    }

    /// Evaluates rules directly against pre-computed spent totals (useful for deterministic previews/tests).
    public func evaluateExplicitBudgets(
        rulesWithSpent: [(rule: BudgetRuleDTO, categoryName: String, spentMinor: Int64)]
    ) throws {
        lastErrorMessage = nil
        var evaluated: [EvaluatedBudgetRow] = []
        for item in rulesWithSpent where item.rule.period == selectedPeriod {
            let utilization = try BudgetEvaluator.evaluate(
                rule: item.rule,
                spentMinor: item.spentMinor
            )
            evaluated.append(
                EvaluatedBudgetRow(
                    id: item.rule.id,
                    rule: item.rule,
                    categoryName: item.categoryName,
                    utilization: utilization
                )
            )
        }
        budgetRows = evaluated.sorted { $0.utilization.usageRatio > $1.utilization.usageRatio }
    }
}
