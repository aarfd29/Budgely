# ADR-0004: Sandbox-Compliant Auto-Capture Pipeline & Collaboration Ledger Integration

- **Status**: Accepted
- **Date**: 2026-12-29
- **Decider**: `budgely-architect` (Sprint 4, Wave 0)
- **Related Blueprints**: [`AGENTS.md`](../../AGENTS.md), [`docs/02-DOUBLE-ENTRY-AND-SYNC.md`](../02-DOUBLE-ENTRY-AND-SYNC.md), [`docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md`](../04-AUTO-CAPTURE-COLLAB-WIDGETS.md), [`ADR-0001`](./ADR-0001-modular-swiftpm-architecture.md), [`ADR-0002`](./ADR-0002-local-first-outbox-and-rls.md), [`ADR-0003`](./ADR-0003-design-system-hybrid-a-light-c-dark.md)

## Context

Sprint 4 implements Budgely's intelligent transaction capture pipeline and social finance collaboration layer. Both must uphold App Store sandbox compliance, strict financial privacy, Linux Swift 6 CI testability, and zero-sum double-entry integrity without ever bypassing `LedgerEngine`.

## Decision

### 1. App Store–Compliant 4-Channel Auto-Capture (Zero Notification Scraping)

Budgely strictly forbids Android-style cross-app notification listening (`NotificationListenerService`) or private API scraping. Automated ingestion operates exclusively through four sanctioned channels producing normalized `CapturedTransactionDraft` records (`CoreContracts/CaptureAndCollabContracts.swift`):

1. **VisionKit OCR** (`ocrReceipt`, `ocrShareExtension`): on-device camera receipt scanning and Share Extension ingestion for digital screenshots/receipts.
2. **Voice & Chat NLP** (`voiceNLP`, `chatNLP`): on-device speech recognition (`id-ID` / `en-US`) plus deterministic Indonesian/English amount, account, and intent parsing.
3. **Apple Shortcuts + App Intents** (`appleShortcut`): `AppIntent` automation triggered by user-configured SMS, email, or Wallet alerts matched against versioned `BankAlertTemplate` regex patterns (`Resources/ParserTemplates/`).
4. **Statement Importer** (`csvImport`, `ofxImport`, `pdfImport`): `CSV`, `OFX`, and text-layer `PDF` imports via `StatementColumnMapping` presets defaulting to `Asia/Jakarta`.

### 2. Cross-Platform SHA-256 Fingerprinting (`CryptoKit` ↔ RFC 6234 Fallback)

Deduplication fingerprints use deterministic lowercase hexadecimal SHA-256 over normalized draft fields:

```text
sha256(normalized_account_id | amount_minor | currency_code | floor_5min(occurred_at) | normalized_merchant_prefix)
```

- On Apple platforms (`#if canImport(CryptoKit)`), compute digests with `CryptoKit.SHA256`.
- On Linux `swift:6.0` CI (`#else`), compute bit-identical digests via a self-contained pure-Swift **RFC 6234 SHA-256** implementation — ensuring identical `externalFingerprint` outputs and deterministic test vectors across macOS/iOS and Linux.

### 3. `±5-Minute` (`±300s`) Cross-Boundary Deduplication

Bucketing solely by `floor_5min(occurred_at)` can miss duplicates that straddle a 5-minute clock boundary (e.g., an OCR receipt timestamped `12:04:50` and a bank alert arriving at `12:05:10`). Therefore, the deduplication engine checks:

1. Exact `externalFingerprint` match against committed entries and staged drafts, **and**
2. Same `(normalized_account_id, amount_minor, currency_code)` with normalized merchant prefix similarity within a sliding **`±5-minute` (`±300s`)** timestamp window spanning adjacent 5-minute buckets (`floor_5min(t - 300s)`, `floor_5min(t)`, `floor_5min(t + 300s)`).

Matches transition the draft to `StagingDraftStatus.possibleDuplicate` with `duplicateOfEntryID` or `duplicateOfDraftID` populated — flagging the item for explicit user review instead of silently discarding or double-posting.

### 4. Sensitive Token Redaction Before Persistence & Logging

Before any raw alert SMS, email snippet, OCR text, or chat prompt is stored on `CapturedTransactionDraft.redactedSnippet`, passed to staging persistence, or emitted to `OSLog`:

- Mask **PAN-like card numbers** (13–19 digits with optional spaces/dashes, preserving at most the last 4 digits).
- Mask **CVV/CVC** tokens near security-code keywords.
- Mask **OTP / verification codes** (4–8 digits near `OTP`, `kode`, `verifikasi`, `code`, `PIN`).
- Keep `OSLog` interpolation marked `privacy: .private` on financial amounts, merchant strings, and account names.

### 5. Staging Queue → `JournalBuilders` / `LocalFirstLedgerStore` ACID Invariant

- None of the 4 capture channels post directly to the ledger. Every draft enters the **Staging Review Queue** (`pendingReview` / `possibleDuplicate`).
- User confirmation validates required accounts/categories (surfacing `CaptureError.missingAccount`, `.missingCategory`, or `.ledgerError`), constructs a balanced `JournalDraft` via `JournalBuilders`, and commits atomically through `LocalFirstLedgerStore` (appending both ledger rows and a `UUIDv7`-keyed `SyncOutbox` item).
- Low-confidence drafts (`confidenceBps < 7_500`) require explicit review in the UI and are excluded from 1-tap blind batch confirmation.

### 6. Split Bill & Utang-Piutang via `JournalBuilders` with Exact Integer Conservation

- `BudgelyCollaboration` supports all 4 split modes (`equal`, `exact`, `percent`, `itemized`) using **strict `Int64` minor units and `Decimal` ratios** — zero `Double`/`Float` arithmetic.
- Equal splits, percentage splits (asserted sum `100.00%`), and itemized receipt proration (tax/PPN, service charge, discount) distribute integer remainders deterministically so `SUM(participant.owedMinor) == totalMinor` holds without losing a single minor unit.
- All split creation and repayment postings delegate exclusively to `JournalBuilders` and `LocalFirstLedgerStore`:
  - **User pays**: user's share → `EXPENSE:*`; each friend's share → `ASSET:receivable`.
  - **Friend pays**: user's share → `EXPENSE:*`; owed obligation → `LIABILITY:payable`.
  - **Settlement / partial repayment**: asset ↔ receivable/payable only — **never double-counts expenses** and rejects over-settlement via `CollabError.settlementExceedsOutstanding`.

### 7. Acyclic Module Graph (`BudgelyCaptureCollab`)

```mermaid
flowchart TD
    CC["CoreContracts\n(CaptureAndCollabContracts.swift)"]
    L["BudgelyLedger"]
    P["BudgelyPersistence"]
    CAI["BudgelyCaptureAI\n(Sources/CaptureAI)"]
    CI["BudgelyCaptureIntents\n(Sources/AppIntents/Capture)"]
    SE["BudgelyShareExtension\n(Sources/ShareExtension)"]
    COL["BudgelyCollaboration\n(Sources/Collaboration)"]
    FEAT["BudgelyFeatures"]

    CAI --> CC & L & P
    CI --> CC & CAI
    SE --> CC & CAI
    COL --> CC & L & P
    FEAT --> CAI & CI & COL
```

- `Resources/ParserTemplates/` remains at repository root (outside `Package.swift` `resources:`) for cross-platform SwiftPM cleanliness and Xcode bundling parity.
- `BudgelyCaptureIntents` and `BudgelyShareExtension` gate Apple-only frameworks (`AppIntents`, `VisionKit`, `Speech`, `NaturalLanguage`, `UniformTypeIdentifiers`) behind `#if canImport(...)` so pure-Swift logic compiles and passes `CaptureAITests` and `CollabWidgetsTests` in Linux `swift:6.0` CI.

## Consequences

### Positive
- 100% App Store sandbox compliant while supporting seamless bank/e-wallet/receipt capture.
- Identical SHA-256 deduplication fingerprints and `±300s` boundary protection on both iOS devices and Linux CI.
- Zero lost minor units across equal, exact, percent, and itemized splits; zero double-counted expenses on settlements.
- Strict acyclic module boundaries preserve parallel development between `budgely-capture-ai` and `budgely-collab-widgets`.

### Trade-offs & Mitigations
- Maintaining an RFC 6234 pure-Swift SHA-256 fallback adds a small self-contained utility in `Sources/CaptureAI/`, mitigated by unit tests verifying canonical FIPS test vectors match `CryptoKit`.
- Excluding `Resources/ParserTemplates/` from `Package.swift` `resources:` means runtime loaders accept injected JSON `Data` with built-in Swift defaults for unit tests and bundle lookup on iOS/macOS.
