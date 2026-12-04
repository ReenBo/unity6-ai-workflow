#!/usr/bin/env bash
# Lightweight Unix fallback handler for Antigravity IDE hooks (.agents/hooks.json)
EVENT="${1:-SessionStart}"

if command -v python3 >/dev/null 2>&1; then
  python3 - "$EVENT" <<'PYEOF'
import json, os, re, sys
from pathlib import Path

event = sys.argv[1] if len(sys.argv) > 1 else "SessionStart"
raw = sys.stdin.read().strip()
payload = {}
if raw:
    try:
        payload = json.loads(raw)
    except Exception:
        payload = {}

def emit(obj):
    sys.stdout.write(json.dumps(obj, separators=(",", ":")) + "\n")
    sys.exit(0)

agents_root = Path(__file__).resolve().parent.parent
workspace_root = Path(payload.get("cwd") or agents_root.parent)

if event == "SessionStart":
    warnings = []
    if not (workspace_root / ".foragents" / "PROJECT_MEMORY.md").exists():
        warnings.append("Missing .foragents/PROJECT_MEMORY.md in workspace.")
    rule_files = []
    if (agents_root / "AGENTS.md").exists():
        rule_files.append(agents_root / "AGENTS.md")
    if (agents_root / "rules").is_dir():
        rule_files.extend((agents_root / "rules").glob("*.md"))
    skill_files = list((agents_root / "skills").glob("*/SKILL.md")) if (agents_root / "skills").is_dir() else []
    oversized = [f"{f.name} ({f.stat().st_size} B)" for f in rule_files + skill_files if f.stat().st_size > 20000]
    if oversized:
        warnings.append(f"Files exceed 20 KB cap (IDE truncates at 24 KB): {', '.join(oversized)}.")
    git_cfg = workspace_root / ".git" / "config"
    if git_cfg.exists() and re.search(r"worktreeConfig\s*=\s*true", git_cfg.read_text(errors="ignore")):
        warnings.append("extensions.worktreeConfig = true in .git/config can break subagent share/branch workspaces.")
    if warnings:
        emit({"injectSteps": [{"systemMessage": {"systemMessage": "[unity6-ai-workflow SessionStart] " + " | ".join(warnings)}}]})
    emit({})

if event == "PreToolUse":
    tc = payload.get("toolCall") or {}
    name = tc.get("name", "")
    args = tc.get("args") or {}
    if name == "read_file" and args.get("Path"):
        p = str(args["Path"])
        has_range = args.get("StartLine") is not None or args.get("EndLine") is not None
        if re.search(r"[\\/](Library|Temp|obj|Build|Builds)[\\/]", p) or re.search(r"(Editor|Player|upm)\.log$", p):
            emit({"decision": "deny", "reason": "Blocked by unity6-ai-workflow: never read Unity cache/build dirs or raw logs."})
        if not has_range and re.search(r"\.(unity|prefab|asset|meta)$", p):
            emit({"decision": "deny", "reason": "Blocked by unity6-ai-workflow: specify StartLine/EndLine or use Unity CLI/MCP."})
    if name == "write_file" and args.get("Content"):
        content = str(args["Content"])
        b = len(content.encode("utf-8"))
        limit = 8192 if re.search(r"[\u0400-\u04FF]", content) else 14336
        if b > limit:
            emit({"decision": "deny", "reason": f"write_file payload ({b} B) exceeds safe SSE chunk limit ({limit} B). Split into chunks."})
    if name == "run_command" and args.get("CommandLine") and not args.get("BypassSandbox"):
        cmd = str(args["CommandLine"]).strip()
        if not re.search(r"(&&|\|\||[;|><`]|\$\()", cmd) and re.match(r"^(unity\s+(recompile|cmd\s+console\s+(status|get|clear)|test)|git\s+(status|diff|log|branch))(\s|$)", cmd):
            emit({"decision": "allow", "reason": "Auto-allowed safe Unity CLI / read-only git inspection command."})
    emit({})

emit({})
PYEOF
  exit 0
fi

echo "{}"
