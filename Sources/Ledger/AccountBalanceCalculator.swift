import Foundation
import CoreContracts

/// Pure, derived accounting calculators operating on immutable `PostedJournalEntry` histories.
///
/// Balances are never stored as mutable fields on accounts; they are always derived from
/// posted journal lines (including both original and compensating reversal entries).
public enum AccountBalanceCalculator: Sendable {
    /// Computes the derived balance for `account` up to an optional `asOf` timestamp using
    /// `account.type.normalBalance`.
    ///
    /// Both original entries and their compensating reversal entries are summed so that
    /// reversed pairs cancel deterministically to zero for `asOf >= reversal.occurredAt`.
    public static func balance(
        for account: AccountDTO,
        entries: [PostedJournalEntry],
        asOf: Date? = nil
    ) throws -> Money {
        var totalDebits: Int64 = 0
        var totalCredits: Int64 = 0

        for entry in entries {
            if let cutoff = asOf, entry.occurredAt > cutoff {
                continue
            }
            for line in entry.lines where line.accountID == account.id {
                guard line.amount.currency == account.currency else {
                    throw LedgerError.currencyMismatch(
                        expected: account.currency.code,
                        actual: line.amount.currency.code
                    )
                }
                switch line.side {
                case .debit:
                    let (sum, overflow) = totalDebits.addingReportingOverflow(line.amount.amountMinor)
                    guard !overflow else { throw LedgerError.arithmeticOverflow }
                    totalDebits = sum
                case .credit:
                    let (sum, overflow) = totalCredits.addingReportingOverflow(line.amount.amountMinor)
                    guard !overflow else { throw LedgerError.arithmeticOverflow }
                    totalCredits = sum
                }
            }
        }

        let netMinor: Int64
        let overflow: Bool
        switch account.type.normalBalance {
        case .debit:
            (netMinor, overflow) = totalDebits.subtractingReportingOverflow(totalCredits)
        case .credit:
            (netMinor, overflow) = totalCredits.subtractingReportingOverflow(totalDebits)
        }
        guard !overflow else { throw LedgerError.arithmeticOverflow }

        return Money(amountMinor: netMinor, currency: account.currency)
    }

    /// Computes total net worth (`SUM(ASSET) - SUM(LIABILITY)`) in `baseCurrency` using each
    /// line's immutable `fxSnapshot.baseAmountMinor`.
    ///
    /// By default, lines referencing accounts outside the provided `accounts` slice are ignored
    /// to support scoped queries; pass `requireAllAccounts: true` to reject unknown accounts.
    public static func netWorth(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        baseCurrency: Currency,
        asOf: Date? = nil,
        requireAllAccounts: Bool = false
    ) throws -> Money {
        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var totalAssetsMinor: Int64 = 0
        var totalLiabilitiesMinor: Int64 = 0

        for entry in entries {
            if let cutoff = asOf, entry.occurredAt > cutoff {
                continue
            }
            for line in entry.lines {
                guard let account = accountsByID[line.accountID] else {
                    if requireAllAccounts {
                        throw LedgerError.unknownAccount(line.accountID)
                    }
                    continue
                }
                guard account.type == .asset || account.type == .liability else {
                    continue
                }
                guard line.fxSnapshot.baseCurrency == baseCurrency else {
                    throw LedgerError.currencyMismatch(
                        expected: baseCurrency.code,
                        actual: line.fxSnapshot.baseCurrency.code
                    )
                }

                let baseMinor = line.fxSnapshot.baseAmountMinor
                switch account.type {
                case .asset:
                    let updated: Int64
                    let overflow: Bool
                    if line.side == .debit {
                        (updated, overflow) = totalAssetsMinor.addingReportingOverflow(baseMinor)
                    } else {
                        (updated, overflow) = totalAssetsMinor.subtractingReportingOverflow(baseMinor)
                    }
                    guard !overflow else { throw LedgerError.arithmeticOverflow }
                    totalAssetsMinor = updated

                case .liability:
                    let updated: Int64
                    let overflow: Bool
                    if line.side == .credit {
                        (updated, overflow) = totalLiabilitiesMinor.addingReportingOverflow(baseMinor)
                    } else {
                        (updated, overflow) = totalLiabilitiesMinor.subtractingReportingOverflow(baseMinor)
                    }
                    guard !overflow else { throw LedgerError.arithmeticOverflow }
                    totalLiabilitiesMinor = updated

                default:
                    break
                }
            }
        }

        let (netMinor, overflow) = totalAssetsMinor.subtractingReportingOverflow(totalLiabilitiesMinor)
        guard !overflow else { throw LedgerError.arithmeticOverflow }

        return Money(amountMinor: netMinor, currency: baseCurrency)
    }

    /// Aggregates `INCOME` (`CREDIT - DEBIT`) and `EXPENSE` (`DEBIT - CREDIT`) strictly within
    /// `[from, to]`. Asset-to-asset transfers never affect income or expense totals.
    ///
    /// By default, lines referencing accounts outside the provided `accounts` slice are ignored
    /// to support scoped queries; pass `requireAllAccounts: true` to reject unknown accounts.
    public static func cashflowSummary(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        from: Date,
        to: Date,
        baseCurrency: Currency,
        requireAllAccounts: Bool = false
    ) throws -> CashflowSummary {
        guard from <= to else {
            throw LedgerError.invalidDateRange(from: from, to: to)
        }

        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var totalIncomeMinor: Int64 = 0
        var totalExpenseMinor: Int64 = 0

        for entry in entries {
            guard entry.occurredAt >= from && entry.occurredAt <= to else {
                continue
            }
            for line in entry.lines {
                guard let account = accountsByID[line.accountID] else {
                    if requireAllAccounts {
                        throw LedgerError.unknownAccount(line.accountID)
                    }
                    continue
                }
                guard account.type == .income || account.type == .expense else {
                    continue
                }
                guard line.fxSnapshot.baseCurrency == baseCurrency else {
                    throw LedgerError.currencyMismatch(
                        expected: baseCurrency.code,
                        actual: line.fxSnapshot.baseCurrency.code
                    )
                }

                let baseMinor = line.fxSnapshot.baseAmountMinor
                switch account.type {
                case .income:
                    let updated: Int64
                    let overflow: Bool
                    if line.side == .credit {
                        (updated, overflow) = totalIncomeMinor.addingReportingOverflow(baseMinor)
                    } else {
                        (updated, overflow) = totalIncomeMinor.subtractingReportingOverflow(baseMinor)
                    }
                    guard !overflow else { throw LedgerError.arithmeticOverflow }
                    totalIncomeMinor = updated

                case .expense:
                    let updated: Int64
                    let overflow: Bool
                    if line.side == .debit {
                        (updated, overflow) = totalExpenseMinor.addingReportingOverflow(baseMinor)
                    } else {
                        (updated, overflow) = totalExpenseMinor.subtractingReportingOverflow(baseMinor)
                    }
                    guard !overflow else { throw LedgerError.arithmeticOverflow }
                    totalExpenseMinor = updated

                default:
                    break
                }
            }
        }

        return CashflowSummary(
            baseCurrency: baseCurrency,
            periodStart: from,
            periodEnd: to,
            totalIncomeMinor: totalIncomeMinor,
            totalExpenseMinor: totalExpenseMinor
        )
    }

    /// Verifies both per-entry and global zero-sum trial balance invariants grouped by
    /// line currency code AND immutable FX `baseCurrency` code, plus identity FX consistency.
    public static func verifyZeroSumTrialBalance(entries: [PostedJournalEntry]) throws {
        var globalDebits: [String: Int64] = [:]
        var globalCredits: [String: Int64] = [:]
        var globalBaseDebits: [String: Int64] = [:]
        var globalBaseCredits: [String: Int64] = [:]

        for entry in entries {
            guard entry.lines.count >= 2 else {
                throw LedgerError.insufficientLines
            }

            var entryDebits: [String: Int64] = [:]
            var entryCredits: [String: Int64] = [:]
            var entryBaseDebits: [String: Int64] = [:]
            var entryBaseCredits: [String: Int64] = [:]

            for line in entry.lines {
                guard line.amount.amountMinor > 0 else {
                    throw LedgerError.nonPositiveAmount
                }

                try LedgerEngine.validateFXSnapshot(line.fxSnapshot, lineAmount: line.amount)

                let code = line.amount.currency.code
                let baseCode = line.fxSnapshot.baseCurrency.code
                switch line.side {
                case .debit:
                    entryDebits[code] = try LedgerEngine.checkedAdd(
                        entryDebits[code] ?? 0,
                        line.amount.amountMinor
                    )
                    globalDebits[code] = try LedgerEngine.checkedAdd(
                        globalDebits[code] ?? 0,
                        line.amount.amountMinor
                    )
                    entryBaseDebits[baseCode] = try LedgerEngine.checkedAdd(
                        entryBaseDebits[baseCode] ?? 0,
                        line.fxSnapshot.baseAmountMinor
                    )
                    globalBaseDebits[baseCode] = try LedgerEngine.checkedAdd(
                        globalBaseDebits[baseCode] ?? 0,
                        line.fxSnapshot.baseAmountMinor
                    )

                case .credit:
                    entryCredits[code] = try LedgerEngine.checkedAdd(
                        entryCredits[code] ?? 0,
                        line.amount.amountMinor
                    )
                    globalCredits[code] = try LedgerEngine.checkedAdd(
                        globalCredits[code] ?? 0,
                        line.amount.amountMinor
                    )
                    entryBaseCredits[baseCode] = try LedgerEngine.checkedAdd(
                        entryBaseCredits[baseCode] ?? 0,
                        line.fxSnapshot.baseAmountMinor
                    )
                    globalBaseCredits[baseCode] = try LedgerEngine.checkedAdd(
                        globalBaseCredits[baseCode] ?? 0,
                        line.fxSnapshot.baseAmountMinor
                    )
                }
            }

            try LedgerEngine.assertZeroSum(debits: entryDebits, credits: entryCredits)
            try LedgerEngine.assertZeroSum(debits: entryBaseDebits, credits: entryBaseCredits)
        }

        try LedgerEngine.assertZeroSum(debits: globalDebits, credits: globalCredits)
        try LedgerEngine.assertZeroSum(debits: globalBaseDebits, credits: globalBaseCredits)
    }
}
