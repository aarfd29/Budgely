# ADR-0005: Exports, Encrypted Backups, WidgetKit & App Group Architecture

- **Status**: Accepted
- **Date**: 2026-12-29
- **Decider**: `budgely-architect` (Sprint 5, Wave 0)
- **Related Blueprints**: [`AGENTS.md`](../../AGENTS.md), [`docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md`](../04-AUTO-CAPTURE-COLLAB-WIDGETS.md), [`ADR-0001`](./ADR-0001-modular-swiftpm-architecture.md), [`ADR-0002`](./ADR-0002-local-first-outbox-and-rls.md), [`ADR-0004`](./ADR-0004-auto-capture-and-collaboration.md)

## Context

Sprint 5 completes Budgely's portable data export suite (CSV, PDF, encrypted JSON backup), App Group bridge (`group.com.budgely.app`), Home Screen & Lock Screen WidgetKit catalog, and interactive quick-log `AppIntent` actions. All components must satisfy:

1. Spreadsheet formula-injection defense, deterministic PDF vector output, and authenticated encryption with zero `Double`/`Float` money math.
2. Zero auth tokens, CVVs, or full PANs inside App Group snapshots or backup payloads.
3. Strict compliance with Apple's WidgetKit timeline reload budget and Lock Screen privacy masking.
4. Full build and test parity on both **Linux Swift 6 CI** (`swift:6.0`) and **macOS/iOS Xcode**.

## Decision

### 1. RFC-4180 CSV Export with Formula-Injection Neutralization

- Supports both `CSVExportMode.humanFriendly` and `.doubleEntryAccountant` (preserving every debit/credit journal line and `FXSnapshot`).
- Emits UTF-8 with BOM (`\u{FEFF}`) and CRLF (`\r\n`) row terminators for clean rendering in Excel and Google Sheets.
- Any textual cell whose trimmed or raw leading character is `=`, `+`, `-`, `@`, `\t`, or `\r` is prefixed with a single apostrophe (`'`) **before** RFC-4180 quoting so spreadsheet engines never execute injected formulas (memo, merchant, category name, account name).
- Monetary amounts format directly from `Int64` minor units / `Decimal` — never via `Double`.

### 2. Deterministic Vector PDF Report (`%PDF-1.4` + iOS `UIGraphicsPDFRenderer`)

- `PDFReportModel` supplies pre-aggregated totals, `PDFCategoryRow` (`shareRatio: Decimal`), and `PDFBudgetAdherenceRow` (`usageRatio: Decimal`, `status: BudgetStatus`).
- On Linux CI (`#else`), a deterministic pure-`Foundation` `%PDF-1.4` writer emits valid vector text, bars, and byte-offset `xref` tables with strict PDF string escaping (`(`, `)`, `\`) so structural PDF tests pass headlessly.
- On iOS (`#if canImport(UIKit)`), `UIGraphicsPDFRenderer` can render the rich styled report directly from the identical `PDFReportModel`.

### 3. Authenticated Encrypted JSON Backup (`PBKDF2-HMAC-SHA256` + `AES-256-GCM`)

- `BackupPayloadV1` exports accounts, immutable posted journal entries, budget rules, **masked-only** `VirtualCardMetadataDTO` (zero full PANs, zero CVV/CVC), and split groups.
- Enforces passphrase strength (`ExportError.weakPassphrase(minLength:)`) before deriving a 256-bit key via **RFC 2898 PBKDF2-HMAC-SHA256** (`kdfIterations`, random salt stored as `saltBase64`).
- Encrypts JSON bytes with **FIPS-197 AES-256-GCM** (random 96-bit nonce, 128-bit authentication tag) encapsulated inside `EncryptedBackupEnvelope`.
- On Apple platforms (`#if canImport(CryptoKit)`), encryption uses `CryptoKit.AES.GCM` (with `CommonCrypto` / HMAC-SHA256 PBKDF2). On Linux CI (`#else`), a bit-identical pure-Swift **RFC 2898 PBKDF2-HMAC-SHA256 + FIPS-197 AES-256-GCM** fallback ensures round-trip interoperability and NIST/RFC test vector compliance across platforms.
- Tampered ciphertexts, nonces, salts, or wrong passphrases fail closed with `ExportError.decryptionAuthenticationFailed` — never returning partial plaintext.

### 4. App Group (`group.com.budgely.app`) Snapshot & Pending Queue Architecture

All cross-process filenames and deep-link URIs live in `BudgelyAppGroupConfig`:

- `widget_snapshot.json` (`WidgetSnapshot`): read-only, pre-aggregated snapshot updated by the main app strictly after committed ledger mutations or completed sync cycles.
- `app_group_session.json` (`AppGroupSessionState`): non-secret user preferences (`activeUserID`, `defaultCurrency`, privacy toggles, `localeMode`). **Strictly forbids** auth tokens, refresh tokens, or Keychain secrets.
- `widget_quick_log_queue.json` (`[WidgetQuickLogQueueItem]`): lightweight queue written atomically by interactive WidgetKit `AppIntent` buttons, each carrying a client-generated `UUIDv7` `idempotencyKey`. The main app drains this queue through `JournalBuilders` / `LocalFirstLedgerStore` on launch/foreground so double-entry validation and outbox sync are never bypassed.
- `shortcuts_staging_queue.json`: staging handoff filename shared with `BudgelyCaptureIntents` (which reads `BudgelyAppGroupConfig` directly from `CoreContracts`, introducing zero cycle with `BudgelyWidgets`).

### 5. WidgetKit Reload Budget & Lock Screen Privacy Masking

- All reloads route through `WidgetReloadTrigger` (`reloadAllBudgelyTimelines()` / `reloadTimeline(ofKind:)`). Calls occur **only** on committed ledger mutations, drained quick-log items, privacy-toggle changes, or completed delta syncs — never on keystrokes, scroll events, or animation ticks.
- **Lock Screen & Privacy Masking**: Both `WidgetSnapshot` and `AppGroupSessionState` carry `hideAllBalances` and `hideBalancesOnLockScreen`. When active (or on `.accessoryCircular` / `.accessoryRectangular` Lock Screen widgets while locked), views mask amounts (e.g., `"Rp ••••••"`), show percentage-only rings, and apply SwiftUI `.privacySensitive()`.

### 6. Acyclic Module Graph (`BudgelyExportsWidgets`)

```mermaid
flowchart TD
    CC["CoreContracts\n(ExportsAndWidgetsContracts.swift)"]
    L["BudgelyLedger"]
    B["BudgelyBudgets"]
    P["BudgelyPersistence"]
    DS["BudgelyDesignSystem"]
    M3D["BudgelyMotion3D"]

    EXP["BudgelyExports\n(Sources/Exports)"]
    WGT["BudgelyWidgets\n(Sources/Widgets)"]
    WINT["BudgelyWidgetIntents\n(Sources/AppIntents/Widgets)"]
    CI["BudgelyCaptureIntents\n(Sources/AppIntents/Capture)"]
    FEAT["BudgelyFeatures"]

    EXP --> CC & L & B & DS
    WGT --> CC & L & B & DS & M3D
    WINT --> CC & L & P & WGT
    CI --> CC
    FEAT --> EXP & WGT & WINT
```

- `BudgelyExports`, `BudgelyWidgets`, and `BudgelyWidgetIntents` never depend on `BudgelyFeatures`, `BudgelyAppShell`, `BudgelySync`, or `BudgelySecurity`.
- Apple frameworks (`WidgetKit`, `AppIntents`, `SwiftUI`, `UIKit`, `CryptoKit`) are gated behind `#if canImport(...)` for clean Linux `swift:6.0` compilation and `CollabWidgetsTests` execution.

## Consequences

### Positive
- Spreadsheet exports resist CSV formula injection across Excel, Numbers, and Google Sheets.
- Encrypted backups remain portable and verifiable across iOS and Linux with authenticated tampering detection.
- Interactive widgets stay fast, offline-resilient, idempotent (`UUIDv7`), and privacy-safe on Lock Screen without duplicating Keychain secrets or bypassing `LedgerEngine`.

### Trade-offs & Mitigations
- Pure-Swift `%PDF-1.4` and FIPS-197 AES-256-GCM / PBKDF2 fallbacks increase source surface in `Sources/Exports/`, mitigated by strict NIST/RFC known-answer tests in `Tests/CollabWidgetsTests/`.
- Widget updates occur via a queue-drain model instead of direct extension-to-Supabase writes, eliminating token exposure inside the Widget extension process while keeping every committed entry ACID-balanced.
