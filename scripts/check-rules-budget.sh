#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKFLOW_ROOT="${1:-$(cd "$SCRIPT_DIR/.." && pwd)}"
WARN_FILE_BYTES=18000
MAX_FILE_BYTES=20000
WARN_TOTAL_BYTES=65000

echo "Running Rule & Skill Size Budget Check..."

failed=0
total_rules_bytes=0

check_file() {
  local f="$1"
  local count_toward_rules="$2"
  local size
  size=$(wc -c < "$f" | tr -d ' ')
  if [ "$count_toward_rules" -eq 1 ]; then
    total_rules_bytes=$((total_rules_bytes + size))
  fi
  if [ "$size" -gt "$MAX_FILE_BYTES" ]; then
    echo "  [FAIL] $(basename "$f"): ${size} B > ${MAX_FILE_BYTES} B cap (IDE truncates at 24,000 B)"
    failed=1
  elif [ "$size" -gt "$WARN_FILE_BYTES" ]; then
    echo "  [WARN] $(basename "$f"): ${size} B (approaching ${MAX_FILE_BYTES} B cap)"
  fi
}

[ -f "$WORKFLOW_ROOT/AGENTS.md" ] && check_file "$WORKFLOW_ROOT/AGENTS.md" 1
if [ -d "$WORKFLOW_ROOT/rules" ]; then
  for f in "$WORKFLOW_ROOT/rules"/*.md; do
    [ -f "$f" ] && check_file "$f" 1
  done
fi
if [ -d "$WORKFLOW_ROOT/skills" ]; then
  while IFS= read -r f; do
    check_file "$f" 0
  done < <(find "$WORKFLOW_ROOT/skills" -name "SKILL.md" -type f)
fi

echo "  Combined AGENTS.md + rules/*.md: ${total_rules_bytes} bytes"
if [ "$total_rules_bytes" -gt "$WARN_TOTAL_BYTES" ]; then
  echo "  [WARN] Combined rules size (${total_rules_bytes} B) is approaching the 20,000-token defaultRulesBudget."
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi
echo "  Rule & Skill Size Budget Check Passed."
