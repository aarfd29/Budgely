# GEMINI.md — Antigravity Guide for Budgely

Read and obey [`AGENTS.md`](./AGENTS.md) as the Single Source of Truth for Budgely's stack, 7 invariants, 6 navigation surfaces, 5 animation pillars, Hybrid 3D rules, and Agent Routing Matrix.

## 1. Multi-Agent Execution in Antigravity

Every specialist domain belongs to one of the **8 agents** registered in [`.agents/agents/roster.json`](./.agents/agents/roster.json) (prompts live in `.claude/agents/<name>.md` to keep zero drift with Claude Code):

1. Check `.agents/agents/roster.json` for `promptPath`, `enableWriteTools`, `ownedPaths`, `requiredSkills`, and `canRunInParallelWith`.
2. Instantiate specialists using `define_subagent` (loading the matching `.claude/agents/<name>.md` body as `system_prompt` and preserving `enableWriteTools: false` for `budgely-qa-auditor`).
3. Delegate work concurrently per wave using `invoke_subagent`:
   - Wave 0: `budgely-architect`
   - Wave 1: `budgely-ledger-engineer` ∥ `budgely-sync-security`
   - Wave 2: `budgely-ios-ui` ∥ `budgely-motion-3d` ∥ `budgely-capture-ai` ∥ `budgely-collab-widgets`
   - Wave 3: `budgely-qa-auditor` (mandatory read-only gatekeeper)
4. Only use `/swarm` when the user explicitly requests it; default to `define_subagent` / `invoke_subagent`.

## 2. Progressive-Disclosure Skills

Load skills on demand — do NOT preload all 6 unless auditing:
- [`.agents/skills/budgely-double-entry/SKILL.md`](./.agents/skills/budgely-double-entry/SKILL.md)
- [`.agents/skills/budgely-ios-hig-ui/SKILL.md`](./.agents/skills/budgely-ios-hig-ui/SKILL.md)
- [`.agents/skills/budgely-motion-3d/SKILL.md`](./.agents/skills/budgely-motion-3d/SKILL.md)
- [`.agents/skills/budgely-sync-security/SKILL.md`](./.agents/skills/budgely-sync-security/SKILL.md)
- [`.agents/skills/budgely-auto-capture/SKILL.md`](./.agents/skills/budgely-auto-capture/SKILL.md)
- [`.agents/skills/budgely-widgets-collab/SKILL.md`](./.agents/skills/budgely-widgets-collab/SKILL.md)

## 3. Lifecycle Hooks

[`.agents/hooks.json`](./.agents/hooks.json) enforces two automatic guardrails:
- **`SessionStart`** (`.agents/scripts/session-context.sh`): injects a concise reminder of the 8-agent roster and core invariants once per session.
- **`PreToolUse`** (`.agents/scripts/guard-financial-safety.sh`): blocks hardcoded private keys / Supabase `service_role` JWTs and blocks `Double`/`Float` monetary declarations inside financial domain Swift files (`Ledger/`, `Accounting/`, `Domain/Money`, `LedgerEngine.swift`, `Money.swift`).

## 4. Recommended Workflow

- Use **`/plan`** before starting any multi-agent sprint or cross-cutting epic (see roadmap in [`docs/05-AGENT-ORCHESTRATION.md`](./docs/05-AGENT-ORCHESTRATION.md)).
- Keep commits scoped per domain and never bypass `budgely-qa-auditor` before declaring a milestone complete.
