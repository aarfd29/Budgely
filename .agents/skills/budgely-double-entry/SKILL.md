---
name: budgely-double-entry
description: >-
  Implements and validates Budgely's double-entry accounting engine, fixed-point
  Decimal/Int64 minor-unit money types, multi-account transfers (cash, bank,
  e-wallet, savings), immutable reversals, and multi-currency FX snapshots. Use
  whenever creating, modifying, or reviewing ledger logic, balances, transfers,
  budgets math, or split-bill settlements.
---

# Budgely Double-Entry Ledger Skill

Reference blueprint: [`docs/02-DOUBLE-ENTRY-AND-SYNC.md`](../../../docs/02-DOUBLE-ENTRY-AND-SYNC.md).

## Non-Negotiable Rules

1. **Zero-Sum per Currency Leg**: Every posted `JournalEntry` MUST satisfy `SUM(DEBIT amountMinor) == SUM(CREDIT amountMinor)` grouped by `currencyCode`. Reject unbalanced entries with a typed error.
2. **Fixed-Point Arithmetic Only**: Use `Decimal` in domain math and `Int64` minor units for storage (`IDR` exponent `0`, `USD` exponent `2`). Never use `Double` or `Float` for money, fees, taxes, budgets, or FX math.
3. **Immutable Posted Entries**: Never mutate or hard-delete a posted entry or line. Edits/deletions post a compensating reversal (`reversalOfID`) plus an optional replacement entry.
4. **Transfers Are Asset Movements**: Cash ↔ Bank ↔ E-Wallet ↔ Savings debits the destination `ASSET` and credits the source `ASSET`. Only any admin fee posts to `EXPENSE:transfer_fee`.
5. **Derived Balances**: Compute balances from posted `JournalLine` rows using normal balance signs (`ASSET`/`EXPENSE`: `DEBIT - CREDIT`; `LIABILITY`/`EQUITY`/`INCOME`: `CREDIT - DEBIT`).
6. **FX Snapshots**: Store `baseCurrencyCode`, `baseAmountMinor`, and `fxRate` at posting time so historical reports never drift.

## Implementation Steps

1. Define/reuse `Money` (`amountMinor: Int64`, `currencyCode: String`, `exponent: Int`) with overflow-checked math (`addingReportingOverflow` / `Decimal`).
2. Model accounts with explicit `AccountType` (`asset`, `liability`, `equity`, `income`, `expense`) and `AccountSubtype` (`cash`, `bank`, `ewallet`, `savings`, `emergencyFund`, `receivable`, `payable`, `creditCard`, etc.).
3. Route all postings through a single `LedgerEngine.post(_ draft: JournalDraft)` validator that checks:
   - `lines.count >= 2`
   - every `amountMinor > 0`
   - zero-sum balance per currency
   - valid `idempotencyKey` (`UUIDv7`)
4. For multi-person split bills or loans, route participant shares to `ASSET:receivable` or `LIABILITY:payable` accounts and handle remainder distribution deterministically (zero lost minor units).

## Verification Checklist

- [ ] Unit tests cover Expense, Income, Transfer with admin fee, Reversal, Multi-Currency FX, Split Bill with remainder (e.g., `Rp 100.000 / 3`), and Utang-Piutang settlement.
- [ ] Property/invariant check confirms `SUM(DEBIT) == SUM(CREDIT)` after every test sequence.
- [ ] `rg '\b(Double|Float)\b' Sources/Ledger` returns zero monetary declarations.
- [ ] Transfer tests assert net worth changes only by admin fee and `totalExpense` excludes principal.
