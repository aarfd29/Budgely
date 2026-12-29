# Budgely — Multi-Agent Orchestration & Roadmap

> **Principle**: One feature, many specialists. No monolithic single-agent edits across unrelated layers.
> **Compatibility**: Works seamlessly in **Antigravity** (`.agents/agents/roster.json` + `.agents/skills/`) and **Claude Code** (`.claude/agents/*.md` + `.claude/commands/`).

---

## 1. Orchestration Topology

```mermaid
flowchart TD
    Req["User Prompt / Epic"] --> Orch["Orchestrator\n(AGENTS.md / GEMINI.md / CLAUDE.md)"]
    Orch --> Arch["budgely-architect\nModule Plan, Protocols & ADR"]
    Arch --> Wave1["Wave 1 — Core Data & Contracts (Parallel)"]
    Wave1 --> Ledger["budgely-ledger-engineer"]
    Wave1 --> Sync["budgely-sync-security"]
    Wave1 --> Wave2["Wave 2 — Features & Experience (Parallel)"]
    Wave2 --> UI["budgely-ios-ui"]
    Wave2 --> Motion["budgely-motion-3d"]
    Wave2 --> Capture["budgely-capture-ai"]
    Wave2 --> Collab["budgely-collab-widgets"]
    Ledger & Sync & UI & Motion & Capture & Collab --> QA["budgely-qa-auditor\n(Read-Only Gatekeeper)"]
    QA -->|"PASS"| Merge["Complete & Ready to Merge"]
    QA -->|"FAIL (Actionable Findings)"| Orch
```

---

## 2. Parallel Execution Rules

| Wave | Agents Allowed in Parallel | Reason |
|---|---|---|
| **Wave 0 (Plan)** | `budgely-architect` (solo) | Locks Swift Package module boundaries, DTOs, and protocol contracts before parallel coding begins. |
| **Wave 1 (Core)** | `budgely-ledger-engineer` ∥ `budgely-sync-security` | Ledger domain (`Sources/Ledger/`) and sync/security infrastructure (`Sources/Sync/`, `Sources/Security/`, `supabase/`) operate on disjoint paths after contracts are locked. |
| **Wave 2 (Product)** | `budgely-ios-ui` ∥ `budgely-motion-3d` ∥ `budgely-capture-ai` ∥ `budgely-collab-widgets` | Each owns separate folders; coordinate only via published domain protocols from Wave 0/1. |
| **Wave 3 (Audit)** | `budgely-qa-auditor` (solo, read-only) | Verifies zero-sum math, RLS, security, HIG compliance, Reduce Motion, and 3D performance budgets before closing the task. |

---

## 3. Standardized Handoff Contract

Every specialist agent MUST finish its turn with a structured handoff block so the orchestrator (and next agent) has zero ambiguity:

```markdown
### Handoff Report — <agent-name>
- **Status**: COMPLETE | BLOCKED | NEEDS_DECISION
- **Files Created/Modified**: [exact relative paths]
- **Contracts Exposed / Changed**: [protocols, RPCs, DTOs, tokens]
- **Invariants Verified**:
  - [ ] No Float/Double used for money
  - [ ] Balanced double-entry preserved (if ledger touched)
  - [ ] RLS / Keychain / Privacy rules honored (if data/security touched)
  - [ ] Apple HIG & Reduce Motion fallback present (if UI/motion/3D touched)
- **Checks Run & Result**: [commands/tests + pass/fail output summary]
- **Next Recommended Agent(s)**: [e.g., budgely-qa-auditor]
- **Open Risks / Assumptions**: [concise bullets or "None"]
```

---

## 4. QA Auditor Gate Criteria

`budgely-qa-auditor` is **strictly read-only** and rejects any handoff (`FAIL`) if it finds a `CRITICAL` or `HIGH` issue:
- `CRITICAL`: Unbalanced journal entry path; `Float`/`Double` monetary field; missing RLS policy; hardcoded `service_role`/private key; silent overwrite of posted ledger entries; plaintext sensitive token storage.
- `HIGH`: Inter-account transfer counted as expense/income; missing `accessibilityReduceMotion` fallback for 3D/tickers; real-time 3D viewport inside scrolling list cell; broken VoiceOver/Dynamic Type layout; unescaped CSV export formula injection.
- `MEDIUM`: Missing haptic feedback on primary interaction; missing empty state; USDZ file exceeding 1.5 MB budget.
- `LOW`: Minor naming drift or style polish suggestion.

---

## 5. Planned App Implementation Roadmap (Next Phases)

| Sprint | Milestone | Lead Agent(s) | Exit Criteria |
|---|---|---|---|
| **Sprint 0** | **Agentic Coding Foundation** *(Current Phase)* | Orchestrator | Root guides, 8 agents, 6 skills, hooks, and 5 blueprint docs validated. |
| **Sprint 1** | **Swift Package Skeleton + Double-Entry Engine** | `budgely-architect`, `budgely-ledger-engineer`, `budgely-qa-auditor` | `Money`, `Account`, `JournalEntry`, `JournalLine`, transfer/FX/reversal unit tests passing with zero-sum invariants. |
| **Sprint 2** | **Local-First SwiftData + Supabase + Biometric Gate** | `budgely-sync-security`, `budgely-qa-auditor` | Migrations + RLS SQL, `post_journal_entry` ACID RPC, Outbox queue, Keychain, FaceID/TouchID gate + privacy blur. |
| **Sprint 3** | **Design System, Hybrid 3D & Core 6 Surfaces** | `budgely-ios-ui`, `budgely-motion-3d`, `budgely-qa-auditor` | Onboarding/Lock, Dashboard, Transactions, Quick Add Modal, Analytics (interactive donut + bars), Budgets & Settings (color-shift bars), Number Ticker + Mascot "Budi". |
| **Sprint 4** | **Auto-Capture Pipeline & Collaboration** | `budgely-capture-ai`, `budgely-collab-widgets`, `budgely-qa-auditor` | OCR receipt scanner, Voice/Chat NLP, Apple Shortcuts AppIntent, CSV/OFX/PDF importer, Staging Queue, Split Bill & Utang-Piutang. |
| **Sprint 5** | **WidgetKit, Export, Polish & App Store Audit** | `budgely-collab-widgets`, `budgely-motion-3d`, `budgely-qa-auditor` | Small/Medium/Large + Lock Screen widgets, interactive Quick-Add widget intents, CSV/PDF/encrypted JSON export, full HIG + 120fps + security sign-off. |
