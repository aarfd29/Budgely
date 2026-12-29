# ADR-0002: Local-First Outbox Sync, Supabase RLS & Security Gate

- **Status**: Accepted
- **Date**: 2026-12-29
- **Decider**: `budgely-architect` (Sprint 2, Wave 0)
- **Related Blueprints**: [`AGENTS.md`](../../AGENTS.md), [`docs/02-DOUBLE-ENTRY-AND-SYNC.md`](../02-DOUBLE-ENTRY-AND-SYNC.md), [`docs/adr/ADR-0001-modular-swiftpm-architecture.md`](./ADR-0001-modular-swiftpm-architecture.md)

## Context

Sprint 2 introduces persistent local storage, Supabase cloud synchronization, Row-Level Security (RLS), ACID posting RPCs, Keychain secret storage, and biometric locking. The architecture must guarantee:

1. Zero loss of offline mutations and zero double-posting under retries or flaky mobile networks.
2. Strict tenant isolation and append-only ledger immutability on PostgreSQL.
3. Zero hardcoded secrets, zero plaintext token storage, and mandatory app-switcher privacy protection.
4. Full build and test parity on both **Linux Swift 6 CI** (`swift:6.0` + `postgres:16-alpine`) and **macOS/iOS Xcode**.

## Decision

### 1. Atomic Local Write + Durable `SyncOutbox` with `UUIDv7` Idempotency

- Every local mutation writes both domain records and a `SyncOutboxItemDTO` (`SyncOutboxStatus`: `pending` → `inFlight` → `synced` or `deadLetter`) atomically inside the local store transaction.
- Each outbox record carries a client-generated RFC 9562 **`UUIDv7` `idempotencyKey`**, matching PostgreSQL's `UNIQUE (idempotency_key)` constraint on `public.journal_entries` and `public.sync_outbox_audit`.
- Remote pushes return `OutboxPushOutcome.accepted(serverUpdatedAt:)` or `.idempotentReplay(serverUpdatedAt:)`. Transient failures apply bounded exponential backoff (`nextRetryAt`); non-retryable 4xx/validation rejections move to `deadLetter` for user inspection rather than infinite loops.

```mermaid
flowchart LR
    M["Ledger / Metadata Mutation"] --> Store["LocalSyncStore\n(Domain + SyncOutbox Atomic)"]
    Store --> Worker["Outbox Worker\n(BudgelySync)"]
    Worker -->|"pushOutboxItem (UUIDv7 key)"| RPC["Supabase ACID RPC\n(post_journal_entry / reverse_journal_entry)"]
    RPC -->|"accepted / idempotentReplay"| Mark["markOutboxSynced"]
    RPC -->|"transient error"| Retry["markOutboxRetry\n(exponential backoff)"]
    RPC -->|"non-retryable"| DLQ["markOutboxDeadLetter"]
    RPC -->|"pullDelta(since: SyncCursor)"| Delta["applyRemoteDelta"]
```

### 2. Conflict Resolution Policy

- **Immutable ledger entries (`journal_entries`, `journal_lines`)**: strictly **append-only**. Posted entries are never overwritten or deleted; corrections emit compensating reversals (`reversal_of_id`). Duplicates are eliminated by `idempotency_key` and `external_fingerprint`.
- **Non-ledger metadata (`accounts` display fields, `budgets`, `savings_goals`, `recurring_bills`)**: **Last-Write-Wins (LWW)** ordered by server `updated_at`.
- Incremental pulls track progress via `SyncCursor(lastSyncedAt:lastEntryID:)`.

### 3. Supabase RLS Isolation & Recursion-Safe `SECURITY DEFINER` Helpers

- **RLS is enabled on every table** in `public` (`accounts`, `journal_entries`, `journal_lines`, `budgets`, `savings_goals`, `recurring_bills`, `split_groups`, `split_participants`, `sync_outbox_audit`).
- Personal tables restrict reads and writes strictly to `auth.uid() = user_id`.
- Direct client `UPDATE`/`DELETE` on `journal_lines` (and direct mutating overwrites on `journal_entries`) are denied. All ledger postings and reversals flow exclusively through ACID PostgreSQL RPCs (`public.post_journal_entry`, `public.reverse_journal_entry`), validating:
  1. Authenticated caller (`auth.uid() IS NOT NULL`).
  2. Idempotency replay ownership check (no cross-tenant replay leaks).
  3. Minimum two positive lines (`amount_minor > 0`), all referenced accounts owned by caller.
  4. Zero-sum balance grouped by `currency_code`: `SUM(DEBIT amount_minor) = SUM(CREDIT amount_minor)`.
- Collaboration tables (`split_groups` ↔ `split_participants`) avoid PostgreSQL RLS infinite-recursion errors by encapsulating cross-table ownership/membership checks inside minimal `SECURITY DEFINER` helper functions (`public.is_split_group_owner(...)` and `public.is_split_group_participant(...)`) pinned to a safe `search_path = public`.

### 4. Keychain, Biometric Lock Gate & Privacy Blur

- `SecretStore` isolates token persistence (`AuthTokenBundle`) behind an async `Sendable` protocol. On Apple platforms, the concrete implementation stores items in Keychain with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`; never in `UserDefaults`, plists, or plain SwiftData fields.
- `SecretStore.saveCodable` / `readCodable` use ISO-8601 JSON encoding and redact payload contents from `SecurityError` messages.
- `BiometricAuthProvider` wraps `LocalAuthentication` (`deviceOwnerAuthenticationWithBiometrics` with optional passcode fallback).
- Lock-gate policy evaluates `AppLifecyclePhase` (`active`, `inactive`, `background`) and `BiometricLockGracePeriod` (`immediate = 0`, `oneMinute = 60`, `fiveMinutes = 300`). Any non-`active` phase triggers the `.ultraThinMaterial` privacy blur overlay before iOS captures the multitasking snapshot.
- Only public Supabase URL and publishable/anon key are injected via `.xcconfig`; `service_role` keys and private keys are strictly forbidden in client code and source control.

### 5. Acyclic Module Split & Linux CI Parity (`#if canImport(...)`)

`Package.swift` adds the `BudgelySyncKit` library product with strictly acyclic targets:

- `BudgelySecurity` (`Sources/Security`) → `CoreContracts`
- `BudgelyPersistence` (`Sources/Persistence`) → `CoreContracts`, `BudgelyLedger`
- `BudgelySync` (`Sources/Sync`) → `CoreContracts`, `BudgelyLedger`, `BudgelyPersistence`, `BudgelySecurity`
- `SyncSecurityTests` (`Tests/SyncSecurityTests`) → all five modules

Apple-only frameworks (`SwiftData`, `Security`, `LocalAuthentication`, `OSLog`) MUST be gated behind `#if canImport(...)` with pure-`Foundation` fallbacks/in-memory stores so `swift test --parallel` compiles and exercises the outbox worker, retry backoff, token refresh, lock-gate state machine, and persistence mapping on Linux `swift:6.0`.

Concurrently, `.github/workflows/swift-tests.yml` adds a dedicated `supabase-sql-tests` job executing the bootstrap auth mock, schema migration, RLS policy migration, ACID RPC migration, and RLS/RPC verification suite against `postgres:16-alpine` with `ON_ERROR_STOP=1`.

## Consequences

### Positive
- Every financial invariant is double-enforced: locally in Swift (`BudgelyLedger` / `BudgelyPersistence`) and server-side in PostgreSQL ACID RPCs.
- Both Swift 6 concurrency/sync logic and PostgreSQL RLS/RPC policies are verified automatically on every push and PR.
- Zero cross-table RLS recursion risk on `split_groups` / `split_participants`.

### Trade-offs & Mitigations
- Gating Apple frameworks with `#if canImport(...)` adds light conditional compilation boilerplate in `Sources/Security/` and `Sources/Persistence/`, mitigated by keeping business logic (retry backoff, grace-period calculation, delta merge, DTO mapping) completely platform-agnostic.
- The CI `bootstrap_supabase_auth_mock.sql` only simulates `auth.uid()` and Supabase roles; staging verification against a live Supabase project remains mandatory before App Store release.
