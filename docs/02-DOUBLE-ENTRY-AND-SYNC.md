# Budgely — Double-Entry Ledger, Local-First Sync & Security Blueprint

> **Integrity Guarantee**: Every rupiah/cent is accounted for by balanced double-entry journals.
> **Persistence Stack**: SwiftData (Local-First) + Supabase (PostgreSQL ACID RPCs, Row-Level Security, Realtime Sync)

---

## 1. Non-Negotiable Double-Entry Invariants

1. **Zero-Sum Balance Rule**: Every posted `JournalEntry` MUST balance per currency leg:
   $$\sum \text{debit\_minor}_{c} = \sum \text{credit\_minor}_{c} \quad \forall c \in \text{currencies in entry}$$
2. **No Floating-Point Money**: Monetary quantities MUST use:
   - `Decimal` in Swift domain logic & calculations.
   - `Int64` minor units in SwiftData & `BIGINT` in PostgreSQL (e.g., `IDR` exponent `0` → `Rp 35.000` stored as `35000`; `USD` exponent `2` → `$12.50` stored as `1250`).
   - `Double` and `Float` are **strictly forbidden** for monetary amounts, balances, fees, taxes, budgets, or FX math (allowed only inside SwiftUI geometry/animation/chart rendering after converting from `Decimal`).
3. **Immutable Posted Entries**: Posted `JournalEntry` records are append-only. Editing or deleting a posted transaction creates a compensating **reversal entry** (`reversal_of_id`) plus optional replacement entry, preserving an unbroken audit trail.
4. **Asset Transfers Are Not Expenses**: Moving money between Cash, Bank, E-Wallet, and Savings accounts debits the destination `ASSET` and credits the source `ASSET` — net worth and expense totals remain unchanged.
5. **Minimum Two Legs**: Every journal entry has `>= 2` non-zero `JournalLine` rows with strictly positive `amount_minor > 0` and an explicit `side` (`DEBIT` or `CREDIT`).
6. **Multi-Currency FX Snapshot**: Cross-currency entries record `fx_rate_numerator` / `fx_rate_denominator` (or `Decimal` rate), `base_currency`, and `base_amount_minor` at transaction time so historical reports never drift when live FX rates change.
7. **Idempotent Posting**: Every mutation carries a client-generated `UUIDv7` `idempotency_key` enforced by a `UNIQUE` constraint in PostgreSQL so retries never double-post.

---

## 2. Account Types & Normal Balances

| Account Type | Subtypes | Normal Balance | Balance Formula (Minor Units) |
|---|---|---|---|
| `ASSET` | `cash`, `bank`, `ewallet`, `savings`, `emergency_fund`, `receivable` (piutang) | `DEBIT` | `SUM(DEBIT) - SUM(CREDIT)` |
| `LIABILITY` | `credit_card`, `payable` (utang) | `CREDIT` | `SUM(CREDIT) - SUM(DEBIT)` |
| `EQUITY` | `opening_balance`, `adjustment` | `CREDIT` | `SUM(CREDIT) - SUM(DEBIT)` |
| `INCOME` | `salary`, `bonus`, `investment`, `refund`, `other_income` | `CREDIT` | `SUM(CREDIT) - SUM(DEBIT)` |
| `EXPENSE` | `food`, `transport`, `bills`, `shopping`, `health`, `entertainment`, `transfer_fee` | `DEBIT` | `SUM(DEBIT) - SUM(CREDIT)` |

### Canonical Journal Examples

| Scenario | Lines (`Account` · `Side` · `Amount`) | Net Worth Effect |
|---|---|---|
| **Expense** (Kopi Rp 35.000 via GoPay) | `Expense:Food` DEBIT `35000` · `Asset:GoPay` CREDIT `35000` | `-35.000` |
| **Income** (Gaji Rp 10.000.000 to BCA) | `Asset:BCA` DEBIT `10000000` · `Income:Salary` CREDIT `10000000` | `+10.000.000` |
| **Transfer** (Top-up GoPay Rp 500.000 from BCA, fee Rp 1.000) | `Asset:GoPay` DEBIT `500000` · `Expense:Fee` DEBIT `1000` · `Asset:BCA` CREDIT `501000` | `-1.000` (fee only) |
| **Split Bill** (Makan Rp 300.000 paid via BCA; my share Rp 100.000, Andi owes Rp 100.000, Budi owes Rp 100.000) | `Expense:Food` DEBIT `100000` · `Asset:Receivable:Andi` DEBIT `100000` · `Asset:Receivable:Budi` DEBIT `100000` · `Asset:BCA` CREDIT `300000` | `-100.000` |
| **Piutang Settlement** (Andi repays Rp 100.000 to GoPay) | `Asset:GoPay` DEBIT `100000` · `Asset:Receivable:Andi` CREDIT `100000` | `0` |
| **Borrow Money (Utang)** (Borrow Rp 1.000.000 into Cash) | `Asset:Cash` DEBIT `1000000` · `Liability:Payable:Dina` CREDIT `1000000` | `0` |
| **Multi-Currency Purchase** ($10 USD coffee via Visa, rate 16.000 IDR/USD) | Leg USD: `Expense:Food` DEBIT `1000` (USD cents, `base_minor=160000`) · `Liability:Visa` CREDIT `1000` (USD cents, `base_minor=160000`) | `-160.000 IDR` |

---

## 3. SwiftData Local Models (Conceptual Outline)

All local `@Model` classes use `UUID` primary keys (`UUIDv7` preferred for chronological sorting) and store money as `Int64` minor units + `currencyCode: String` + `currencyExponent: Int`.

- `AccountModel`: `id`, `userID`, `name`, `type`, `subtype`, `institutionCode`, `currencyCode`, `currencyExponent`, `iconAssetName`, `colorToken`, `isArchived`, `sortOrder`, `updatedAt`, `syncVersion`.
- `JournalEntryModel`: `id`, `userID`, `idempotencyKey`, `occurredAt`, `postedAt`, `memo`, `source` (`manual` / `ocr` / `voice` / `chat` / `shortcut` / `import` / `split`), `status` (`staging` / `posted` / `reversed`), `reversalOfID`, `externalFingerprint`, `lines: [JournalLineModel]`.
- `JournalLineModel`: `id`, `entryID`, `accountID`, `side` (`debit` / `credit`), `amountMinor: Int64`, `currencyCode`, `currencyExponent`, `baseCurrencyCode`, `baseAmountMinor: Int64`, `fxRateDecimalString: String`.
- `BudgetModel`: `id`, `userID`, `categoryAccountID`, `period` (`weekly` / `monthly` / `yearly`), `limitMinor: Int64`, `currencyCode`, `rolloverEnabled`, `alertThresholdPct`.
- `SavingsGoalModel`: `id`, `userID`, `name`, `linkedAccountID`, `targetMinor: Int64`, `targetDate`, `currencyCode`, `iconAssetName`.
- `RecurringBillModel`: `id`, `userID`, `title`, `amountMinor: Int64`, `currencyCode`, `categoryAccountID`, `sourceAccountID`, `rrule`, `nextDueAt`, `remindDaysBefore`.
- `SyncOutboxModel`: `id`, `entityType`, `entityID`, `operation`, `payloadJSON`, `idempotencyKey`, `attemptCount`, `nextRetryAt`, `lastError`, `createdAt`.

> **Derived Balances**: Never store an authoritative mutable `balance` column on `AccountModel`. Compute balances from posted `JournalLineModel` entries (optionally accelerated with rebuildable checkpoint caches verified by QA Auditor).

---

## 4. Supabase PostgreSQL Schema & RLS Blueprint

```sql
CREATE TABLE public.accounts (
  id                UUID PRIMARY KEY,
  user_id           UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name              TEXT NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
  type              TEXT NOT NULL CHECK (type IN ('ASSET','LIABILITY','EQUITY','INCOME','EXPENSE')),
  subtype           TEXT NOT NULL,
  institution_code  TEXT,
  currency_code     CHAR(3) NOT NULL,
  currency_exponent SMALLINT NOT NULL DEFAULT 0 CHECK (currency_exponent BETWEEN 0 AND 4),
  is_archived       BOOLEAN NOT NULL DEFAULT false,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.journal_entries (
  id                   UUID PRIMARY KEY,
  user_id              UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  idempotency_key      UUID NOT NULL UNIQUE,
  occurred_at          TIMESTAMPTZ NOT NULL,
  posted_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  memo                 TEXT NOT NULL DEFAULT '' CHECK (char_length(memo) <= 500),
  source               TEXT NOT NULL CHECK (source IN ('manual','ocr','voice','chat','shortcut','import','split','reversal')),
  status               TEXT NOT NULL CHECK (status IN ('posted','reversed')),
  reversal_of_id       UUID REFERENCES public.journal_entries(id),
  external_fingerprint TEXT,
  updated_at           TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.journal_lines (
  id                  UUID PRIMARY KEY,
  entry_id            UUID NOT NULL REFERENCES public.journal_entries(id) ON DELETE RESTRICT,
  user_id             UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  account_id          UUID NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
  side                TEXT NOT NULL CHECK (side IN ('DEBIT','CREDIT')),
  amount_minor        BIGINT NOT NULL CHECK (amount_minor > 0),
  currency_code       CHAR(3) NOT NULL,
  currency_exponent   SMALLINT NOT NULL DEFAULT 0,
  base_currency_code  CHAR(3) NOT NULL,
  base_amount_minor   BIGINT NOT NULL CHECK (base_amount_minor > 0),
  fx_rate             NUMERIC(20,10) NOT NULL DEFAULT 1.0
);

CREATE TABLE public.budgets (
  id                  UUID PRIMARY KEY,
  user_id             UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  category_account_id UUID NOT NULL REFERENCES public.accounts(id) ON DELETE CASCADE,
  period              TEXT NOT NULL CHECK (period IN ('weekly','monthly','yearly')),
  limit_minor         BIGINT NOT NULL CHECK (limit_minor > 0),
  currency_code       CHAR(3) NOT NULL,
  rollover_enabled    BOOLEAN NOT NULL DEFAULT false,
  updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.savings_goals (
  id                UUID PRIMARY KEY,
  user_id           UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  linked_account_id UUID NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
  name              TEXT NOT NULL,
  target_minor      BIGINT NOT NULL CHECK (target_minor > 0),
  currency_code     CHAR(3) NOT NULL,
  target_date       DATE,
  updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.recurring_bills (
  id                  UUID PRIMARY KEY,
  user_id             UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title               TEXT NOT NULL,
  amount_minor        BIGINT NOT NULL CHECK (amount_minor > 0),
  currency_code       CHAR(3) NOT NULL,
  category_account_id UUID NOT NULL REFERENCES public.accounts(id),
  source_account_id   UUID NOT NULL REFERENCES public.accounts(id),
  rrule               TEXT NOT NULL,
  next_due_at         TIMESTAMPTZ NOT NULL,
  remind_days_before  SMALLINT NOT NULL DEFAULT 3,
  updated_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.split_groups (
  id              UUID PRIMARY KEY,
  owner_user_id   UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title           TEXT NOT NULL,
  source_entry_id UUID REFERENCES public.journal_entries(id),
  split_mode      TEXT NOT NULL CHECK (split_mode IN ('equal','exact','percent','itemized')),
  total_minor     BIGINT NOT NULL CHECK (total_minor > 0),
  currency_code   CHAR(3) NOT NULL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.split_participants (
  id             UUID PRIMARY KEY,
  split_group_id UUID NOT NULL REFERENCES public.split_groups(id) ON DELETE CASCADE,
  user_id        UUID REFERENCES auth.users(id),
  display_name   TEXT NOT NULL,
  owed_minor     BIGINT NOT NULL CHECK (owed_minor >= 0),
  settled_minor  BIGINT NOT NULL DEFAULT 0 CHECK (settled_minor >= 0),
  status         TEXT NOT NULL CHECK (status IN ('pending','partial','settled'))
);

CREATE TABLE public.sync_outbox_audit (
  idempotency_key UUID PRIMARY KEY,
  user_id         UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  processed_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
```

### Mandatory RLS Policies

- Enable RLS on **every** table (`ALTER TABLE ... ENABLE ROW LEVEL SECURITY;`).
- Personal tables (`accounts`, `journal_entries`, `journal_lines`, `budgets`, `savings_goals`, `recurring_bills`, `sync_outbox_audit`): `USING (auth.uid() = user_id)` and `WITH CHECK (auth.uid() = user_id)`.
- Collaboration tables (`split_groups`, `split_participants`): readable by `owner_user_id = auth.uid()` OR participants where `user_id = auth.uid()`; mutations restricted to owner or participant settlement RPC.
- Direct client `UPDATE`/`DELETE` on `journal_lines` MUST be denied; mutations flow exclusively through the ACID RPC `public.post_journal_entry(...)` or `public.reverse_journal_entry(...)`.

### ACID RPC Contract: `post_journal_entry`

1. Verify `auth.uid() IS NOT NULL`.
2. Check `idempotency_key` in `journal_entries` — if present and owned by caller, return existing `entry_id` (`200 OK` idempotent replay).
3. Validate `jsonb_array_length(lines) >= 2`.
4. Verify all referenced `account_id` rows belong to `auth.uid()`.
5. Group by `currency_code` and assert `SUM(DEBIT amount_minor) = SUM(CREDIT amount_minor)`.
6. Insert `journal_entries` + `journal_lines` + `sync_outbox_audit` inside a single PostgreSQL transaction.

---

## 5. Local-First Outbox Sync Protocol

```mermaid
sequenceDiagram
    participant UI as SwiftUI View
    participant Local as SwiftData Store
    participant Outbox as Outbox Worker
    participant SB as Supabase ACID RPC
    UI->>Local: Write JournalEntry + Lines + Outbox row (atomic)
    Local-->>UI: Immediate optimistic UI update (Number Ticker)
    Outbox->>SB: POST rpc/post_journal_entry (UUIDv7 idempotency_key)
    alt Success (200)
        SB-->>Outbox: Confirmed entry_id + server updated_at
        Outbox->>Local: Mark Outbox synced & update sync cursor
    else Offline / Transient Error
        Outbox->>Local: Exponential backoff (2s, 4s, 8s... cap 5m)
    end
    SB-->>Outbox: Realtime Delta Pull (updated_at > last_cursor)
    Outbox->>Local: Merge non-ledger metadata (LWW) & append missing entries
```

- **Conflict Resolution**:
  - Ledger entries are **immutable & append-only** → zero silent overwrite conflicts; duplicates eliminated by `idempotency_key` and `external_fingerprint`.
  - Metadata (budgets, goals, account display name/order) uses Last-Write-Wins (LWW) via server `updated_at` timestamp.

---

## 6. Security & Privacy Architecture

1. **Biometric Lock Gate**: `LAContext` (`deviceOwnerAuthenticationWithBiometrics` with fallback to `deviceOwnerAuthentication`). Configurable grace timeout (Immediate / 1 min / 5 min).
2. **App Switcher Privacy Blur**: When `scenePhase != .active`, overlay a `.ultraThinMaterial` full-screen privacy shield hiding balances, cards, and transactions before iOS takes the multitasking snapshot.
3. **Keychain Storage**: Store Supabase session tokens, device encryption salt, and export key material exclusively in iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Never store tokens in `UserDefaults`, plists, or plain SwiftData fields.
4. **No Hardcoded Secrets**: Only the public Supabase project URL and publishable/anon key (protected by RLS) are injected via build `.xcconfig`. `service_role` keys and private keys MUST NEVER appear in the iOS app bundle or repository.
5. **Safe Logging**: Use `OSLog` with explicit `privacy: .private` for account names, balances, amounts, memos, and OCR text.
6. **File Protection**: Enable `NSFileProtectionComplete` on SwiftData store, receipt attachments, and temporary export files.

---

## 7. Virtual Card Vault Security Model

To protect payment cards while keeping balances unified with the double-entry ledger:

1. **Zero PAN & Zero CVV in Cloud / SwiftData**: Table `public.virtual_cards` and SwiftData `VirtualCardModel` store **safe metadata only** (`display_name`, `issuer_name`, `cardholder_name`, `card_kind`, `network`, `last4` strictly 4 digits, `expiry_month`/`expiry_year`, `theme_style`, `linked_account_id`, `credit_limit_minor`, `billing_cycle_day`, `is_frozen`, `sort_order`). No full card number (PAN) and **no CVV/CVC** are ever stored in PostgreSQL or SwiftData.
2. **Local Keychain Vault Only**: Optional sensitive details (`fullNumberDigits`, `virtualAccountNumber`, `privateNote`) are saved exclusively inside `SecretStore` / iOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`) keyed by `budgely.card.sensitive.<cardID>`, and wiped immediately when the card is deleted.
3. **Fresh Biometric Reveal + 30s Auto-Hide**: Every reveal triggers a fresh `LAContext` authentication prompt, creates an ephemeral in-memory `CardRevealSession` expiring strictly after **30 seconds** (failing closed on backward clock skew), and wipes all revealed sessions immediately on `scenePhase != .active` or app lock.
4. **RLS & Ownership Trigger**: `public.virtual_cards` enables RLS (`auth.uid() = user_id`) plus a `BEFORE INSERT OR UPDATE` trigger ensuring `linked_account_id` belongs to the same `user_id`.

