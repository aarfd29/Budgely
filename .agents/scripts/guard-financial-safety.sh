#!/usr/bin/env bash
set -euo pipefail

# Pass Python script via -c so stdin stays bound to the hook JSON payload.
python3 -c '
import json
import re
import sys

def allow() -> None:
    print(json.dumps({"decision": "allow"}))
    sys.exit(0)

def deny(reason: str) -> None:
    print(json.dumps({"decision": "deny", "reason": reason}))
    sys.exit(0)

try:
    raw = sys.stdin.read()
    payload = json.loads(raw) if raw.strip() else {}
except Exception:
    allow()

tool_call = payload.get("toolCall") or {}
args = tool_call.get("args") or {}
target_file = str(args.get("TargetFile") or "")
content = "\n".join([
    str(args.get("CodeContent") or ""),
    str(args.get("ReplacementContent") or ""),
])

if not content:
    allow()

# 1. Block hardcoded private keys
if re.search(r"-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----", content):
    deny("Budgely safety guard: hardcoded private key detected. Use iOS Keychain or external secret storage.")

# 2. Block hardcoded Supabase service_role JWT assignments (avoid prose false positives)
if re.search(r"(?i)SUPABASE_SERVICE_ROLE_KEY\s*[:=]\s*[\x27\"]eyJ", content):
    deny("Budgely safety guard: hardcoded Supabase service_role key detected. Never embed service_role keys in the repo or iOS app.")
if re.search(r"(?i)service_role[\x27\"]?\s*[:=]\s*[\x27\"]eyJhbGci", content):
    deny("Budgely safety guard: hardcoded service_role JWT token detected. Inject secrets safely outside source control.")

# 3. Block Double/Float declarations for monetary identifiers in financial domain Swift files
financial_path_patterns = (
    "/Ledger/",
    "/Accounting/",
    "/Domain/Money",
    "LedgerEngine.swift",
    "Money.swift",
)
if target_file.endswith(".swift") and any(p in target_file for p in financial_path_patterns):
    money_float_re = re.compile(
        r"\b(amount|balance|subtotal|tax|total|fee|price|budgetLimit|spentAmount|minorUnits)\s*:\s*(Double|Float)\b"
    )
    for line in content.splitlines():
        stripped = line.strip()
        if stripped.startswith("//") or stripped.startswith("/*") or stripped.startswith("*"):
            continue
        code_only = stripped.split("//", 1)[0]
        m = money_float_re.search(code_only)
        if m:
            deny(
                f"Budgely ledger guard: {m.group(0)!r} uses floating-point in {target_file!r}. "
                "Use Decimal for calculations or Int64 minor units for storage."
            )

allow()
'
