---
name: budgely-auto-capture
description: >-
  Implements Budgely's iOS App Store-compliant auto-capture pipeline: VisionKit
  on-device OCR receipt scanning, Voice and Chat Indonesian/English NLP parser,
  Apple Shortcuts App Intents for bank/e-wallet SMS/email/notification alerts,
  CSV/OFX/PDF statement import, deduplication, and staging review queue. Use
  whenever building parsers, scanners, intents, or importers.
---

# Budgely Auto-Capture & AI Parsing Skill

Reference blueprint: [`docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md`](../../../docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md).

## Core Constraint: iOS Sandbox Compliance

Never design or reference Android-style cross-app notification scraping (`NotificationListenerService`). On iOS, ingest automated alerts exclusively through:
1. **Apple Shortcuts Automation + `AppIntent`** (`LogTransactionFromTextIntent`)
2. **VisionKit On-Device OCR** (`VNRecognizeTextRequest` / `DataScannerViewController` + Share Sheet)
3. **On-Device Voice & Chat NLP** (`SFSpeechRecognizer` + deterministic `id-ID`/`en-US` parser)
4. **Statement File Importer** (`CSV`, `OFX`, text-layer `PDF`)

## Implementation Steps

1. Normalize every channel output into a unified `CapturedTransactionDraft` (`amountMinor`, `currencyCode`, `type`, `suggestedSourceAccountID`, `suggestedDestinationAccountID`, `suggestedCategoryID`, `merchant`, `occurredAt`, `lineItems`, `confidence`, `source`, `rawSnippetRef`, `externalFingerprint`).
2. Parse Indonesian shorthand reliably:
   - Numerals: `35rb`/`35k` → `35000`, `1,5jt` → `1500000`, `Rp 125.000,00` → `125000` (IDR exponent 0).
   - Keywords: `transfer`/`tf`/`top up` → `transfer`; `gaji`/`masuk`/`terima`/`refund` → `income`; otherwise `expense`.
   - Common banks & e-wallets: BCA, Mandiri/Livin', BRI/BRImo, BNI/wondr, Jago, SeaBank, Jenius, GoPay, OVO, DANA, ShopeePay, LinkAja.
3. Compute deterministic SHA-256 `externalFingerprint` over `(account, amountMinor, currencyCode, 5-min bucket, merchantPrefix)` and flag collisions in the Staging Queue as possible duplicates.
4. Keep raw OCR/notification text on-device by default and redact sensitive card/account numbers (`****1234`) before persisting or logging.
5. Never bypass `LedgerEngine.post(...)` — confirmed drafts flow through double-entry validation identically to manual entries.

## Verification Checklist

- [ ] Parser unit tests cover ≥ 10 Indonesian bank/e-wallet alert templates, mixed slang (`"kopi 35rb gopay"`, `"tf 500k bca ke ovo"`), and noisy OCR receipts with PPN 11% + service charge.
- [ ] Duplicate test confirms OCR + Shortcuts notification for the same purchase within 5 minutes triggers a duplicate warning.
- [ ] Monetary values extracted as `Decimal` / `Int64` minor units — never `Double`.
- [ ] Raw sensitive card/account numbers are masked before storage.
- [ ] Voice/camera permission denial falls back gracefully to manual entry with clear guidance.
