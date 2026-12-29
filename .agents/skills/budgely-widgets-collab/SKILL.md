---
name: budgely-widgets-collab
description: >-
  Builds Budgely's WidgetKit extensions (Home Screen Small/Medium/Large, Lock
  Screen accessories, Interactive Quick-Add AppIntents via App Groups), Split
  Bill calculator, Utang-Piutang (receivables/payables) ledger integration, and
  CSV/PDF/encrypted JSON exports. Use whenever working on widgets, App Groups,
  split bills, debts, or data exports.
---

# Budgely Collaboration, Export & WidgetKit Skill

Reference blueprint: [`docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md`](../../../docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md).

## Part A — Split Bill & Utang-Piutang

1. Support all 4 split modes: `equal`, `exact`, `percent`, and `itemized` (with proportional tax `PPN`, service charge, and discount).
2. Enforce exact integer conservation: `SUM(participant.owedMinor) == totalMinor` with deterministic remainder distribution (never drop Rp 1).
3. Post shared expenses cleanly through `LedgerEngine`:
   - When I pay → `EXPENSE:*` (my share) + `ASSET:Receivable:<Person>` (others' shares) vs `ASSET:<Account>` (total).
   - When friend pays → `EXPENSE:*` (my share) vs `LIABILITY:Payable:<Person>`.
   - Settlement moves between `ASSET:<Account>` and `Receivable`/`Payable` — never double-counts expenses.

## Part B — Exports & Backups

1. **CSV**: RFC-4180 UTF-8 with BOM; sanitize any cell starting with `=`, `+`, `-`, `@`, `\t`, or `\r` by prefixing `'` to prevent spreadsheet formula injection.
2. **PDF**: On-device `UIGraphicsPDFRenderer` / SwiftUI `ImageRenderer` vector monthly/yearly report.
3. **Encrypted JSON**: AES-GCM encryption via `CryptoKit` with passphrase-derived key and schema version header (`backupVersion: 1`).

## Part C — WidgetKit & Interactive Quick Add

1. Share a lightweight read-optimized `WidgetSnapshot` JSON through App Group (`group.com.budgely.app`) so widget memory stays well under Apple's extension limits.
2. Implement `systemSmall` (Balance & Today Spend + 3D mood), `systemMedium` (Top Accounts + Budget Bar + Quick Add), `systemLarge` (Balance + Recent + 3 preset Interactive `AppIntent` buttons), `accessoryCircular` (Budget Ring), and `accessoryRectangular` (Cashflow Glance).
3. Call `WidgetCenter.shared.reloadTimelines(ofKind:)` only when a ledger entry commits or sync finishes — never on every UI keystroke.
4. Respect Lock Screen privacy (`privacySensitive()` + user setting to mask amounts when locked).

## Verification Checklist

- [ ] Split bill unit tests verify `Rp 100.000 / 3` sums to exactly `100000` with deterministic remainder.
- [ ] CSV export test verifies formula-injection payloads (e.g., `=SUM(A1)`) are escaped.
- [ ] Encrypted backup round-trip test restores exact accounts and balanced journal lines; wrong passphrase fails cleanly.
- [ ] Interactive widget `AppIntent` queues balanced outbox entry via App Group without exceeding memory limit.
- [ ] Lock Screen widget masks nominal values when privacy mode is enabled.
