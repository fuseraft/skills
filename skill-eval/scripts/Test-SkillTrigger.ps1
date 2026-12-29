<#
.SYNOPSIS
  Tests whether a skill's description makes agents load it: trigger rate per query, with a train/validation split.

.DESCRIPTION
  Input is a JSON array of labelled queries (default <skill>\evals\trigger_queries.json):
    [ {"query": "realistic user message", "should_trigger": true}, ... ]
  Aim for about 20: 8-10 should-trigger and 8-10 should-not-trigger, the negatives being near-misses.

  Each query is run -Runs times (default 3) through `fuseraft exec` in an empty, throwaway folder with the
  skill copied into .agents\skills\, read-only approval (nothing can be changed or executed). A run
  "triggered" when the agent called load_skill for this skill's name. A should-trigger query passes when its
  trigger rate is >= -Threshold (0.5); a should-not-trigger query passes when the rate is below it.

  Split: on first use each query gets "set": "train" (about 60%) or "validation" (about 40%), stratified by
  label with a fixed seed, and the assignment is written back to the queries file so it stays fixed across
  iterations. Use the train failures to revise the description; use the validation rate only to choose
  between candidate descriptions. Do not edit the description in response to validation failures.

  -Description lets you test a candidate description without editing SKILL.md: the copy of the skill in each
  run folder gets that description. -Label names the result folder (for example v1, v2).

  Results: <workspace>\triggers\<label>\results.json plus a printed table.
  Stale global installs: if the skill is also installed in ~\.fuseraft\skills the real description wins over
  -Description; the script warns.

.PARAMETER Skill
  Path to the skill directory.
.PARAMETER Queries
  Path to the queries file. Default <skill>\evals\trigger_queries.json.
.PARAMETER Description
  Candidate description text to test instead of the one in SKILL.md.
.PARAMETER Label
  Result folder name. Default: the timestamp.
.PARAMETER Runs
  Runs per query. Default 3.
.PARAMETER Set
  all (default), train, or validation.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Test-SkillTrigger.ps1 -Skill C:\src\skills\csv-analyzer -Label v1
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Skill,
    [string]$Queries = '',
    [string]$Workspace = '',
    [string]$Description = '',
    [string]$Label = '',
    [ValidateRange(1, 10)][int]$Runs = 3,
    [double]$Threshold = 0.5,
    [ValidateSet('all', 'train', 'validation')][string]$Set = 'all',
    [ValidateRange(1, 8)][int]$Throttle = 4,
    [string]$Model = '',
    [int]$TimeoutSec = 180,
    [int]$Seed = 17,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'SkillEval.Common.ps1')
if (-not (Get-Command fuseraft -ErrorAction SilentlyContinue)) { throw 'fuseraft is not on PATH.' }

$info = Get-SkillInfo -SkillPath $Skill
if (-not $Queries) { $Queries = Join-Path $info.Path 'evals\trigger_queries.json' }
if (-not $Workspace) { $Workspace = Join-Path (Split-Path -Parent $info.Path) ($info.Name + '-workspace') }
if (-not $Label) { $Label = (Get-Date).ToString('yyyyMMdd-HHmmss') }

$qs = @(Read-JsonFile $Queries)
if ($qs.Count -eq 0) { throw "No queries in $Queries" }
foreach ($q in $qs) {
    if (-not (Get-PropOrDefault $q 'query')) { throw 'Every entry needs a "query".' }
    if ($null -eq (Get-PropOrDefault $q 'should_trigger')) { throw "Query '$($q.query)' has no should_trigger." }
}
$pos = @($qs | Where-Object { $_.should_trigger }).Count
$neg = $qs.Count - $pos
if ($pos -eq 0 -or $neg -eq 0) { throw 'Need both should-trigger and should-not-trigger queries.' }

# ---- fixed, stratified split (written back once)
$needSplit = @($qs | Where-Object { -not (Get-PropOrDefault $_ 'set') }).Count -gt 0
if ($needSplit) {
    $rng = New-Object System.Random($Seed)
    foreach ($want in $true, $false) {
        $grp = @($qs | Where-Object { [bool]$_.should_trigger -eq $want })
        $order = @($grp | Sort-Object { $rng.Next() })
        $nTrain = [int][Math]::Round($order.Count * 0.6)
        for ($i = 0; $i -lt $order.Count; $i++) {
            $setName = 'validation'
            if ($i -lt $nTrain) { $setName = 'train' }
            $order[$i] | Add-Member -NotePropertyName set -NotePropertyValue $setName -Force
        }
    }
    if (-not $DryRun) { Write-JsonFile $Queries $qs; Write-Host "Assigned train/validation split and saved it to $Queries" }
}

$sel = @($qs)
if ($Set -ne 'all') { $sel = @($qs | Where-Object { $_.set -eq $Set }) }
$total = $sel.Count * $Runs
Write-Host ("Skill: {0}  Queries: {1} ({2} should-trigger, {3} should-not)  Set: {4}  Runs each: {5}  Invocations: {6}" -f `
    $info.Name, $sel.Count, $pos, $neg, $Set, $Runs, $total)
if ($Description) { Write-Host "Testing candidate description ($($Description.Length) chars)" }
$descLen = $info.Description.Length
if ($Description) { $descLen = $Description.Length }
if ($descLen -gt 1024) { Write-Warning "Description is $descLen characters; the spec limit is 1024." }
if (Test-GloballyInstalled -Name $info.Name) { Write-Warning "'$($info.Name)' is installed globally; the installed description is what the agent sees if it differs from the one tested." }
if ($DryRun) { return }

# ---- build runs
$outDir = Join-Path (Join-Path $Workspace 'triggers') $Label
if (Test-Path -LiteralPath $outDir) { throw "$outDir already exists. Pick a new -Label." }
$jobs = New-Object System.Collections.ArrayList
$meta = New-Object System.Collections.ArrayList
$qi = 0
foreach ($q in $sel) {
    $qi++
    for ($k = 1; $k -le $Runs; $k++) {
        $run = Join-Path $outDir ("q{0:D2}-run{1}" -f $qi, $k)
        $work = Join-Path $run 'work'
        New-Item -ItemType Directory -Force -Path $work | Out-Null
        $dest = Copy-SkillInto -SkillPath $info.Path -WorkDir $work -Name $info.Name
        if ($Description) {
            $mdPath = Join-Path $dest 'SKILL.md'
            $text = [System.IO.File]::ReadAllText($mdPath)
            $m = [regex]::Match($text, '(?s)\A---\r?\n(.*?)\r?\n---\r?\n')
            if (-not $m.Success) { throw 'SKILL.md frontmatter not found' }
            $fm = $m.Groups[1].Value
            $fm = [regex]::Replace($fm, '(?ms)^description:.*?(?=^\S|\z)', '')
            $esc = $Description.Replace('\', '\\').Replace('"', '\"')
            $fm = $fm.TrimEnd() + "`ndescription: `"$esc`""
            $new = "---`n" + $fm + "`n---`n" + $text.Substring($m.Length)
            [System.IO.File]::WriteAllText($mdPath, $new, (New-Object System.Text.UTF8Encoding($false)))
        }
        [void]$jobs.Add(@{ Task = [string]$q.query; WorkDir = $work; TranscriptPath = (Join-Path $run 'transcript.jsonl'); Approve = 'read-only'; Model = $Model; TimeoutSec = $TimeoutSec })
        [void]$meta.Add([pscustomobject]@{ Q = $qi; Query = $q; Run = $k })
    }
}

$finished = 0
$onDone = {
    param($i, $r)
    $script:finished++
    Write-Host ("[{0}/{1}] q{2} run {3}: {4}" -f $script:finished, $meta.Count, $meta[$i].Q, $meta[$i].Run, $(if (@($r.SkillsLoaded) -contains $info.Name) { 'triggered' } else { 'no' }))
}
$results = Invoke-FuseraftPool -Jobs $jobs.ToArray() -Throttle $Throttle -OnDone $onDone

# ---- score
$rows = New-Object System.Collections.ArrayList
$qi = 0
foreach ($q in $sel) {
    $qi++
    $idx = @(0..($meta.Count - 1) | Where-Object { $meta[$_].Q -eq $qi })
    $hits = 0; $errs = 0
    foreach ($i in $idx) {
        if (@($results[$i].SkillsLoaded) -contains $info.Name) { $hits++ }
        if (-not $results[$i].Ok) { $errs++ }
    }
    $rate = [Math]::Round($hits / $idx.Count, 3)
    $passed = $false
    if ($q.should_trigger) { $passed = ($rate -ge $Threshold) } else { $passed = ($rate -lt $Threshold) }
    [void]$rows.Add([pscustomobject]@{
        query = [string]$q.query; should_trigger = [bool]$q.should_trigger; set = [string]$q.set
        triggers = $hits; runs = $idx.Count; trigger_rate = $rate; passed = $passed; errored_runs = $errs
    })
}
function Get-SetRate { param($R, [string]$S)
    $x = @($R | Where-Object { $S -eq 'all' -or $_.set -eq $S })
    if ($x.Count -eq 0) { return $null }
    return [Math]::Round(@($x | Where-Object { $_.passed }).Count / $x.Count, 3)
}
$summary = [ordered]@{
    all_pass_rate = (Get-SetRate $rows 'all'); train_pass_rate = (Get-SetRate $rows 'train'); validation_pass_rate = (Get-SetRate $rows 'validation')
    queries = $rows.Count; runs_per_query = $Runs; threshold = $Threshold
}
Write-JsonFile (Join-Path $outDir 'results.json') ([ordered]@{
    skill = $info.Name; label = $Label; description = $(if ($Description) { $Description } else { $info.Description }); summary = $summary; results = @($rows)
})

Write-Host ""
foreach ($r in $rows) {
    $mark = 'PASS'; if (-not $r.passed) { $mark = 'FAIL' }
    $want = 'should-not'; if ($r.should_trigger) { $want = 'should    ' }
    $q = $r.query; if ($q.Length -gt 78) { $q = $q.Substring(0, 75) + '...' }
    Write-Host ("{0} {1} {2,-10} {3}/{4}  {5}" -f $mark, $want, $r.set, $r.triggers, $r.runs, $q)
    if ($r.errored_runs -gt 0) { Write-Host "       ($($r.errored_runs) run(s) errored; rate may be understated)" }
}
Write-Host ""
$fmt = { param($v) if ($null -eq $v) { 'n/a (not run)' } else { '{0:P0}' -f $v } }
Write-Host ("Pass rate: all {0}   train {1}   validation {2}" -f (& $fmt $summary.all_pass_rate), (& $fmt $summary.train_pass_rate), (& $fmt $summary.validation_pass_rate))
Write-Host "Wrote $(Join-Path $outDir 'results.json')"
