# AGENTS.md — Budgely Master Agentic Coding Constitution

> **Single Source of Truth** for both **Antigravity** (`GEMINI.md`) and **Claude Code** (`CLAUDE.md`).
> Keep this file concise; deep specifications live in [`docs/`](./docs/) and [`.agents/skills/`](./.agents/skills/).

## 1. Product & Locked Technical Stack

**Budgely** is a native iOS personal finance & multi-app sync app unifying cash, bank accounts, e-wallets, savings, budgets, analytics, split bills, and widgets on an auditable **double-entry ledger**.

- **Platform & Language**: Native iOS 17+/18+ · **Swift 6** (Strict Concurrency) · **SwiftUI** · **Swift Charts** · **WidgetKit** · **App Intents / Shortcuts** · **VisionKit OCR** · **Speech / NaturalLanguage** · **LocalAuthentication** · **CryptoKit**.
- **Persistence & Sync**: **Local-First (SwiftData)** + **Supabase** (PostgreSQL ACID RPCs, Row-Level Security, Realtime Sync, Outbox Queue + `UUIDv7` Idempotency Keys).
- **UX & Visuals**: **100% [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines)** + **Hybrid 3D** (interactive 3D mascot **"Budi"** via RealityKit/SceneKit/Spline `.usdz` or Rive + lightweight 3D clay/isometric icons).
- **Localization**: Primary `id-ID` (`IDR` default, multi-currency supported) + `en-US` `.xcstrings`.

---

## 2. Seven Non-Negotiable Invariants

1. **Zero-Sum Double-Entry**: Every posted `JournalEntry` MUST satisfy `SUM(DEBIT amountMinor) == SUM(CREDIT amountMinor)` per currency leg (`>= 2` lines, `amountMinor > 0`).
2. **No Floating-Point Money**: Strictly use `Decimal` for calculations and `Int64` minor units (`BIGINT` in Postgres) for storage. `Double`/`Float` are forbidden for money (allowed only when mapping values into SwiftUI chart/geometry/animation rendering).
3. **Immutable Posted Entries**: Posted entries are append-only. Edits/deletes emit compensating reversals (`reversalOfID`). Inter-account transfers (Cash ↔ Bank ↔ E-Wallet ↔ Savings) are **asset-to-asset** movements, never expenses.
4. **Offline-First ACID Sync**: Every local mutation writes domain records + `SyncOutbox` with a `UUIDv7` `idempotencyKey` atomically. Server writes flow only through Supabase ACID RPCs with **RLS enabled on every table**.
5. **Financial Security & Privacy**: Tokens in Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), FaceID/TouchID lock gate, `.ultraThinMaterial` privacy blur when `scenePhase != .active`, `OSLog` `privacy: .private`, zero hardcoded secrets/`service_role` keys.
6. **iOS Sandbox–Compliant Auto-Capture**: Never design cross-app notification scraping (`NotificationListenerService`). Ingest bank/e-wallet alerts exclusively via **Apple Shortcuts + App Intents**, **VisionKit OCR**, **Voice/Chat NLP**, and **CSV/OFX/PDF Import** into a deduplicated Staging Queue.
7. **Apple HIG + Hybrid 3D Budgets**: Support Light/Dark Mode, Dynamic Type, VoiceOver, `44×44pt` targets, `.monospacedDigit()`, and mandatory `accessibilityReduceMotion` / Low Power Mode static fallbacks. Max `1` active live 3D viewport; `≤ 1.5 MB` per `.usdz`.

---

## 3. Six-Surface iOS Navigation Map

| Level | Surface | Core Purpose |
|---|---|---|
| Root / Gate | **Onboarding & Biometric Lock** | Initial account setup + FaceID/TouchID gate & privacy blur |
| Tab 1 | **Dashboard** | Net balance (Number Ticker), bank/e-wallet cards, savings, 3D mood mascot, recent transactions |
| Tab 2 | **Transactions** | Full ledger history, search, multi-facet filters, swipe actions, staging review banner |
| Center Action | **Quick Add Modal** | Elevated `+` trigger → detent sheet (Expense/Income/Transfer, custom numpad, OCR/Voice/Chat) |
| Tab 3 | **Analytics** | Interactive Donut (press-to-expand + center amount), bottom-up Bar Chart, Financial Health Score |
| Tab 4 | **Budgets & Settings** | Weekly/monthly/yearly budgets (color-shift bars), savings targets, bills, sync/import/Shortcuts, Split Bill/Utang-Piutang, export, widgets |

---

## 4. Five Mandatory Animation Pillars & Hybrid 3D

1. **Number Ticker / Rolling Counter** on balances, daily spend, and chart readouts (`.contentTransition(.numericText)` + `.monospacedDigit()`).
2. **Interactive Charts**: bottom-up growing monthly cashflow bars + press/drag-expanding `SectorMark` donut with haptic tick & center rolling detail.
3. **Budget & Savings Progress Bars**: progressive fill with smooth color shift (Emerald `<70%` → Amber `70–90%` → Crimson `>90%`).
4. **Navigation, Layout & Gesture Animations**: `matchedGeometryEffect`, tactile Quick Add bounce, detent sheets, swipe actions, pull-to-sync spring.
5. **Status, Security & Gamification**: FaceID shield morph, sync pulse, 3D trophy/coin milestone celebration + concise confetti burst.

---

## 5. Agent Routing Matrix (Mandatory Delegation)

Every task MUST be routed to the specialist agent that owns its domain. Do NOT perform multi-domain work in a single monolithic pass.

| Task / Domain | Specialist Agent | Skill (`SKILL.md`) | Blueprint Doc |
|---|---|---|---|
| Architecture, SwiftPM modules, `CoreContracts`, ADRs | `budgely-architect` | — | [`docs/05-AGENT-ORCHESTRATION.md`](./docs/05-AGENT-ORCHESTRATION.md) |
| Double-entry ledger, `Money`, transfers, FX, budget math | `budgely-ledger-engineer` | [`budgely-double-entry`](./.agents/skills/budgely-double-entry/SKILL.md) | [`docs/02-DOUBLE-ENTRY-AND-SYNC.md`](./docs/02-DOUBLE-ENTRY-AND-SYNC.md) |
| SwiftData, Supabase SQL/RLS/RPC, outbox sync, Keychain, FaceID | `budgely-sync-security` | [`budgely-sync-security`](./.agents/skills/budgely-sync-security/SKILL.md) | [`docs/02-DOUBLE-ENTRY-AND-SYNC.md`](./docs/02-DOUBLE-ENTRY-AND-SYNC.md) |
| 6 navigation surfaces, Apple HIG, Light/Dark, Dynamic Type, VoiceOver | `budgely-ios-ui` | [`budgely-ios-hig-ui`](./.agents/skills/budgely-ios-hig-ui/SKILL.md) | [`docs/01-PRD-AND-NAVIGATION.md`](./docs/01-PRD-AND-NAVIGATION.md) |
| 5 animation pillars, interactive Swift Charts, haptics, Hybrid 3D | `budgely-motion-3d` | [`budgely-motion-3d`](./.agents/skills/budgely-motion-3d/SKILL.md) | [`docs/03-DESIGN-MOTION-3D-SPEC.md`](./docs/03-DESIGN-MOTION-3D-SPEC.md) |
| OCR receipt scan, Voice/Chat NLP, Shortcuts App Intents, CSV/OFX/PDF import | `budgely-capture-ai` | [`budgely-auto-capture`](./.agents/skills/budgely-auto-capture/SKILL.md) | [`docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md`](./docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md) |
| Split Bill, Utang-Piutang, CSV/PDF/encrypted JSON export, WidgetKit | `budgely-collab-widgets` | [`budgely-widgets-collab`](./.agents/skills/budgely-widgets-collab/SKILL.md) | [`docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md`](./docs/04-AUTO-CAPTURE-COLLAB-WIDGETS.md) |
| Independent read-only audit (ledger, RLS, security, HIG, 3D perf) | `budgely-qa-auditor` | All 6 skills | [`docs/05-AGENT-ORCHESTRATION.md`](./docs/05-AGENT-ORCHESTRATION.md) |

---

## 6. Mandatory Execution Flow & Definition of Done

1. **Wave 0** — `budgely-architect` locks contracts/DTOs for cross-cutting changes.
2. **Wave 1** — `budgely-ledger-engineer` ∥ `budgely-sync-security` (disjoint paths).
3. **Wave 2** — `budgely-ios-ui` ∥ `budgely-motion-3d` ∥ `budgely-capture-ai` ∥ `budgely-collab-widgets`.
4. **Wave 3** — `budgely-qa-auditor` (strictly read-only) MUST return `PASS` (zero `CRITICAL` or `HIGH` issues).

**Definition of Done**: Every agent returns the standardized Handoff Report (`docs/05-AGENT-ORCHESTRATION.md`), automated checks/tests pass, all 7 invariants remain intact, and `budgely-qa-auditor` signs off `PASS`.
