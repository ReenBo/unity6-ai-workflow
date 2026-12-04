param(
    [string]$WorkflowRoot = (Split-Path -Parent $PSScriptRoot),
    [int]$WarnFileBytes = 18000,
    [int]$MaxFileBytes = 20000,
    [int]$WarnTotalRulesBytes = 65000
)

Write-Host "Running Rule & Skill Size Budget Check..." -ForegroundColor Cyan

$targets = @()
$agentsMd = Join-Path $WorkflowRoot "AGENTS.md"
if (Test-Path $agentsMd) { $targets += Get-Item $agentsMd }

$rulesDir = Join-Path $WorkflowRoot "rules"
if (Test-Path $rulesDir) {
    $targets += Get-ChildItem -Path $rulesDir -Filter "*.md" -File
}

$ruleBytes = ($targets | Measure-Object -Property Length -Sum).Sum
if (-not $ruleBytes) { $ruleBytes = 0 }

$skillsDir = Join-Path $WorkflowRoot "skills"
if (Test-Path $skillsDir) {
    $targets += Get-ChildItem -Path $skillsDir -Filter "SKILL.md" -Recurse -File
}

$failed = $false
foreach ($file in $targets) {
    if ($file.Length -gt $MaxFileBytes) {
        Write-Host "  [FAIL] $($file.Name): $($file.Length) B > $MaxFileBytes B cap (IDE truncates at 24,000 B)" -ForegroundColor Red
        $failed = $true
    } elseif ($file.Length -gt $WarnFileBytes) {
        Write-Host "  [WARN] $($file.Name): $($file.Length) B (approaching $MaxFileBytes B cap)" -ForegroundColor Yellow
    }
}

Write-Host "  Combined AGENTS.md + rules/*.md: $ruleBytes bytes" -ForegroundColor Gray
if ($ruleBytes -gt $WarnTotalRulesBytes) {
    Write-Host "  [WARN] Combined rules size ($ruleBytes B) is approaching the 20,000-token defaultRulesBudget." -ForegroundColor Yellow
}

if ($failed) {
    exit 1
}

Write-Host "  Rule & Skill Size Budget Check Passed." -ForegroundColor Green
exit 0
