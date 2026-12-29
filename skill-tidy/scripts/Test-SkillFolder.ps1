<#
.SYNOPSIS
  Read-only audit of a folder of Agent Skills. Reports problems; changes nothing.

.DESCRIPTION
  Checks every skill directory (one containing SKILL.md) under -Root for:
    frontmatter    name/description/compatibility against the Agent Skills spec
    links          paths in SKILL.md that point at files that do not exist
    orphans        files in references/ and scripts/ that nothing mentions
    stray          backup/temp/cache files and build output folders
    encoding       non-ASCII .ps1 files without a BOM (break Windows PowerShell 5.1)
    size           SKILL.md bodies over the recommended length
    readme         skills missing from the root README, and README entries with no skill

  Severity: ERROR (spec violation or broken), WARN (should fix), INFO (judgment call).
  Exit code 1 when any ERROR is found, otherwise 0.

.PARAMETER Root
  Folder that contains the skill directories (and optionally README.md). Default: current directory.

.PARAMETER Skill
  Limit the per-skill checks to one skill directory name. README checks still run.

.PARAMETER AsJson
  Emit findings as JSON instead of a table.

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Test-SkillFolder.ps1 -Root C:\src\skills
#>
[CmdletBinding()]
param(
    [string]$Root = '.',
    [string]$Skill = '',
    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path -LiteralPath $Root).Path
$findings = New-Object System.Collections.ArrayList

function Add-Finding {
    param([string]$Severity, [string]$SkillName, [string]$Check, [string]$Detail)
    [void]$findings.Add([pscustomobject]@{
        Severity = $Severity
        Skill    = $SkillName
        Check    = $Check
        Detail   = $Detail
    })
}

# Parse the YAML frontmatter block into a hashtable. Handles quoted scalars and
# indented continuation lines / block scalars (">" and "|"); nothing fancier.
function Get-Frontmatter {
    param([string[]]$Lines)
    if ($Lines.Count -eq 0 -or $Lines[0].Trim() -ne '---') { return $null }
    $end = -1
    for ($i = 1; $i -lt $Lines.Count; $i++) {
        if ($Lines[$i].Trim() -eq '---') { $end = $i; break }
    }
    if ($end -lt 0) { return $null }
    $fm = @{}
    $key = $null
    for ($i = 1; $i -lt $end; $i++) {
        $line = $Lines[$i]
        if ($line -match '^([A-Za-z][A-Za-z0-9_-]*):\s*(.*)$') {
            $key = $Matches[1]
            $val = $Matches[2].Trim()
            if ($val -eq '>' -or $val -eq '|') { $val = '' }
            $fm[$key] = $val
        }
        elseif ($key -and $line -match '^\s+(\S.*)$') {
            $fm[$key] = ($fm[$key] + ' ' + $Matches[1].Trim()).Trim()
        }
    }
    foreach ($k in @($fm.Keys)) {
        $v = [string]$fm[$k]
        if ($v.Length -ge 2 -and (($v.StartsWith('"') -and $v.EndsWith('"')) -or ($v.StartsWith("'") -and $v.EndsWith("'")))) {
            $fm[$k] = $v.Substring(1, $v.Length - 2)
        }
    }
    $fm['__bodyStart'] = $end + 1
    return $fm
}

# Files git tracks, relative to $Root with forward slashes. $null when git is unavailable.
function Get-TrackedSet {
    param([string]$Dir)
    $git = Get-Command git -ErrorAction SilentlyContinue
    if (-not $git) { return $null }
    $out = & git -C $Dir ls-files 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    $set = @{}
    foreach ($f in $out) { $set[$f] = $true }
    return $set
}

$tracked = Get-TrackedSet -Dir $Root

$skillDirs = Get-ChildItem -LiteralPath $Root -Directory |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') } |
    Sort-Object Name
$allSkillNames = @($skillDirs | ForEach-Object { $_.Name })

$strayNames = '*.bak', '*.orig', '*.rej', '*.tmp', '*.swp', '*~', 'Thumbs.db', '.DS_Store', '*.log', '~$*'
$strayDirs  = 'node_modules', '__pycache__', 'bin', 'obj', '.vs'

foreach ($dir in $skillDirs) {
    $name = $dir.Name
    if ($Skill -and $name -ne $Skill) { continue }
    $skillMd = Join-Path $dir.FullName 'SKILL.md'
    $lines = @(Get-Content -LiteralPath $skillMd -Encoding UTF8)
    $text = ($lines -join "`n")

    # ---- frontmatter ----
    $fm = Get-Frontmatter -Lines $lines
    if ($null -eq $fm) {
        Add-Finding 'ERROR' $name 'frontmatter' 'SKILL.md has no closed --- frontmatter block at the top.'
    }
    else {
        $fmName = [string]$fm['name']
        if (-not $fmName) {
            Add-Finding 'ERROR' $name 'frontmatter' 'Missing required field: name.'
        }
        else {
            if ($fmName -ne $name) {
                Add-Finding 'ERROR' $name 'frontmatter' ("name '{0}' does not match directory '{1}'." -f $fmName, $name)
            }
            if ($fmName.Length -gt 64 -or $fmName -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*$') {
                Add-Finding 'ERROR' $name 'frontmatter' ("name '{0}' must be 1-64 chars of lowercase letters, digits and single hyphens." -f $fmName)
            }
        }
        $desc = [string]$fm['description']
        if (-not $desc) {
            Add-Finding 'ERROR' $name 'frontmatter' 'Missing required field: description.'
        }
        else {
            if ($desc.Length -gt 1024) {
                Add-Finding 'ERROR' $name 'frontmatter' ("description is {0} chars; the limit is 1024." -f $desc.Length)
            }
            if ($desc -notmatch '(?i)\b(use when|use this|use for|trigger|when the user|when a |when an |whenever)\b') {
                Add-Finding 'WARN' $name 'frontmatter' 'description says what the skill does but not when to use it (no "Use when" / "Trigger when" phrasing).'
            }
        }
        if ($fm.ContainsKey('compatibility') -and ([string]$fm['compatibility']).Length -gt 500) {
            Add-Finding 'ERROR' $name 'frontmatter' 'compatibility is over 500 chars.'
        }
    }

    # ---- size ----
    $bodyLines = $lines.Count
    if ($fm -and $fm.ContainsKey('__bodyStart')) { $bodyLines = $lines.Count - [int]$fm['__bodyStart'] }
    if ($bodyLines -gt 500) {
        Add-Finding 'WARN' $name 'size' ("SKILL.md body is {0} lines (recommended max 500); move detail into references/." -f $bodyLines)
    }

    # ---- links from SKILL.md to local files ----
    $linkRx = '(?<![A-Za-z0-9_./-])((?:references|scripts|assets|fixtures)/[A-Za-z0-9_.\-/]+)'
    $seen = @{}
    foreach ($m in [regex]::Matches($text, $linkRx)) {
        $rel = $m.Groups[1].Value.TrimEnd('.', '/', '-')
        if ($seen.ContainsKey($rel)) { continue }
        $seen[$rel] = $true
        $full = Join-Path $dir.FullName ($rel -replace '/', '\')
        if (-not (Test-Path -LiteralPath $full)) {
            Add-Finding 'ERROR' $name 'links' ("SKILL.md mentions '{0}' but it does not exist." -f $rel)
        }
    }

    # ---- orphans: files in references/ and scripts/ nothing mentions ----
    $corpus = New-Object System.Text.StringBuilder
    [void]$corpus.AppendLine($text)
    foreach ($md in (Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue)) {
        if ($md.FullName -ne $skillMd) {
            [void]$corpus.AppendLine((Get-Content -LiteralPath $md.FullName -Raw -Encoding UTF8))
        }
    }
    $corpusText = $corpus.ToString()
    foreach ($sub in 'references', 'scripts') {
        $subPath = Join-Path $dir.FullName $sub
        if (-not (Test-Path -LiteralPath $subPath)) { continue }
        foreach ($f in (Get-ChildItem -LiteralPath $subPath -Recurse -File)) {
            $leaf = $f.Name
            if ($f.FullName -match '[\\/](__pycache__|bin|obj|node_modules)[\\/]') { continue }
            if ($leaf -like '_*' -or $leaf -like '*.Common.ps1' -or $leaf -like '*common*') { continue }
            $base = [System.IO.Path]::GetFileNameWithoutExtension($leaf)
            if ($corpusText.IndexOf($leaf, [StringComparison]::OrdinalIgnoreCase) -lt 0 -and
                $corpusText.IndexOf($base, [StringComparison]::OrdinalIgnoreCase) -lt 0) {
                $rel = $f.FullName.Substring($dir.FullName.Length + 1) -replace '\\', '/'
                Add-Finding 'INFO' $name 'orphans' ("{0} is not mentioned in SKILL.md or any other .md in the skill." -f $rel)
            }
        }
    }

    # ---- stray files and build output ----
    $all = Get-ChildItem -LiteralPath $dir.FullName -Recurse -Force -ErrorAction SilentlyContinue
    foreach ($item in $all) {
        $rel = $item.FullName.Substring($dir.FullName.Length + 1) -replace '\\', '/'
        $isStray = $false
        if ($item.PSIsContainer) {
            if ($strayDirs -contains $item.Name) { $isStray = $true }
        }
        else {
            foreach ($pat in $strayNames) { if ($item.Name -like $pat) { $isStray = $true; break } }
        }
        if (-not $isStray) { continue }
        # Skip files inside a stray directory; the directory itself is reported once.
        $insideStrayDir = $false
        foreach ($sd in $strayDirs) { if ($rel -match ('(^|/)' + [regex]::Escape($sd) + '/')) { $insideStrayDir = $true } }
        if ($insideStrayDir) { continue }
        $state = 'state unknown (no git)'
        if ($null -ne $tracked) {
            $key = ($name + '/' + $rel)
            $isTracked = $false
            if ($item.PSIsContainer) {
                foreach ($k in $tracked.Keys) { if ($k.StartsWith($key + '/')) { $isTracked = $true; break } }
            }
            else { $isTracked = $tracked.ContainsKey($key) }
            if ($isTracked) { $state = 'TRACKED by git' } else { $state = 'untracked or ignored' }
        }
        $sev = 'WARN'
        if ($state -like 'untracked*') { $sev = 'INFO' }
        Add-Finding $sev $name 'stray' ("{0} ({1})" -f $rel, $state)
    }

    # ---- encoding: non-ASCII .ps1 without a BOM ----
    foreach ($ps in (Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -Filter '*.ps1' -ErrorAction SilentlyContinue)) {
        $bytes = [System.IO.File]::ReadAllBytes($ps.FullName)
        if ($bytes.Length -eq 0) { continue }
        $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
        if ($hasBom) { continue }
        $nonAscii = $false
        foreach ($b in $bytes) { if ($b -gt 127) { $nonAscii = $true; break } }
        if ($nonAscii) {
            $rel = $ps.FullName.Substring($dir.FullName.Length + 1) -replace '\\', '/'
            Add-Finding 'WARN' $name 'encoding' ("{0} has non-ASCII characters and no BOM; Windows PowerShell 5.1 reads it as ANSI." -f $rel)
        }
    }
}

# ---- root README coverage ----
$readme = Join-Path $Root 'README.md'
if (Test-Path -LiteralPath $readme) {
    $rtext = Get-Content -LiteralPath $readme -Raw -Encoding UTF8
    $listed = @{}
    foreach ($m in [regex]::Matches($rtext, '(?m)^\|\s*\[([a-z0-9-]+)\]\(#')) { $listed[$m.Groups[1].Value] = 'table' }
    foreach ($m in [regex]::Matches($rtext, '(?m)^###\s+([a-z0-9-]+)\s+Skill\s*$')) {
        if (-not $listed.ContainsKey($m.Groups[1].Value)) { $listed[$m.Groups[1].Value] = 'section' }
    }
    foreach ($n in $allSkillNames) {
        $inTable = [regex]::IsMatch($rtext, ('(?m)^\|\s*\[' + [regex]::Escape($n) + '\]\(#'))
        $inSection = [regex]::IsMatch($rtext, ('(?m)^###\s+' + [regex]::Escape($n) + '\s+Skill\s*$'))
        if (-not $inTable -and -not $inSection) {
            Add-Finding 'WARN' $n 'readme' 'Skill is not in the README table or Contents.'
        }
        elseif (-not $inTable) {
            Add-Finding 'WARN' $n 'readme' 'Skill has a README section but no row in the "Skills at a glance" table.'
        }
        elseif (-not $inSection) {
            Add-Finding 'WARN' $n 'readme' 'Skill has a table row but no "### <name> Skill" section under Contents.'
        }
    }
    foreach ($n in $listed.Keys) {
        if ($allSkillNames -notcontains $n) {
            Add-Finding 'WARN' $n 'readme' 'README lists this skill but no directory with a SKILL.md exists for it.'
        }
    }
}

# ---- output ----
$sorted = @($findings | Sort-Object @{Expression = { switch ($_.Severity) { 'ERROR' { 0 } 'WARN' { 1 } default { 2 } } } }, Skill, Check)
if ($AsJson) {
    $sorted | ConvertTo-Json -Depth 3
}
else {
    if ($sorted.Count -eq 0) {
        Write-Output ("No findings across {0} skill(s)." -f $skillDirs.Count)
    }
    else {
        foreach ($f in $sorted) {
            Write-Output ("{0,-5}  {1,-30}  {2,-11}  {3}" -f $f.Severity, $f.Skill, $f.Check, $f.Detail)
        }
        $e = @($sorted | Where-Object { $_.Severity -eq 'ERROR' }).Count
        $w = @($sorted | Where-Object { $_.Severity -eq 'WARN' }).Count
        $i = @($sorted | Where-Object { $_.Severity -eq 'INFO' }).Count
        Write-Output ''
        Write-Output ("{0} skill(s) checked: {1} error(s), {2} warning(s), {3} info." -f $skillDirs.Count, $e, $w, $i)
    }
}
if (@($findings | Where-Object { $_.Severity -eq 'ERROR' }).Count -gt 0) { exit 1 }
exit 0
