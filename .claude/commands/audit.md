---
description: Run Budgely's read-only QA, financial integrity, security, Apple HIG, and 3D performance audit.
---

Invoke the **`budgely-qa-auditor`** sub-agent (strictly read-only) on the scope: **$ARGUMENTS** (default: recent changes or full repository).

Verify all 5 gates from `.claude/agents/budgely-qa-auditor.md`:
1. Double-entry zero-sum & zero `Double`/`Float` monetary types (`CRITICAL`).
2. Supabase RLS, secret hygiene, Keychain, FaceID/TouchID, privacy blur, CSV injection (`CRITICAL`).
3. Apple HIG 6-surface conformance, Light/Dark mode, Dynamic Type, VoiceOver, `.monospacedDigit()` (`HIGH`).
4. `accessibilityReduceMotion` / Low Power Mode fallbacks & Hybrid 3D asset/memory budgets (`HIGH`/`MEDIUM`).
5. Sync idempotency keys & unit tests (`HIGH`).

Return the verdict (`PASS` or `FAIL`) with exact `file:line` findings and owning agent for remediation.
