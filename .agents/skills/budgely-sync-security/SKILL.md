---
name: budgely-sync-security
description: >-
  Builds and secures Budgely's local-first SwiftData store, Supabase PostgreSQL
  migrations, Row-Level Security (RLS) policies, ACID posting RPCs, outbox sync
  queue with idempotency keys, Keychain storage, FaceID/TouchID biometric lock
  gate, and app-switcher privacy blur. Use whenever touching persistence, SQL,
  sync, authentication, encryption, or logging.
---

# Budgely Sync & Security Skill

Reference blueprint: [`docs/02-DOUBLE-ENTRY-AND-SYNC.md`](../../../docs/02-DOUBLE-ENTRY-AND-SYNC.md).

## Security & Sync Non-Negotiables

1. **RLS Everywhere**: Every Supabase table MUST have `ENABLE ROW LEVEL SECURITY;` with explicit `USING` and `WITH CHECK` policies scoped to `auth.uid() = user_id` (or owner/participant for `split_groups`/`split_participants`).
2. **ACID Server Writes**: All posted ledger mutations go through `public.post_journal_entry(...)` or `public.reverse_journal_entry(...)` RPCs — never allow direct client `UPDATE`/`DELETE` on `journal_lines`.
3. **Idempotent Outbox Queue**: Every local mutation atomically writes domain records + a `SyncOutboxModel` row with a `UUIDv7` `idempotency_key`. Retry with exponential backoff (`2s`, `4s`, `8s`, capped at `5m`) on offline/transient failures.
4. **No Hardcoded Secrets**: Never commit private keys or Supabase `service_role` keys. Inject only the public URL and RLS-protected anon/publishable key via `.xcconfig`.
5. **Keychain & File Protection**: Store auth tokens and encryption keys only in Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). Enable `NSFileProtectionComplete` on SwiftData stores and attachment directories.
6. **Biometric Gate & Privacy Blur**: Enforce `LAContext` lock gate on launch/resume (respecting user grace timer) and render `.ultraThinMaterial` full-screen privacy shield whenever `scenePhase != .active`.
7. **Privacy-Safe Logging**: Log via `OSLog` using `privacy: .private` for balances, amounts, account names, notes, and OCR text.

## Implementation Steps

1. Write versioned SQL migrations in `supabase/migrations/<timestamp>_*.sql` matching the exact SwiftData schema field names and constraints (`BIGINT` minor units, `CHECK (amount_minor > 0)`).
2. Implement Swift 6 `actor SyncCoordinator` to drain the outbox sequentially, handle HTTP `401` token refresh, and pull delta updates via `updated_at > lastCursor`.
3. Separate conflict handling: append-only/immutable for journal entries; server-timestamp LWW for editable metadata (account label, budget limit, goal target).
4. Expose read-only sync status stream (`idle` / `syncing` / `queued(count)` / `error(retryable)`) for Dashboard & Tab 4 pills.

## Verification Checklist

- [ ] Every SQL table has RLS enabled + verified policy SQL (no `USING (true)` on financial data).
- [ ] Outbox replay with identical `idempotency_key` creates zero duplicate rows.
- [ ] No tokens in `UserDefaults`, no `print()` of financial amounts, no hardcoded secrets.
- [ ] App switcher snapshot shows privacy blur instead of account balances.
- [ ] Offline-created transactions survive app kill/relaunch and sync cleanly when back online.
