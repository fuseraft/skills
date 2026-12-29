<#
.SYNOPSIS
  Aggregates one eval iteration into benchmark.json and prints the pattern analysis.

.DESCRIPTION
  Reads every run's grading.json and timing.json under <workspace>\iteration-N and writes
  <workspace>\iteration-N\benchmark.json:
    run_summary{ <config>{pass_rate, time_seconds, tokens, cost_usd : {mean, stddev}}, delta{...} }
  where delta is with_skill minus the baseline configuration (what the skill buys and costs).

  Then prints the "analyzing patterns" findings from agentskills.io:
    - assertions that pass in every configuration  -> remove or replace (they measure nothing)
    - assertions that fail in every configuration  -> broken assertion or too-hard case
    - assertions that pass only with the skill     -> the skill's value; study why
    - assertions that pass inconsistently across runs -> flaky eval or ambiguous instructions
    - time or token outliers (over 2x the median)  -> read that transcript
    - baseline runs that loaded the skill          -> contaminated baseline, invalid comparison
    - with_skill runs where the skill was never loaded -> the description did not trigger

  Read-only apart from writing benchmark.json.

.PARAMETER Skill
  Path to the skill directory (names the workspace).
.PARAMETER Iteration
  Iteration to summarise. Default: the latest.
.PARAMETER Compare
  Also compare against another iteration number (prints pass-rate change per configuration).

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Measure-SkillEval.ps1 -Skill C:\src\skills\csv-analyzer
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Skill,
    [string]$Workspace = '',
    [int]$Iteration = 0,
    [int]$Compare = 0,
    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'SkillEval.Common.ps1')

$info = Get-SkillInfo -SkillPath $Skill
if (-not $Workspace) { $Workspace = Join-Path (Split-Path -Parent $info.Path) ($info.Name + '-workspace') }
if ($Iteration -le 0) {
    $max = 0
    Get-ChildItem -LiteralPath $Workspace -Directory -Filter 'iteration-*' -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Name -match '^iteration-(\d+)$') { $n = [int]$Matches[1]; if ($n -gt $max) { $max = $n } }
    }
    if ($max -eq 0) { throw "No iteration folders in $Workspace" }
    $Iteration = $max
}

function Get-IterationRuns {
    # One row per graded run: Eval dir, Config, Run, pass_rate, time, tokens, cost, loaded, assertions
    param([string]$IterDir)
    $rows = New-Object System.Collections.ArrayList
    foreach ($g in Get-ChildItem -LiteralPath $IterDir -Recurse -File -Filter 'grading.json') {
        $runDir = Split-Path -Parent $g.FullName
        # Build the path below iteration-N by walking up by name. Comparing path strings breaks when
        # Windows reports the same folder as both a short (8.3) and a long path.
        $relList = New-Object System.Collections.ArrayList
        $cur = $runDir
        while ($cur -and (Split-Path -Leaf $cur) -notmatch '^iteration-\d+$') {
            $relList.Insert(0, (Split-Path -Leaf $cur))
            $cur = Split-Path -Parent $cur
        }
        $rel = @($relList)
        if ($rel.Count -lt 2) { continue }
        $timing = $null
        $tp = Join-Path $runDir 'timing.json'
        if (Test-Path -LiteralPath $tp) { $timing = Read-JsonFile $tp }
        $grade = Read-JsonFile $g.FullName
        $run = 1
        if ($rel.Count -ge 3 -and $rel[2] -match '^run-(\d+)$') { $run = [int]$Matches[1] }
        [void]$rows.Add([pscustomobject]@{
            Eval = $rel[0]; Config = $rel[1]; Run = $run; RunDir = $runDir
            PassRate = [double]$grade.summary.pass_rate
            Seconds = [double](Get-PropOrDefault $timing 'duration_ms' 0) / 1000.0
            Tokens = [double](Get-PropOrDefault $timing 'total_tokens' 0)
            Cost = [double](Get-PropOrDefault $timing 'cost_usd' 0)
            Loaded = [bool](Get-PropOrDefault $timing 'skill_loaded' $false)
            RunOk = [bool](Get-PropOrDefault $timing 'ok' $true)
            Assertions = @($grade.assertion_results)
        })
    }
    return $rows
}

$iterDir = Join-Path $Workspace "iteration-$Iteration"
if (-not (Test-Path -LiteralPath $iterDir)) { throw "Not found: $iterDir" }
$rows = @(Get-IterationRuns -IterDir $iterDir)
if ($rows.Count -eq 0) { throw "No grading.json under $iterDir. Run Invoke-SkillEvalGrader.ps1 first." }

$configs = @($rows | ForEach-Object { $_.Config } | Select-Object -Unique)
$summary = [ordered]@{}
foreach ($c in $configs) {
    $cr = @($rows | Where-Object { $_.Config -eq $c })
    $summary[$c] = [ordered]@{
        runs = $cr.Count
        pass_rate = (Get-Stat ([double[]]@($cr | ForEach-Object { $_.PassRate })))
        time_seconds = (Get-Stat ([double[]]@($cr | ForEach-Object { $_.Seconds })))
        tokens = (Get-Stat ([double[]]@($cr | ForEach-Object { $_.Tokens })))
        cost_usd = (Get-Stat ([double[]]@($cr | ForEach-Object { $_.Cost })))
    }
}
$base = $null
foreach ($c in 'without_skill', 'old_skill') { if ($configs -contains $c) { $base = $c; break } }
if ($summary.Contains('with_skill') -and $base) {
    $summary['delta'] = [ordered]@{
        vs = $base
        pass_rate = [Math]::Round($summary['with_skill'].pass_rate.mean - $summary[$base].pass_rate.mean, 4)
        time_seconds = [Math]::Round($summary['with_skill'].time_seconds.mean - $summary[$base].time_seconds.mean, 2)
        tokens = [Math]::Round($summary['with_skill'].tokens.mean - $summary[$base].tokens.mean, 0)
        cost_usd = [Math]::Round($summary['with_skill'].cost_usd.mean - $summary[$base].cost_usd.mean, 4)
    }
}

# ---- per-assertion pattern analysis
$flags = New-Object System.Collections.ArrayList
$byAssertion = @{}   # key: eval|text -> config -> list of bools
foreach ($r in $rows) {
    foreach ($a in $r.Assertions) {
        $k = $r.Eval + '|' + $a.text
        if (-not $byAssertion.ContainsKey($k)) { $byAssertion[$k] = @{} }
        if (-not $byAssertion[$k].ContainsKey($r.Config)) { $byAssertion[$k][$r.Config] = New-Object System.Collections.ArrayList }
        [void]$byAssertion[$k][$r.Config].Add([bool]$a.passed)
    }
}
foreach ($k in $byAssertion.Keys) {
    $parts = $k.Split('|', 2)
    $cfgs = $byAssertion[$k]
    $allPass = $true; $allFail = $true; $flaky = $false
    foreach ($c in $cfgs.Keys) {
        $v = @($cfgs[$c])
        $p = @($v | Where-Object { $_ }).Count
        if ($p -ne $v.Count) { $allPass = $false }
        if ($p -ne 0) { $allFail = $false }
        if ($p -gt 0 -and $p -lt $v.Count) { $flaky = $true }
    }
    $withP = $null; $baseP = $null
    if ($cfgs.ContainsKey('with_skill')) { $v = @($cfgs['with_skill']); $withP = (@($v | Where-Object { $_ }).Count / $v.Count) }
    if ($base -and $cfgs.ContainsKey($base)) { $v = @($cfgs[$base]); $baseP = (@($v | Where-Object { $_ }).Count / $v.Count) }
    $multi = ($cfgs.Count -gt 1)
    if ($multi -and $allPass) { [void]$flags.Add([pscustomobject]@{ Kind = 'ALWAYS-PASS'; Eval = $parts[0]; Text = $parts[1]; Note = 'passes in every configuration: measures nothing; remove or tighten' }) }
    elseif ($allFail) { [void]$flags.Add([pscustomobject]@{ Kind = 'ALWAYS-FAIL'; Eval = $parts[0]; Text = $parts[1]; Note = 'fails everywhere: broken assertion, too-hard case, or wrong check' }) }
    elseif ($null -ne $withP -and $null -ne $baseP -and $withP -gt $baseP) { [void]$flags.Add([pscustomobject]@{ Kind = 'SKILL-VALUE'; Eval = $parts[0]; Text = $parts[1]; Note = ("with skill {0:P0} vs {1} {2:P0}: study which instruction caused it" -f $withP, $base, $baseP) }) }
    elseif ($null -ne $withP -and $null -ne $baseP -and $withP -lt $baseP) { [void]$flags.Add([pscustomobject]@{ Kind = 'SKILL-REGRESSION'; Eval = $parts[0]; Text = $parts[1]; Note = ("with skill {0:P0} vs {1} {2:P0}: the skill made this worse" -f $withP, $base, $baseP) }) }
    if ($flaky) { [void]$flags.Add([pscustomobject]@{ Kind = 'FLAKY'; Eval = $parts[0]; Text = $parts[1]; Note = 'passes on some runs and fails on others: ambiguous instructions or a flaky eval' }) }
}

# ---- outliers, contamination, non-triggering
$med = { param($v) $s = @($v | Sort-Object); if ($s.Count -eq 0) { return 0 }; return $s[[int][Math]::Floor(($s.Count - 1) / 2)] }
$medT = & $med @($rows | ForEach-Object { $_.Seconds })
$medK = & $med @($rows | ForEach-Object { $_.Tokens })
foreach ($r in $rows) {
    $where = "$($r.Eval) / $($r.Config) / run $($r.Run)"
    if ($medT -gt 0 -and $r.Seconds -gt 2 * $medT) { [void]$flags.Add([pscustomobject]@{ Kind = 'SLOW'; Eval = $r.Eval; Text = $where; Note = ("{0:N0}s vs median {1:N0}s: read its transcript" -f $r.Seconds, $medT) }) }
    if ($medK -gt 0 -and $r.Tokens -gt 2 * $medK) { [void]$flags.Add([pscustomobject]@{ Kind = 'TOKEN-HEAVY'; Eval = $r.Eval; Text = $where; Note = ("{0:N0} tokens vs median {1:N0}: read its transcript" -f $r.Tokens, $medK) }) }
    if ($r.Config -ne 'with_skill' -and $r.Loaded) { [void]$flags.Add([pscustomobject]@{ Kind = 'CONTAMINATED'; Eval = $r.Eval; Text = $where; Note = 'baseline run loaded the skill: comparison invalid' }) }
    if ($r.Config -eq 'with_skill' -and -not $r.Loaded) { [void]$flags.Add([pscustomobject]@{ Kind = 'NOT-LOADED'; Eval = $r.Eval; Text = $where; Note = 'skill never loaded: description did not trigger, so this run measures no skill' }) }
    if (-not $r.RunOk) { [void]$flags.Add([pscustomobject]@{ Kind = 'RUN-FAILED'; Eval = $r.Eval; Text = $where; Note = 'run errored or timed out: grade is not meaningful' }) }
}

$bench = [ordered]@{ skill = $info.Name; iteration = $Iteration; run_summary = $summary }
Write-JsonFile (Join-Path $iterDir 'benchmark.json') $bench

if ($AsJson) { [ordered]@{ benchmark = $bench; findings = @($flags) } | ConvertTo-Json -Depth 12; return }

Write-Host ("Benchmark: {0} iteration {1}" -f $info.Name, $Iteration)
foreach ($c in $configs) {
    $s = $summary[$c]
    Write-Host ("  {0,-14} runs={1}  pass_rate {2:P0} (sd {3:N2})  time {4:N1}s  tokens {5:N0}  cost `${6:N4}" -f `
        $c, $s.runs, $s.pass_rate.mean, $s.pass_rate.stddev, $s.time_seconds.mean, $s.tokens.mean, $s.cost_usd.mean)
}
if ($summary.Contains('delta')) {
    $d = $summary['delta']
    Write-Host ("  delta vs {0}: pass_rate {1:+0.0%;-0.0%;0.0%}  time {2:+0.0;-0.0}s  tokens {3:+0;-0}  cost {4:+0.0000;-0.0000}" -f $d.vs, $d.pass_rate, $d.time_seconds, $d.tokens, $d.cost_usd)
}
if ($Compare -gt 0) {
    $other = Join-Path $Workspace "iteration-$Compare\benchmark.json"
    if (Test-Path -LiteralPath $other) {
        $ob = Read-JsonFile $other
        foreach ($c in $configs) {
            $oc = Get-PropOrDefault $ob.run_summary $c
            if ($oc) { Write-Host ("  vs iteration {0}: {1} pass_rate {2:P0} -> {3:P0}" -f $Compare, $c, $oc.pass_rate.mean, $summary[$c].pass_rate.mean) }
        }
    }
    else { Write-Host "  (no benchmark.json in iteration-$Compare; run Measure-SkillEval.ps1 on it first)" }
}
Write-Host ""
if ($flags.Count -eq 0) { Write-Host 'No pattern findings.' }
else {
    Write-Host 'Findings:'
    $flags | Sort-Object Kind, Eval | ForEach-Object { Write-Host ("  {0,-16} {1} | {2}`n                   {3}" -f $_.Kind, $_.Eval, $_.Text, $_.Note) }
}
Write-Host ""
Write-Host "Wrote $(Join-Path $iterDir 'benchmark.json')"
