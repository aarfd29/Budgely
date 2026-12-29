---
description: Decompose a Budgely feature request and route each slice to the appropriate specialist sub-agent(s).
---

Read `AGENTS.md` and `.agents/agents/roster.json` first.

For the user's request: **$ARGUMENTS**

1. Classify which domain(s) are touched using the **Agent Routing Matrix** in `AGENTS.md`.
2. If the task crosses multiple domains or introduces new contracts, invoke **`budgely-architect`** first (Wave 0) to lock protocols and DTOs.
3. Dispatch Wave 1 (`budgely-ledger-engineer`, `budgely-sync-security`) and Wave 2 (`budgely-ios-ui`, `budgely-motion-3d`, `budgely-capture-ai`, `budgely-collab-widgets`) in parallel where file ownership does not overlap.
4. Require every agent to load its matching `.agents/skills/*/SKILL.md` and return the standardized Handoff Report (`docs/05-AGENT-ORCHESTRATION.md`).
5. Finish with **`budgely-qa-auditor`** (Wave 3, strictly read-only) before reporting completion.
