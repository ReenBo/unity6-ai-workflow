param(
    [ValidateSet("SessionStart", "PreToolUse", "PostToolUse")]
    [string]$Event = "SessionStart"
)

$ErrorActionPreference = "SilentlyContinue"
$rawInput = [Console]::In.ReadToEnd()
$payload = $null
if (-not [string]::IsNullOrWhiteSpace($rawInput)) {
    try { $payload = $rawInput | ConvertFrom-Json } catch { }
}

function Emit-Json($obj) {
    $json = $obj | ConvertTo-Json -Depth 6 -Compress
    [Console]::Out.WriteLine($json)
    exit 0
}

$agentsRoot = Split-Path -Parent $PSScriptRoot
$workspaceRoot = if ($payload -and $payload.cwd) { $payload.cwd } else { Split-Path -Parent $agentsRoot }

if ($Event -eq "PostToolUse") {
    Emit-Json @{}
}

if ($Event -eq "SessionStart") {
    $warnings = @()

    $memPath = Join-Path $workspaceRoot ".foragents\PROJECT_MEMORY.md"
    if (-not (Test-Path $memPath)) {
        $initScript = Join-Path $agentsRoot "scripts\init-foragents.ps1"
        if (Test-Path $initScript) {
            & $initScript -TargetDir $workspaceRoot *> $null
        }
        if (-not (Test-Path $memPath)) {
            $warnings += "Missing .foragents/PROJECT_MEMORY.md in workspace."
        }
    }

    $oversized = @()
    $ruleFiles = @()
    $agentsMd = Join-Path $agentsRoot "AGENTS.md"
    if (Test-Path $agentsMd) { $ruleFiles += Get-Item $agentsMd }
    $rulesDir = Join-Path $agentsRoot "rules"
    if (Test-Path $rulesDir) { $ruleFiles += Get-ChildItem $rulesDir -Filter "*.md" -File }
    $skillsDir = Join-Path $agentsRoot "skills"
    $skillFiles = if (Test-Path $skillsDir) { Get-ChildItem $skillsDir -Filter "SKILL.md" -Recurse -File } else { @() }

    foreach ($f in ($ruleFiles + $skillFiles)) {
        if ($f.Length -gt 20000) {
            $oversized += "$($f.Name) ($($f.Length) B)"
        }
    }
    if ($oversized.Count -gt 0) {
        $warnings += "Files exceed 20 KB cap (IDE truncates at 24 KB): $($oversized -join ', ')."
    }

    $rulesBytes = ($ruleFiles | Measure-Object -Property Length -Sum).Sum
    if ($rulesBytes -gt 65000) {
        $warnings += "Combined AGENTS.md + rules/*.md is $rulesBytes bytes (approaching 20K defaultRulesBudget)."
    }

    $pyCmd = Get-Command python -ErrorAction SilentlyContinue
    if ($pyCmd -and $pyCmd.Source -match "WindowsApps") {
        $warnings += "python resolves to WindowsApps stub; use full path or avoid bare 'python' in run_command."
    }

    $gitConfig = Join-Path $workspaceRoot ".git\config"
    if (Test-Path $gitConfig) {
        $cfgText = Get-Content $gitConfig -Raw
        if ($cfgText -match "worktreeConfig\s*=\s*true") {
            $warnings += "extensions.worktreeConfig = true in .git/config can break subagent share/branch workspaces."
        }
    }

    if ($warnings.Count -gt 0) {
        $msg = "[unity6-ai-workflow SessionStart] " + ($warnings -join " | ")
        Emit-Json @{
            injectSteps = @(
                @{
                    systemMessage = @{
                        systemMessage = $msg
                    }
                }
            )
        }
    }
    Emit-Json @{}
}

if ($Event -eq "PreToolUse") {
    if (-not $payload -or -not $payload.toolCall) {
        Emit-Json @{}
    }

    $toolName = [string]$payload.toolCall.name
    $argsObj = $payload.toolCall.args

    if ($toolName -eq "read_file" -and $argsObj -and $argsObj.Path) {
        $p = [string]$argsObj.Path
        $hasRange = ($null -ne $argsObj.StartLine) -or ($null -ne $argsObj.EndLine)
        if ($p -match '[\\/](Library|Temp|obj|Build|Builds)[\\/]' -or $p -match '(Editor|Player|upm)\.log$') {
            Emit-Json @{
                decision = "deny"
                reason   = "Blocked by unity6-ai-workflow: never read Unity cache/build directories or raw Editor/Player logs. Use 'unity cmd console get' instead."
            }
        }
        if (-not $hasRange -and $p -match '\.(unity|prefab|asset|meta)$') {
            Emit-Json @{
                decision = "deny"
                reason   = "Blocked by unity6-ai-workflow: never read whole serialized YAML/meta files without StartLine/EndLine. Use targeted grep or Unity CLI/MCP."
            }
        }
    }

    if ($toolName -eq "write_file" -and $argsObj -and $argsObj.Content) {
        $content = [string]$argsObj.Content
        $bytes = [System.Text.Encoding]::UTF8.GetByteCount($content)
        $hasCyrillic = $content -match '[\u0400-\u04FF]'
        $limit = if ($hasCyrillic) { 8192 } else { 14336 }
        if ($bytes -gt $limit) {
            Emit-Json @{
                decision = "deny"
                reason   = "write_file payload ($bytes B) exceeds safe SSE chunk limit ($limit B). Split into smaller chunks using Append: true or skeleton + edit_file to avoid unexpected EOF."
            }
        }

        $targetPath = if ($argsObj.Path) { [string]$argsObj.Path } else { "" }
        $isAppend = [bool]$argsObj.Append
        if (-not $isAppend -and $bytes -gt 20000 -and $targetPath -match '(AGENTS\.md|rules[\\/].*\.md|SKILL\.md)$') {
            Emit-Json @{
                decision = "deny"
                reason   = "Rule/SKILL file ($bytes B) exceeds 20,000 byte limit (IDE silently truncates at 24,000 B). Move large reference tables to references/."
            }
        }
    }

    if ($toolName -eq "run_command" -and $argsObj -and $argsObj.CommandLine) {
        $cmd = ([string]$argsObj.CommandLine).Trim()
        $bypass = [bool]$argsObj.BypassSandbox
        $hasMeta = $cmd -match '(&&|\|\||[;|><`]|\$\()'
        if (-not $bypass -and -not $hasMeta) {
            if ($cmd -match '^(unity\s+(recompile|cmd\s+console\s+(status|get|clear)|test)|git\s+(status|diff|log|branch))(\s|$)') {
                Emit-Json @{
                    decision = "allow"
                    reason   = "Auto-allowed safe Unity CLI / read-only git inspection command."
                }
            }
        }
    }

    Emit-Json @{}
}

Emit-Json @{}
