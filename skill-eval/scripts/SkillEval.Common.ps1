<#
.SYNOPSIS
  Shared helpers for the skill-eval scripts. Dot-source this file; do not run it.

.DESCRIPTION
  Wraps `fuseraft exec` for headless runs, parses its stream-json output, and
  provides JSON and statistics helpers. Written for Windows PowerShell 5.1 and
  PowerShell 7+: no ternary or ?? operators, ASCII-only source.
#>

Set-StrictMode -Version 2.0

# ---------------------------------------------------------------- JSON / files

function Read-JsonFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { throw "File not found: $Path" }
    $text = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $Path).Path)
    return ($text | ConvertFrom-Json)
}

function Write-JsonFile {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Object)
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $json = $Object | ConvertTo-Json -Depth 12
    # UTF-8 without BOM, so other tools read it cleanly.
    [System.IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-PropOrDefault {
    # Safe property read under StrictMode.
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $Default }
    return $p.Value
}

# ---------------------------------------------------------------- skill info

function Get-SkillInfo {
    <# Returns Name, Description, Path for a skill directory. Reads the YAML frontmatter. #>
    param([Parameter(Mandatory)][string]$SkillPath)
    $dir = (Resolve-Path -LiteralPath $SkillPath).Path
    $md = Join-Path $dir 'SKILL.md'
    if (-not (Test-Path -LiteralPath $md)) { throw "No SKILL.md in $dir" }
    $lines = [System.IO.File]::ReadAllLines($md)
    if ($lines.Count -eq 0 -or $lines[0].Trim() -ne '---') { throw "SKILL.md in $dir has no frontmatter" }
    $name = $null
    $desc = New-Object System.Text.StringBuilder
    $inDesc = $false
    for ($i = 1; $i -lt $lines.Count; $i++) {
        $l = $lines[$i]
        if ($l.Trim() -eq '---') { break }
        if ($l -match '^name:\s*(.+?)\s*$') { $name = $Matches[1].Trim('"', "'"); $inDesc = $false; continue }
        if ($l -match '^description:\s*(.*)$') {
            $inDesc = $true
            $v = $Matches[1].Trim()
            if ($v -notin '>', '|', '>-', '|-') { [void]$desc.Append($v.Trim('"', "'")) }
            continue
        }
        if ($inDesc -and $l -match '^\s+\S') { [void]$desc.Append(' ' + $l.Trim()); continue }
        if ($l -match '^\S') { $inDesc = $false }
    }
    if (-not $name) { throw "SKILL.md in $dir has no name" }
    return [pscustomobject]@{ Name = $name; Description = $desc.ToString().Trim(); Path = $dir }
}

function Test-GloballyInstalled {
    param([Parameter(Mandatory)][string]$Name)
    $home1 = Join-Path $env:USERPROFILE '.fuseraft\skills'
    return (Test-Path -LiteralPath (Join-Path $home1 $Name))
}

function Copy-SkillInto {
    <# Copies a skill into <WorkDir>\.agents\skills\<name> so a run sees it as a project skill. #>
    param([Parameter(Mandatory)][string]$SkillPath, [Parameter(Mandatory)][string]$WorkDir, [Parameter(Mandatory)][string]$Name)
    $dest = Join-Path $WorkDir (Join-Path '.agents\skills' $Name)
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    # Skip bulky or irrelevant folders, including any eval data (the run must not read its own test set).
    $skip = @('evals', '.git', 'bin', 'obj', '__pycache__', 'node_modules')
    Get-ChildItem -LiteralPath $SkillPath -Force | Where-Object { $skip -notcontains $_.Name } | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $dest -Recurse -Force
    }
    return $dest
}

# ---------------------------------------------------------------- fuseraft exec

function Start-FuseraftExec {
    <#
      Starts one headless `fuseraft exec` run without waiting. The task is fed on stdin,
      which avoids command-line quoting problems. Pass the returned handle to
      Complete-FuseraftExec.
    #>
    param(
        [Parameter(Mandatory)][string]$Task,
        [Parameter(Mandatory)][string]$WorkDir,
        [Parameter(Mandatory)][string]$TranscriptPath,
        [ValidateSet('read-only', 'edits', 'all')][string]$Approve = 'edits',
        [string]$Model = '',
        [int]$TimeoutSec = 300
    )
    New-Item -ItemType Directory -Force -Path $WorkDir | Out-Null
    $tdir = Split-Path -Parent $TranscriptPath
    if ($tdir) { New-Item -ItemType Directory -Force -Path $tdir | Out-Null }

    $stdinFile = [System.IO.Path]::GetTempFileName()
    [System.IO.File]::WriteAllText($stdinFile, $Task, (New-Object System.Text.UTF8Encoding($false)))
    $errFile = [System.IO.Path]::GetTempFileName()

    $argList = @('exec', '--no-banner', '-o', 'stream-json', '--approve', $Approve)
    if ($Model) { $argList += @('-m', $Model) }

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath 'fuseraft' -ArgumentList $argList -WorkingDirectory $WorkDir `
        -RedirectStandardInput $stdinFile -RedirectStandardOutput $TranscriptPath -RedirectStandardError $errFile `
        -NoNewWindow -PassThru
    return [pscustomobject]@{
        Process = $p; Stopwatch = $sw; StdinFile = $stdinFile; ErrFile = $errFile
        TranscriptPath = $TranscriptPath; TimeoutSec = $TimeoutSec; Done = $false; TimedOut = $false
    }
}

function Complete-FuseraftExec {
    <# Waits for a handle from Start-FuseraftExec (honouring its timeout) and returns the result object. #>
    param([Parameter(Mandatory)]$Handle)
    $remaining = [int](($Handle.TimeoutSec * 1000) - $Handle.Stopwatch.ElapsedMilliseconds)
    if ($remaining -lt 0) { $remaining = 0 }
    if (-not $Handle.Process.WaitForExit($remaining)) {
        $Handle.TimedOut = $true
        try { $Handle.Process.Kill() } catch { }
    }
    $Handle.Stopwatch.Stop()
    $stderr = ''
    try { $stderr = [System.IO.File]::ReadAllText($Handle.ErrFile) } catch { }
    Remove-Item -LiteralPath $Handle.StdinFile, $Handle.ErrFile -Force -ErrorAction SilentlyContinue

    $res = Read-ExecTranscript -Path $Handle.TranscriptPath
    $res | Add-Member -NotePropertyName DurationMs -NotePropertyValue ([int]$Handle.Stopwatch.ElapsedMilliseconds) -Force
    $res | Add-Member -NotePropertyName TimedOut -NotePropertyValue $Handle.TimedOut -Force
    $res | Add-Member -NotePropertyName TranscriptPath -NotePropertyValue $Handle.TranscriptPath -Force
    if ($Handle.TimedOut) { $res.Ok = $false; $res.Error = "Timed out after $($Handle.TimeoutSec) s" }
    elseif (-not $res.Ok -and -not $res.Error -and $stderr) { $res.Error = $stderr.Trim() }
    return $res
}

function Invoke-FuseraftExec {
    <# One run, start to finish. Same parameters as Start-FuseraftExec. #>
    param(
        [Parameter(Mandatory)][string]$Task,
        [Parameter(Mandatory)][string]$WorkDir,
        [Parameter(Mandatory)][string]$TranscriptPath,
        [ValidateSet('read-only', 'edits', 'all')][string]$Approve = 'edits',
        [string]$Model = '',
        [int]$TimeoutSec = 300
    )
    $h = Start-FuseraftExec -Task $Task -WorkDir $WorkDir -TranscriptPath $TranscriptPath -Approve $Approve -Model $Model -TimeoutSec $TimeoutSec
    return (Complete-FuseraftExec -Handle $h)
}

function Invoke-FuseraftPool {
    <#
      Runs many jobs with at most -Throttle at once. Each job is a hashtable of Start-FuseraftExec
      parameters. Returns result objects in job order. -OnDone is called with (index, result).
    #>
    param(
        [Parameter(Mandatory)][object[]]$Jobs,
        [int]$Throttle = 3,
        [scriptblock]$OnDone
    )
    $results = New-Object object[] $Jobs.Count
    $handles = @{}
    $next = 0
    $finished = 0
    while ($finished -lt $Jobs.Count) {
        while ($next -lt $Jobs.Count -and $handles.Count -lt $Throttle) {
            $j = $Jobs[$next]
            $handles[$next] = Start-FuseraftExec @j
            $next++
        }
        Start-Sleep -Milliseconds 400
        foreach ($i in @($handles.Keys)) {
            $h = $handles[$i]
            $expired = ($h.Stopwatch.ElapsedMilliseconds -gt ($h.TimeoutSec * 1000))
            if ($h.Process.HasExited -or $expired) {
                $r = Complete-FuseraftExec -Handle $h
                $results[$i] = $r
                $handles.Remove($i)
                $finished++
                if ($OnDone) { & $OnDone $i $r }
            }
        }
    }
    return $results
}
function Read-ExecTranscript {
    <# Parses a stream-json transcript written by `fuseraft exec -o stream-json`. #>
    param([Parameter(Mandatory)][string]$Path)
    $r = [pscustomobject]@{
        Ok = $false; Reply = ''; Error = $null
        InputTokens = 0; OutputTokens = 0; TotalTokens = 0; CostUsd = 0.0
        ToolCalls = @(); SkillsLoaded = @()
    }
    if (-not (Test-Path -LiteralPath $Path)) { $r.Error = 'No transcript'; return $r }
    $tools = New-Object System.Collections.ArrayList
    $skills = New-Object System.Collections.ArrayList
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        if (-not $line -or $line[0] -ne '{') { continue }
        $o = $null
        try { $o = $line | ConvertFrom-Json } catch { continue }
        $type = Get-PropOrDefault $o 'type'
        if ($type -eq 'tool_call') {
            $n = [string](Get-PropOrDefault $o 'name' '')
            [void]$tools.Add($n)
            if ($n -eq 'load_skill') {
                $a = Get-PropOrDefault $o 'args'
                $sn = Get-PropOrDefault $a 'skillName'
                if ($sn) { [void]$skills.Add([string]$sn) }
            }
        }
        elseif ($type -eq 'exec_result') {
            $s = Get-PropOrDefault $o 'summary'
            $r.Ok = [bool](Get-PropOrDefault $s 'ok' $false)
            $r.Reply = [string](Get-PropOrDefault $s 'reply' '')
            $e = Get-PropOrDefault $s 'error'
            if ($e) { $r.Error = [string]$e }
            $u = Get-PropOrDefault $s 'usage'
            $r.InputTokens = [int](Get-PropOrDefault $u 'inputTokens' 0)
            $r.OutputTokens = [int](Get-PropOrDefault $u 'outputTokens' 0)
            $r.TotalTokens = $r.InputTokens + $r.OutputTokens
            $r.CostUsd = [double](Get-PropOrDefault $u 'costUsd' 0)
        }
    }
    $r.ToolCalls = @($tools)
    $r.SkillsLoaded = @($skills)
    return $r
}

# ---------------------------------------------------------------- statistics

function Get-Stat {
    <# Mean and sample standard deviation (0 when fewer than 2 values). #>
    param([double[]]$Values)
    if (-not $Values -or $Values.Count -eq 0) { return [pscustomobject]@{ mean = 0.0; stddev = 0.0; n = 0 } }
    $mean = ($Values | Measure-Object -Average).Average
    $sd = 0.0
    if ($Values.Count -gt 1) {
        $ss = 0.0
        foreach ($v in $Values) { $ss += ($v - $mean) * ($v - $mean) }
        $sd = [Math]::Sqrt($ss / ($Values.Count - 1))
    }
    return [pscustomobject]@{ mean = [Math]::Round($mean, 4); stddev = [Math]::Round($sd, 4); n = $Values.Count }
}

function Get-SafeName {
    param([string]$Text)
    $s = ($Text.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    if ($s.Length -gt 40) { $s = $s.Substring(0, 40).Trim('-') }
    if (-not $s) { $s = 'x' }
    return $s
}

function Get-EvalDirName {
    param($Eval)
    $slug = Get-PropOrDefault $Eval 'slug'
    if ($slug) { return "eval-$(Get-SafeName ([string]$slug))" }
    return "eval-$([string](Get-PropOrDefault $Eval 'id' 'x'))"
}
