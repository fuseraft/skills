<#
.SYNOPSIS
  Runs a skill's output-quality evals: every test case with the skill and against a baseline.

.DESCRIPTION
  Reads <skill>\evals\evals.json and, for each test case, runs `fuseraft exec` headlessly in a fresh
  working folder, once per configuration:
    with_skill     the skill is copied into the run folder's .agents\skills\
    without_skill  no copy of the skill (default baseline)
    old_skill      a previous snapshot of the skill (-Baseline old_skill -BaselineSkill <snapshot>)
  Each run gets a clean context: a new process in a new folder, so nothing leaks between runs.

  Layout written (matches agentskills.io "Evaluating skill output quality"):
    <workspace>\iteration-N\eval-<id|slug>\<config>\outputs\      files the run produced (and its inputs)
    <workspace>\iteration-N\eval-<id|slug>\<config>\timing.json   tokens, duration, cost, skill_loaded
    <workspace>\iteration-N\eval-<id|slug>\<config>\reply.md      the run's final reply
    <workspace>\iteration-N\eval-<id|slug>\<config>\transcript.jsonl
  With -Runs greater than 1 each configuration has run-1, run-2, ... subfolders holding those files.

  Refuses to start if a skill of the same name is installed globally (~\.fuseraft\skills): it would be
  visible to the baseline too and invalidate the comparison. Use -AllowGlobalInstall to override.

  Approval mode: -Approve edits (default) lets a run change files inside its own folder but not run
  shell, git or http. Use -Approve all only for skills that need scripts, and only on a machine and
  prompt set you trust: it runs shell commands unprompted (still confined to the run folder).

.PARAMETER Skill
  Path to the skill directory under test.
.PARAMETER Workspace
  Where results go. Default: a sibling folder named <skill-name>-workspace.
.PARAMETER Iteration
  Iteration number. Default: the next unused number.
.PARAMETER Baseline
  without_skill (default), old_skill, or none (with_skill only).
.PARAMETER BaselineSkill
  Path to the snapshot of the previous skill version. Required for -Baseline old_skill.
.PARAMETER EvalId
  Run only these eval ids (or slugs).
.PARAMETER Runs
  Runs per eval per configuration. Use 3 or more before trusting stddev.
.PARAMETER Throttle
  Maximum simultaneous runs. Default 3.
.PARAMETER TimeoutSec
  Per-run time limit. Default 300.
.PARAMETER DryRun
  Print the plan and write nothing.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Invoke-SkillEval.ps1 -Skill C:\src\skills\csv-analyzer
.EXAMPLE
  # Improving a skill: snapshot first, edit, then compare new against the snapshot
  Copy-Item C:\src\skills\csv-analyzer C:\src\skills\csv-analyzer-workspace\skill-snapshot -Recurse
  powershell -NoProfile -ExecutionPolicy Bypass -File Invoke-SkillEval.ps1 -Skill C:\src\skills\csv-analyzer `
    -Baseline old_skill -BaselineSkill C:\src\skills\csv-analyzer-workspace\skill-snapshot
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Skill,
    [string]$Workspace = '',
    [int]$Iteration = 0,
    [ValidateSet('without_skill', 'old_skill', 'none')][string]$Baseline = 'without_skill',
    [string]$BaselineSkill = '',
    [string[]]$EvalId = @(),
    [ValidateRange(1, 20)][int]$Runs = 1,
    [ValidateRange(1, 8)][int]$Throttle = 3,
    [ValidateSet('read-only', 'edits', 'all')][string]$Approve = 'edits',
    [string]$Model = '',
    [int]$TimeoutSec = 300,
    [switch]$AllowGlobalInstall,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'SkillEval.Common.ps1')

if (-not (Get-Command fuseraft -ErrorAction SilentlyContinue)) { throw 'fuseraft is not on PATH.' }

$info = Get-SkillInfo -SkillPath $Skill
$evalsPath = Join-Path $info.Path 'evals\evals.json'
$spec = Read-JsonFile $evalsPath
$allEvals = @($spec.evals)
if ($allEvals.Count -eq 0) { throw "No evals in $evalsPath" }
if ($EvalId.Count -gt 0) {
    $allEvals = @($allEvals | Where-Object { ($EvalId -contains [string](Get-PropOrDefault $_ 'id')) -or ($EvalId -contains [string](Get-PropOrDefault $_ 'slug')) })
    if ($allEvals.Count -eq 0) { throw "No eval matches: $($EvalId -join ', ')" }
}

if ($Baseline -eq 'old_skill') {
    if (-not $BaselineSkill) { throw '-Baseline old_skill needs -BaselineSkill <snapshot path>.' }
    $oldInfo = Get-SkillInfo -SkillPath $BaselineSkill
    if ($oldInfo.Name -ne $info.Name) { throw "Snapshot name '$($oldInfo.Name)' differs from skill name '$($info.Name)'." }
}

if ((Test-GloballyInstalled -Name $info.Name) -and -not $AllowGlobalInstall) {
    throw ("A skill named '$($info.Name)' is installed globally (~\.fuseraft\skills). Every run would see it, " +
        "including the baseline, so the comparison would be invalid. Remove it with `fuseraft skills remove $($info.Name)` " +
        "for the eval and reinstall afterwards, or pass -AllowGlobalInstall to accept the risk.")
}

if (-not $Workspace) { $Workspace = Join-Path (Split-Path -Parent $info.Path) ($info.Name + '-workspace') }
if ($Iteration -le 0) {
    $max = 0
    if (Test-Path -LiteralPath $Workspace) {
        Get-ChildItem -LiteralPath $Workspace -Directory -Filter 'iteration-*' | ForEach-Object {
            if ($_.Name -match '^iteration-(\d+)$') { $n = [int]$Matches[1]; if ($n -gt $max) { $max = $n } }
        }
    }
    $Iteration = $max + 1
}
$iterDir = Join-Path $Workspace ("iteration-$Iteration")
if ((Test-Path -LiteralPath $iterDir) -and -not $DryRun) { throw "$iterDir already exists. Pick a new -Iteration." }

$configs = @('with_skill')
if ($Baseline -ne 'none') { $configs += $Baseline }

# ---- build the job list
$jobs = New-Object System.Collections.ArrayList
$meta = New-Object System.Collections.ArrayList
foreach ($ev in $allEvals) {
    $evDir = Join-Path $iterDir (Get-EvalDirName $ev)
    foreach ($cfg in $configs) {
        for ($k = 1; $k -le $Runs; $k++) {
            if ($Runs -eq 1) { $runDir = Join-Path $evDir $cfg } else { $runDir = Join-Path (Join-Path $evDir $cfg) ("run-$k") }
            [void]$meta.Add([pscustomobject]@{ Eval = $ev; Config = $cfg; Run = $k; RunDir = $runDir; Work = (Join-Path $runDir 'outputs') })
        }
    }
}

Write-Host ("Skill: {0}   Iteration: {1}   Evals: {2}   Configs: {3}   Runs each: {4}   Total runs: {5}" -f `
    $info.Name, $Iteration, $allEvals.Count, ($configs -join '+'), $Runs, $meta.Count)
Write-Host "Workspace: $iterDir   Approve: $Approve"
if ($DryRun) { $meta | ForEach-Object { Write-Host ("  would run {0} / {1} / run {2}" -f (Get-PropOrDefault $_.Eval 'id'), $_.Config, $_.Run) }; return }

foreach ($m in $meta) {
    New-Item -ItemType Directory -Force -Path $m.Work | Out-Null
    # Input files: a string is copied to the run root by its file name; {src,dest} chooses the destination.
    foreach ($f in @(Get-PropOrDefault $m.Eval 'files' @())) {
        $src = $null; $dest = $null
        if ($f -is [string]) { $src = $f; $dest = Split-Path -Leaf $f }
        else { $src = [string](Get-PropOrDefault $f 'src'); $dest = [string](Get-PropOrDefault $f 'dest' (Split-Path -Leaf $src)) }
        $srcFull = Join-Path $info.Path $src
        if (-not (Test-Path -LiteralPath $srcFull)) { throw "Eval $(Get-PropOrDefault $m.Eval 'id'): input file not found: $srcFull" }
        $destFull = Join-Path $m.Work $dest
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $destFull) | Out-Null
        Copy-Item -LiteralPath $srcFull -Destination $destFull -Recurse -Force
    }
    if ($m.Config -eq 'with_skill') { [void](Copy-SkillInto -SkillPath $info.Path -WorkDir $m.Work -Name $info.Name) }
    elseif ($m.Config -eq 'old_skill') { [void](Copy-SkillInto -SkillPath $BaselineSkill -WorkDir $m.Work -Name $info.Name) }

    [void]$jobs.Add(@{
        Task = [string](Get-PropOrDefault $m.Eval 'prompt'); WorkDir = $m.Work
        TranscriptPath = (Join-Path $m.RunDir 'transcript.jsonl')
        Approve = $Approve; Model = $Model; TimeoutSec = $TimeoutSec
    })
}

$done = 0
$onDone = {
    param($i, $r)
    $m = $meta[$i]
    # Drop the copied skill so outputs\ holds only inputs and what the run produced.
    $agentsDir = Join-Path $m.Work '.agents'
    if (Test-Path -LiteralPath $agentsDir) { Remove-Item -LiteralPath $agentsDir -Recurse -Force -ErrorAction SilentlyContinue }
    $loaded = (@($r.SkillsLoaded) -contains $info.Name)
    Write-JsonFile (Join-Path $m.RunDir 'timing.json') ([ordered]@{
        total_tokens = $r.TotalTokens; input_tokens = $r.InputTokens; output_tokens = $r.OutputTokens
        duration_ms = $r.DurationMs; cost_usd = $r.CostUsd
        ok = $r.Ok; error = $r.Error; skill_loaded = $loaded
        tool_calls = @($r.ToolCalls).Count; skills_loaded = @($r.SkillsLoaded)
    })
    [System.IO.File]::WriteAllText((Join-Path $m.RunDir 'reply.md'), $r.Reply, (New-Object System.Text.UTF8Encoding($false)))
    $script:done++
    $flag = ''
    if (-not $r.Ok) { $flag = ' FAILED: ' + $r.Error }
    elseif ($m.Config -ne 'with_skill' -and $loaded) { $flag = ' CONTAMINATED: baseline loaded the skill' }
    Write-Host ("[{0}/{1}] eval {2} {3} run {4}: {5} tokens, {6:N1}s{7}" -f $script:done, $meta.Count,
        (Get-PropOrDefault $m.Eval 'id'), $m.Config, $m.Run, $r.TotalTokens, ($r.DurationMs / 1000), $flag)
}

$results = Invoke-FuseraftPool -Jobs $jobs.ToArray() -Throttle $Throttle -OnDone $onDone

Write-JsonFile (Join-Path $iterDir 'run-info.json') ([ordered]@{
    skill = $info.Name; iteration = $Iteration; configs = $configs; runs = $Runs
    approve = $Approve; model = $Model; started = (Get-Date).ToString('o')
    baseline_skill = $BaselineSkill
})

$bad = @($results | Where-Object { -not $_.Ok }).Count
Write-Host ""
Write-Host "Done. $($results.Count - $bad) ok, $bad failed. Next: write assertions, then grade:"
Write-Host "  Invoke-SkillEvalGrader.ps1 -Skill '$($info.Path)' -Iteration $Iteration"
if ($bad -gt 0) { exit 1 }
