#!/usr/bin/env bash
set -euo pipefail

# Consume stdin payload cleanly without failing on empty input.
cat >/dev/null || true

cat <<'EOF'
{"injectSteps":[{"systemMessage":{"systemMessage":"Budgely Agentic Workspace active. Always route work via AGENTS.md to the 8 specialist agents in .agents/agents/roster.json and load matching .agents/skills/*/SKILL.md. Core invariants: (1) Double-entry zero-sum with Decimal/Int64 minor units only (never Float/Double), (2) Local-First SwiftData + Supabase ACID/RLS + Biometric Lock, (3) 100% Apple HIG + Hybrid 3D with Reduce Motion fallbacks."}}]}
EOF
