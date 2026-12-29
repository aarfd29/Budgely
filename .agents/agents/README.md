# Budgely Specialist Agents Registry (Antigravity)

This directory bridges **Antigravity** sub-agent delegation with the **Single Source of Truth** agent prompts stored in [`.claude/agents/`](../../.claude/agents/). Both Antigravity and Claude Code execute the exact same 8 specialist personas with zero prompt drift.

## How Antigravity Orchestrator Spawns Specialists

1. Read [`.agents/agents/roster.json`](./roster.json) to identify the specialist(s) matching the user's task.
2. Read the body of each agent's `promptPath` (e.g., `.claude/agents/budgely-ledger-engineer.md`, stripping YAML frontmatter if desired) and any `requiredSkills` (`SKILL.md`).
3. Register the agent with `define_subagent`:
   - `name`: exact `name` from `roster.json`
   - `description`: concise role summary
   - `system_prompt`: full prompt from `promptPath`
   - `enable_write_tools`: exact boolean from `roster.json` (`false` for `budgely-qa-auditor`!)
4. Dispatch independent agents concurrently using `invoke_subagent` (follow the wave ordering in [`docs/05-AGENT-ORCHESTRATION.md`](../../docs/05-AGENT-ORCHESTRATION.md)).
5. Always run **`budgely-qa-auditor`** last before marking a multi-domain milestone complete.

## Roster Summary

| Agent | Write Tools | Primary Domain |
|---|---|---|
| `budgely-architect` | `true` | Module boundaries, `CoreContracts`, ADRs |
| `budgely-ledger-engineer` | `true` | Double-entry engine, `Decimal`/`Int64`, FX, transfers |
| `budgely-sync-security` | `true` | SwiftData, Supabase ACID/RLS, Outbox, Keychain, Biometric |
| `budgely-ios-ui` | `true` | Apple HIG across 6 navigation surfaces, Dynamic Type, VoiceOver |
| `budgely-motion-3d` | `true` | 5 animation pillars, interactive Swift Charts, Hybrid 3D |
| `budgely-capture-ai` | `true` | OCR, Voice/Chat NLP, Shortcuts App Intents, CSV/OFX/PDF import |
| `budgely-collab-widgets` | `true` | Split Bill, Utang-Piutang, Exports, WidgetKit & App Groups |
| `budgely-qa-auditor` | **`false`** (read-only) | Financial, security, HIG, accessibility, and 3D gatekeeper |
