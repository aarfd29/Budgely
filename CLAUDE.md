# CLAUDE.md — Claude Code Guide for Budgely

Read and obey [`AGENTS.md`](./AGENTS.md) as the Single Source of Truth for Budgely's stack, 7 invariants, 6 navigation surfaces, 5 animation pillars, Hybrid 3D rules, and Agent Routing Matrix.

## 1. Specialist Sub-Agents (`.claude/agents/`)

Delegate every task to the matching sub-agent instead of editing across unrelated layers in one pass:

- `budgely-architect` — [`.claude/agents/budgely-architect.md`](./.claude/agents/budgely-architect.md) (Wave 0: contracts & SwiftPM architecture)
- `budgely-ledger-engineer` — [`.claude/agents/budgely-ledger-engineer.md`](./.claude/agents/budgely-ledger-engineer.md) (Wave 1: double-entry & `Decimal`/`Int64`)
- `budgely-sync-security` — [`.claude/agents/budgely-sync-security.md`](./.claude/agents/budgely-sync-security.md) (Wave 1: SwiftData, Supabase ACID/RLS, Keychain, FaceID)
- `budgely-ios-ui` — [`.claude/agents/budgely-ios-ui.md`](./.claude/agents/budgely-ios-ui.md) (Wave 2: 6 navigation surfaces & Apple HIG)
- `budgely-motion-3d` — [`.claude/agents/budgely-motion-3d.md`](./.claude/agents/budgely-motion-3d.md) (Wave 2: 5 animation pillars, charts & Hybrid 3D)
- `budgely-capture-ai` — [`.claude/agents/budgely-capture-ai.md`](./.claude/agents/budgely-capture-ai.md) (Wave 2: OCR, Voice/Chat NLP, Shortcuts, imports)
- `budgely-collab-widgets` — [`.claude/agents/budgely-collab-widgets.md`](./.claude/agents/budgely-collab-widgets.md) (Wave 2: Split Bill, Utang-Piutang, exports, WidgetKit)
- `budgely-qa-auditor` — [`.claude/agents/budgely-qa-auditor.md`](./.claude/agents/budgely-qa-auditor.md) (Wave 3: **read-only** gatekeeper)

## 2. Custom Slash Commands

- `/route <request>` — [`.claude/commands/route.md`](./.claude/commands/route.md): decompose and dispatch a feature across waves of specialist sub-agents.
- `/audit [scope]` — [`.claude/commands/audit.md`](./.claude/commands/audit.md): run `budgely-qa-auditor` across financial, security, HIG, motion/3D, and sync checks.

## 3. On-Demand Reference Map

- Skills: `.agents/skills/<skill-name>/SKILL.md` (load only the skill matching the active agent).
- Blueprints: `docs/01-PRD-AND-NAVIGATION.md` through `docs/05-AGENT-ORCHESTRATION.md`.
- Security defaults: [`.claude/settings.json`](./.claude/settings.json) denies reading `.env*`, signing certificates, and force-pushes.

## 4. Verification Before Finishing

Every change must end with the standardized Handoff Report (`docs/05-AGENT-ORCHESTRATION.md`) and a `PASS` verdict from `budgely-qa-auditor` with zero open `CRITICAL` or `HIGH` findings.
