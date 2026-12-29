<#
.SYNOPSIS
  Grades the runs of one eval iteration against the assertions in evals.json and writes grading.json per run.

.DESCRIPTION
  An assertion in evals.json is either
    - a string: graded by an LLM judge (a headless, read-only `fuseraft exec` run that must quote evidence), or
    - an object {"text": "...", "check": {...}}: graded by code, which is more reliable for mechanical checks.

  Code checks (all paths are relative to the run's outputs folder, wildcards allowed):
    {"type":"file_exists",   "path":"*.png"}
    {"type":"file_absent",   "path":"*.bak"}
    {"type":"json_valid",    "path":"result.json"}
    {"type":"contains",      "path":"report.md", "value":"Total"}            (case-insensitive; path "reply" = final reply)
    {"type":"not_contains",  "path":"reply", "value":"TODO"}
    {"type":"regex",         "path":"report.md", "pattern":"^# .+"}
    {"type":"min_lines",     "path":"out.csv", "value":4}
    {"type":"json_path_equals","path":"result.json","key":"summary.total","value":"4"}

  Judge rules enforced in the prompt: PASS needs concrete evidence quoted from the output; a label with no
  substance is a FAIL; the judge may not give the benefit of the doubt. A judge failure marks the assertion
  FAIL with the error as evidence (never a silent pass).

  grading.json shape (agentskills.io): assertion_results[{text, passed, evidence, method}] and
  summary{passed, failed, total, pass_rate}.

.PARAMETER Skill
  Path to the skill directory (reads evals\evals.json from it).
.PARAMETER Iteration
  Iteration number to grade. Default: the latest.
.PARAMETER Force
  Regrade runs that already have grading.json.
.PARAMETER Throttle
  Simultaneous judge runs. Default 3.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Invoke-SkillEvalGrader.ps1 -Skill C:\src\skills\csv-analyzer
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Skill,
    [string]$Workspace = '',
    [int]$Iteration = 0,
    [switch]$Force,
    [ValidateRange(1, 8)][int]$Throttle = 3,
    [string]$Model = '',
    [int]$TimeoutSec = 240
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'SkillEval.Common.ps1')

$info = Get-SkillInfo -SkillPath $Skill
$spec = Read-JsonFile (Join-Path $info.Path 'evals\evals.json')
if (-not $Workspace) { $Workspace = Join-Path (Split-Path -Parent $info.Path) ($info.Name + '-workspace') }
if ($Iteration -le 0) {
    $max = 0
    Get-ChildItem -LiteralPath $Workspace -Directory -Filter 'iteration-*' -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.Name -match '^iteration-(\d+)$') { $n = [int]$Matches[1]; if ($n -gt $max) { $max = $n } }
    }
    if ($max -eq 0) { throw "No iteration folders in $Workspace" }
    $Iteration = $max
}
$iterDir = Join-Path $Workspace "iteration-$Iteration"
if (-not (Test-Path -LiteralPath $iterDir)) { throw "Not found: $iterDir" }

function Get-AssertionList {
    param($Eval)
    $list = @()
    foreach ($a in @(Get-PropOrDefault $Eval 'assertions' @())) {
        if ($a -is [string]) { $list += [pscustomobject]@{ text = $a; check = $null } }
        else { $list += [pscustomobject]@{ text = [string](Get-PropOrDefault $a 'text'); check = (Get-PropOrDefault $a 'check') } }
    }
    return $list
}

function Test-CodeCheck {
    param($Check, [string]$OutDir, [string]$Reply)
    $type = [string](Get-PropOrDefault $Check 'type')
    $path = [string](Get-PropOrDefault $Check 'path' '')
    $value = Get-PropOrDefault $Check 'value'
    $files = @()
    if ($path -and $path -ne 'reply') {
        $files = @(Get-ChildItem -Path (Join-Path $OutDir $path) -File -Recurse -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '\\\.agents\\' })
    }
    $getText = {
        if ($path -eq 'reply') { return $Reply }
        if ($files.Count -eq 0) { return $null }
        return [System.IO.File]::ReadAllText($files[0].FullName)
    }
    switch ($type) {
        'file_exists' {
            if ($files.Count -gt 0) { return @($true, "Found $($files[0].Name) ($($files[0].Length) bytes)") }
            return @($false, "No file matching '$path' in outputs")
        }
        'file_absent' {
            if ($files.Count -eq 0) { return @($true, "No file matching '$path'") }
            return @($false, "Found $($files[0].Name)")
        }
        'json_valid' {
            $t = & $getText
            if ($null -eq $t) { return @($false, "No file matching '$path'") }
            try { [void]($t | ConvertFrom-Json); return @($true, "$path parses as JSON") } catch { return @($false, "Invalid JSON: $($_.Exception.Message)") }
        }
        'contains' {
            $t = & $getText
            if ($null -eq $t) { return @($false, "No file matching '$path'") }
            if ($t.IndexOf([string]$value, [StringComparison]::OrdinalIgnoreCase) -ge 0) { return @($true, "'$value' found in $path") }
            return @($false, "'$value' not found in $path")
        }
        'not_contains' {
            $t = & $getText
            if ($null -eq $t) { return @($true, "No file matching '$path' (nothing to contain it)") }
            if ($t.IndexOf([string]$value, [StringComparison]::OrdinalIgnoreCase) -lt 0) { return @($true, "'$value' absent from $path") }
            return @($false, "'$value' present in $path")
        }
        'regex' {
            $t = & $getText
            if ($null -eq $t) { return @($false, "No file matching '$path'") }
            $pat = [string](Get-PropOrDefault $Check 'pattern')
            $m = [regex]::Match($t, $pat, 'IgnoreCase,Multiline')
            if ($m.Success) { $s = $m.Value; if ($s.Length -gt 80) { $s = $s.Substring(0, 80) }; return @($true, "Matched: $s") }
            return @($false, "Pattern '$pat' not found in $path")
        }
        'min_lines' {
            $t = & $getText
            if ($null -eq $t) { return @($false, "No file matching '$path'") }
            $n = @($t -split "`r?`n" | Where-Object { $_.Trim() }).Count
            if ($n -ge [int]$value) { return @($true, "$path has $n non-empty lines") }
            return @($false, "$path has $n non-empty lines, need $value")
        }
        'json_path_equals' {
            $t = & $getText
            if ($null -eq $t) { return @($false, "No file matching '$path'") }
            try { $o = $t | ConvertFrom-Json } catch { return @($false, 'Invalid JSON') }
            foreach ($seg in ([string](Get-PropOrDefault $Check 'key')).Split('.')) { $o = Get-PropOrDefault $o $seg }
            if ([string]$o -eq [string]$value) { return @($true, "$($Check.key) = $o") }
            return @($false, "$($Check.key) = '$o', expected '$value'")
        }
        default { return @($false, "Unknown check type '$type'") }
    }
}

function New-JudgePrompt {
    param($Assertions, [string]$OutDir, [string]$Reply, [string]$EvalPrompt, [string]$Expected)
    $files = @(Get-ChildItem -LiteralPath $OutDir -File -Recurse -ErrorAction SilentlyContinue | ForEach-Object {
        $_.FullName.Substring($OutDir.Length).TrimStart('\') + ' (' + $_.Length + ' bytes)' })
    $fl = '(no files)'
    if ($files.Count -gt 0) { $fl = ($files | Select-Object -First 60) -join "`n" }
    $numbered = New-Object System.Text.StringBuilder
    for ($i = 0; $i -lt $Assertions.Count; $i++) { [void]$numbered.AppendLine(("{0}. {1}" -f ($i + 1), $Assertions[$i].text)) }
    $r = $Reply
    if ($r.Length -gt 6000) { $r = $r.Substring(0, 6000) + "`n[reply truncated]" }
    return @"
You are a strict grader. Another AI agent was given the task below and produced the files and final reply shown.
Decide PASS or FAIL for each assertion. Do NOT change, create or delete any file; only read.

TASK GIVEN TO THE AGENT:
$EvalPrompt

WHAT SUCCESS LOOKS LIKE:
$Expected

FILES IN THE CURRENT FOLDER (the agent's outputs; read them with your tools as needed):
$fl

AGENT'S FINAL REPLY:
$r

ASSERTIONS:
$($numbered.ToString())
Rules:
- A PASS needs concrete evidence quoted or referenced from the files or reply. No benefit of the doubt.
- If an assertion names something and the output has only the label but no real substance, that is FAIL.
- If you cannot check an assertion from what you can read (for example an image you cannot view), FAIL it and say why.
- Judge only what is asked. Do not reward extra work.

Reply with ONLY one JSON object, no prose, no code fence:
{"results":[{"n":1,"passed":true,"evidence":"short quote or observation"}, ...]}
One entry per assertion, in order.
"@
}

function ConvertFrom-JudgeReply {
    param([string]$Reply, [int]$Count)
    $a = $Reply.IndexOf('{'); $b = $Reply.LastIndexOf('}')
    if ($a -lt 0 -or $b -le $a) { throw 'Judge reply had no JSON object' }
    $o = $Reply.Substring($a, $b - $a + 1) | ConvertFrom-Json
    $out = @{}
    foreach ($x in @($o.results)) { $out[[int]$x.n] = $x }
    return $out
}

# ---- find runs to grade
$runs = New-Object System.Collections.ArrayList
foreach ($ev in @($spec.evals)) {
    $evDir = Join-Path $iterDir (Get-EvalDirName $ev)
    if (-not (Test-Path -LiteralPath $evDir)) { continue }
    $outs = Get-ChildItem -LiteralPath $evDir -Recurse -Directory -Filter 'outputs' | Where-Object { Test-Path -LiteralPath (Join-Path (Split-Path -Parent $_.FullName) 'timing.json') }
    foreach ($o in $outs) {
        $runDir = Split-Path -Parent $o.FullName
        $gradePath = Join-Path $runDir 'grading.json'
        if ((Test-Path -LiteralPath $gradePath) -and -not $Force) { continue }
        [void]$runs.Add([pscustomobject]@{ Eval = $ev; RunDir = $runDir; OutDir = $o.FullName; GradePath = $gradePath })
    }
}
if ($runs.Count -eq 0) { Write-Host 'Nothing to grade (use -Force to regrade).'; return }

# ---- code checks first; queue judge runs for the rest
$state = @{}
$jobs = New-Object System.Collections.ArrayList
$jobRun = New-Object System.Collections.ArrayList
foreach ($r in $runs) {
    $assertions = @(Get-AssertionList $r.Eval)
    if ($assertions.Count -eq 0) { Write-Host "Eval $(Get-PropOrDefault $r.Eval 'id') has no assertions; skipping $($r.RunDir)"; continue }
    $reply = ''
    $rp = Join-Path $r.RunDir 'reply.md'
    if (Test-Path -LiteralPath $rp) { $reply = [System.IO.File]::ReadAllText($rp) }
    $results = New-Object object[] $assertions.Count
    $judgeIdx = New-Object System.Collections.ArrayList
    for ($i = 0; $i -lt $assertions.Count; $i++) {
        $a = $assertions[$i]
        if ($null -ne $a.check) {
            $t = Test-CodeCheck -Check $a.check -OutDir $r.OutDir -Reply $reply
            $results[$i] = [ordered]@{ text = $a.text; passed = [bool]$t[0]; evidence = [string]$t[1]; method = 'code' }
        }
        else { [void]$judgeIdx.Add($i) }
    }
    $state[$r.RunDir] = @{ Run = $r; Assertions = $assertions; Results = $results; Reply = $reply }
    if ($judgeIdx.Count -gt 0) {
        $subset = @($judgeIdx | ForEach-Object { $assertions[$_] })
        $prompt = New-JudgePrompt -Assertions $subset -OutDir $r.OutDir -Reply $reply `
            -EvalPrompt ([string](Get-PropOrDefault $r.Eval 'prompt')) -Expected ([string](Get-PropOrDefault $r.Eval 'expected_output' ''))
        [void]$jobs.Add(@{ Task = $prompt; WorkDir = $r.OutDir; TranscriptPath = (Join-Path $r.RunDir 'judge-transcript.jsonl'); Approve = 'read-only'; Model = $Model; TimeoutSec = $TimeoutSec })
        [void]$jobRun.Add(@{ RunDir = $r.RunDir; Idx = @($judgeIdx) })
    }
}

if ($jobs.Count -gt 0) {
    Write-Host "Judging $($jobs.Count) run(s) with the LLM judge..."
    $onJudged = {
        param($i, $res)
        $jr = $jobRun[$i]
        $st = $state[$jr.RunDir]
        $parsed = $null; $err = $null
        if (-not $res.Ok) { $err = "Judge run failed: $($res.Error)" }
        else { try { $parsed = ConvertFrom-JudgeReply -Reply $res.Reply -Count $jr.Idx.Count } catch { $err = $_.Exception.Message } }
        for ($k = 0; $k -lt $jr.Idx.Count; $k++) {
            $ai = $jr.Idx[$k]
            $text = $st.Assertions[$ai].text
            if ($err) { $st.Results[$ai] = [ordered]@{ text = $text; passed = $false; evidence = $err; method = 'judge-error' }; continue }
            $x = $parsed[$k + 1]
            if ($null -eq $x) { $st.Results[$ai] = [ordered]@{ text = $text; passed = $false; evidence = 'Judge returned no verdict for this assertion'; method = 'judge-error' }; continue }
            $st.Results[$ai] = [ordered]@{ text = $text; passed = [bool]$x.passed; evidence = [string]$x.evidence; method = 'judge' }
        }
        Write-Host "  judged $($jr.RunDir)"
    }
    [void](Invoke-FuseraftPool -Jobs $jobs.ToArray() -Throttle $Throttle -OnDone $onJudged)
}

# ---- write grading.json
$tot = 0; $pass = 0
foreach ($key in $state.Keys) {
    $st = $state[$key]
    $res = @($st.Results)
    $p = @($res | Where-Object { $_.passed }).Count
    $n = $res.Count
    $rate = 0.0
    if ($n -gt 0) { $rate = [Math]::Round($p / $n, 4) }
    Write-JsonFile $st.Run.GradePath ([ordered]@{
        assertion_results = $res
        summary = [ordered]@{ passed = $p; failed = ($n - $p); total = $n; pass_rate = $rate }
    })
    $tot += $n; $pass += $p
    $shown = (Split-Path -Leaf (Split-Path -Parent $key)) + '\' + (Split-Path -Leaf $key)
    if ((Split-Path -Leaf $key) -match '^run-\d+$') { $shown = (Split-Path -Leaf (Split-Path -Parent (Split-Path -Parent $key))) + '\' + (Split-Path -Leaf (Split-Path -Parent $key)) + '\' + (Split-Path -Leaf $key) }
    Write-Host ("{0}: {1}/{2}" -f $shown, $p, $n)
}
Write-Host ""
Write-Host "Graded $($state.Count) run(s): $pass/$tot assertions passed. Next: Measure-SkillEval.ps1 -Skill '$($info.Path)' -Iteration $Iteration"
