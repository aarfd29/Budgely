import Foundation
import CoreContracts
import BudgelyLedger

/// Pure fixed-point budget utilization evaluator using `Int64` minor units and exact `Decimal` ratios.
public enum BudgetEvaluator: Sendable {
    private static let cautionThreshold = Decimal(sign: .plus, exponent: -2, significand: 70) // 0.70
    private static let dangerThreshold = Decimal(sign: .plus, exponent: -2, significand: 90)  // 0.90
    private static let exceededThreshold = Decimal(1)                                         // 1.00

    /// Evaluates a budget rule against an explicit non-negative `spentMinor` total.
    public static func evaluate(
        rule: BudgetRuleDTO,
        spentMinor: Int64
    ) throws -> BudgetUtilization {
        guard rule.limit.amountMinor > 0 else {
            throw LedgerError.nonPositiveAmount
        }
        guard spentMinor >= 0 else {
            throw LedgerError.nonPositiveAmount
        }

        let rolloverMinor: Int64 = rule.rolloverEnabled ? max(0, rule.previousPeriodUnspentMinor) : 0
        let (effectiveLimitMinor, limitOverflow) = rule.limit.amountMinor.addingReportingOverflow(rolloverMinor)
        guard !limitOverflow, effectiveLimitMinor > 0 else {
            throw LedgerError.arithmeticOverflow
        }

        let (remainingMinor, remainingOverflow) = effectiveLimitMinor.subtractingReportingOverflow(spentMinor)
        guard !remainingOverflow else {
            throw LedgerError.arithmeticOverflow
        }

        let usageRatio = Decimal(spentMinor) / Decimal(effectiveLimitMinor)

        let status: BudgetStatus
        if usageRatio < cautionThreshold {
            status = .healthy
        } else if usageRatio < dangerThreshold {
            status = .caution
        } else if usageRatio <= exceededThreshold {
            status = .danger
        } else {
            status = .exceeded
        }

        return BudgetUtilization(
            ruleID: rule.id,
            currency: rule.limit.currency,
            spentMinor: spentMinor,
            baseLimitMinor: rule.limit.amountMinor,
            rolloverMinor: rolloverMinor,
            effectiveLimitMinor: effectiveLimitMinor,
            remainingMinor: remainingMinor,
            usageRatio: usageRatio,
            status: status
        )
    }

    /// Evaluates a budget rule directly from posted expense lines inside `[from, to]`.
    public static func evaluate(
        rule: BudgetRuleDTO,
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        from: Date,
        to: Date
    ) throws -> BudgetUtilization {
        guard from <= to else {
            throw LedgerError.invalidDateRange(from: from, to: to)
        }
        guard let categoryAccount = accounts.first(where: { $0.id == rule.categoryAccountID }) else {
            throw LedgerError.unknownAccount(rule.categoryAccountID)
        }
        guard categoryAccount.type == .expense else {
            throw LedgerError.invalidAccountType(expected: .expense, actual: categoryAccount.type)
        }
        guard categoryAccount.currency == rule.limit.currency else {
            throw LedgerError.currencyMismatch(
                expected: rule.limit.currency.code,
                actual: categoryAccount.currency.code
            )
        }

        var netSpentMinor: Int64 = 0
        for entry in entries {
            guard entry.occurredAt >= from && entry.occurredAt <= to else {
                continue
            }
            for line in entry.lines where line.accountID == rule.categoryAccountID {
                guard line.amount.currency == rule.limit.currency else {
                    throw LedgerError.currencyMismatch(
                        expected: rule.limit.currency.code,
                        actual: line.amount.currency.code
                    )
                }
                let updated: Int64
                let overflow: Bool
                if line.side == .debit {
                    (updated, overflow) = netSpentMinor.addingReportingOverflow(line.amount.amountMinor)
                } else {
                    (updated, overflow) = netSpentMinor.subtractingReportingOverflow(line.amount.amountMinor)
                }
                guard !overflow else {
                    throw LedgerError.arithmeticOverflow
                }
                netSpentMinor = updated
            }
        }

        let spentMinor = max(0, netSpentMinor)
        return try evaluate(rule: rule, spentMinor: spentMinor)
    }
}
