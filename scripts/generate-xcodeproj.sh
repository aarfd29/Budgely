#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
SPEC_PATH="${REPO_ROOT}/project.yml"
PBXPROJ_PATH="${REPO_ROOT}/Budgely.xcodeproj/project.pbxproj"

if ! command -v xcodegen >/dev/null 2>&1; then
  cat >&2 <<'EOF'
error: xcodegen is not installed.
Install it on macOS with Homebrew:
  brew install xcodegen
Then re-run:
  ./scripts/generate-xcodeproj.sh
EOF
  exit 1
fi

if [[ ! -f "${SPEC_PATH}" ]]; then
  echo "error: XcodeGen spec not found at ${SPEC_PATH}" >&2
  exit 1
fi

echo "Generating Budgely.xcodeproj from project.yml..."
xcodegen generate --spec "${SPEC_PATH}" --project "${REPO_ROOT}"

if [[ ! -f "${PBXPROJ_PATH}" ]]; then
  echo "error: Expected generated project file missing at ${PBXPROJ_PATH}" >&2
  exit 1
fi

cat <<'EOF'
Success: Generated Budgely.xcodeproj.

Next steps:
  1. Open in Xcode:
       open Budgely.xcodeproj
  2. Set your Apple Developer Team & confirm App Group (group.com.budgely.app)
     on BudgelyApp, BudgelyWidgetsExtension, and BudgelyShareAppExtension.
  3. Build for iOS Simulator:
       xcodebuild -project Budgely.xcodeproj \
         -scheme BudgelyApp \
         -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
         build
EOF
