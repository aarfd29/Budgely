# Budgely — Auto-Capture, Collaboration, Export & WidgetKit Blueprint

> **iOS Sandbox Rule**: Unlike Android (`NotificationListenerService`), iOS forbids apps from directly reading other apps' push notifications. Budgely implements **4 App Store–compliant auto-capture channels** to deliver seamless tracking on iOS.

---

## 1. Multi-Channel Auto-Capture Pipeline

All 4 channels output a normalized `CapturedTransactionDraft` into the **Staging Review Queue** (never bypassing double-entry validation or silently overwriting accounts):

```mermaid
flowchart LR
    OCR["1. VisionKit OCR\nReceipt Camera / Share"] --> Norm["Parser & Normalizer\n(IDR/FX, Merchant, Date)"]
    Voice["2. Voice & Chat NLP\nSpeech + NLU"] --> Norm
    SC["3. Apple Shortcuts\nApp Intents (SMS/Email/Wallet)"] --> Norm
    Imp["4. Statement Importer\nCSV / OFX / PDF Mutasi"] --> Norm
    Norm --> Dedup["Deduplication Engine\n(external_fingerprint)"]
    Dedup --> Queue["Staging Review Queue\n(1-Tap Confirm or Batch Post)"]
    Queue --> Ledger["LedgerEngine\n(Double-Entry ACID)"]
```

### Channel 1 — VisionKit OCR Receipt Scanner
- Uses `DataScannerViewController` / `VNRecognizeTextRequest` (on-device, zero cloud upload required for privacy).
- Extracts: merchant name, date/time, line items (optional itemized Split Bill), subtotal, tax (`PPN 11%`), service charge, discount, and grand total (`TOTAL` / `GRAND TOTAL` / `JUMLAH`).
- Supports both camera capture and iOS **Share Extension** (share digital receipts / screenshots from Gojek, Grab, Tokopedia, Shopee, BCA mobile).

### Channel 2 — Voice & Chat NLP Parser
- Uses on-device `SFSpeechRecognizer` (`id-ID` / `en-US`) + deterministic rule/regex & `NaturalLanguage` entity extractor (optional opt-in AI assist).
- Handles Indonesian conversational shorthand:
  - Amounts: `35rb` / `35k` → `35000`, `1,5jt` → `1500000`, `250 ribu` → `250000`.
  - Accounts: `gopay`, `ovo`, `dana`, `shopeepay`, `bca`, `mandiri`, `bri`, `bni`, `jago`, `seabank`, `tunai`/`cash`.
  - Intents: `"transfer 500rb dari bca ke gopay"` → `TRANSFER`; `"gaji 8jt masuk mandiri"` → `INCOME`; `"kopi 35rb pakai gopay"` → `EXPENSE`.
- Always presents an editable **confirmation chip card** before posting.

### Channel 3 — Apple Shortcuts Automation + App Intents
- Exposes `LogTransactionFromTextIntent: AppIntent` configurable inside iOS **Shortcuts → Automation** (e.g., triggers on incoming bank/e-wallet SMS, transaction emails, or Apple Wallet payments).
- Ships built-in regex templates (versioned JSON) for common Indonesian bank & e-wallet alerts:
  - Banks: BCA, Mandiri (Livin'), BRI (BRImo), BNI (wondr), Bank Jago, SeaBank, Jenius, Permata.
  - E-Wallets: GoPay, OVO, DANA, ShopeePay, LinkAja.
- Users receive a guided **Shortcuts Setup Wizard** inside Tab 4 → Sync & Import Center (including copyable Shortcut template link & sample test button).

### Channel 4 — Bank & E-Wallet Statement Importer
- Imports `CSV`, `OFX`, and text-layer `PDF` statements via `UIDocumentPickerViewController` / Share Sheet.
- Provides column-mapping presets per Indonesian bank/e-wallet, timezone normalization (`Asia/Jakarta` / `WIB`, `WITA`, `WIT`), and preview diff before committing.

### Deduplication Fingerprint
Every draft computes a deterministic SHA-256 `external_fingerprint`:
```text
sha256(normalized_account_id | amount_minor | currency_code | floor_5min(occurred_at) | normalized_merchant_prefix)
```
Exact or high-confidence matches within a ±5-minute window are flagged as **"Kemungkinan Duplikat"** in the Staging Queue so users never double-count an OCR receipt and a bank notification for the same purchase.

---

## 2. Collaboration: Split Bill & Utang-Piutang

- **Split Modes**:
  1. `equal` — total divided equally with deterministic remainder distribution (never loses Rp 1 due to rounding!).
  2. `exact` — custom nominal per participant; must sum exactly to `total_minor`.
  3. `percent` — percentages must sum to `100.00%`; remainder absorbed by payer or largest share.
  4. `itemized` — assign receipt line items (from OCR!) to participants, prorating tax (`PPN`), service charge, and discounts proportionally.
- **Ledger Integration**:
  - When I pay a shared bill → my share posts to `EXPENSE:*`; friends' shares post to `ASSET:Receivable:<Friend>`.
  - When a friend pays for me → my share posts to `EXPENSE:*`; my owed amount posts to `LIABILITY:Payable:<Friend>`.
  - Settlement posts a clean asset-to-receivable or payable-to-asset entry — **never double-counts expenses**.
- **Utang-Piutang Hub** (accessible from Tab 4): Aggregated balance per contact, due dates, partial repayment tracking, and shareable WhatsApp/iOS Share Sheet summary.

---

## 3. Data Export & Backup

| Format | Content | Security / Standards |
|---|---|---|
| **CSV** | Transactions & ledger lines (human-friendly + double-entry accountant mode) | RFC-4180 UTF-8 with BOM (opens cleanly in Excel & Google Sheets); formula-injection sanitization (`=`, `+`, `-`, `@` prefix escaped). |
| **PDF Report** | Monthly/Yearly styled summary with Swift Charts vector snapshot, category breakdown, and budget adherence | Generated on-device via `ImageRenderer` / `UIGraphicsPDFRenderer`. |
| **Encrypted JSON Backup** | Complete portable snapshot (accounts, journal entries, lines, budgets, goals, bills, split groups) | AES-GCM encrypted with user passphrase via `CryptoKit` + PBKDF2/HKDF key derivation. |

---

## 4. WidgetKit & Quick Actions

### Data Sharing Architecture
- Use an **App Group** (`group.com.budgely.app`) with a lightweight, read-optimized **WidgetSnapshot JSON** (updated by the main app whenever a journal entry posts or sync completes) plus a shared SwiftData container only for AppIntent background writes into the Outbox.
- Respect Apple's WidgetKit reload budget: call `WidgetCenter.shared.reloadTimelines(ofKind:)` only on committed ledger changes, never on every keystroke.

### Widget Catalog

| Family | Name | Content & Interactive Capability |
|---|---|---|
| `systemSmall` | **Saldo & Harian** | Net balance (honors privacy hide toggle) + today's spend + **3D micro-mascot mood**. Tap opens Dashboard. |
| `systemMedium` | **Dompet & Anggaran** | Top 3 accounts + monthly budget progress bar (color-shifted Emerald/Amber/Crimson) + **1-tap Quick Add** button (`AppIntent`/deep link). |
| `systemLarge` | **Ringkasan Keuangan** | Net balance + 3 recent transactions + 3 preset **Interactive Quick-Add buttons** (e.g., Kopi 25rb, Makan 40rb, Parkir 5rb) via iOS 17+/18+ `Button(intent: QuickLogExpenseIntent(...))`. |
| `accessoryCircular` | **Budget Ring** | Lock Screen circular gauge showing % monthly budget used. |
| `accessoryRectangular` | **Cashflow Glance** | Lock Screen compact balance / remaining daily budget. |

### Privacy on Lock Screen
- Honor user setting **"Sembunyikan Nominal di Lock Screen"**: renders masked `"Rp ••••••"` or percentage-only rings while device is locked (`privacySensitive()`).
