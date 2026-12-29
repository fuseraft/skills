<#
.SYNOPSIS
  Report whether a folder can be deleted without losing work.

.DESCRIPTION
  For a git repo: uncommitted/untracked changes, commits not on any remote,
  stashes, and remotes. For a non-repo: says so (nothing is backed up).
  Read-only. Exit code 0 = safe, 2 = NOT safe (work would be lost), 3 = not a git repo.

.EXAMPLE
  pwsh -File Test-RepoSafeToDelete.ps1 -Path C:\Users\me\source\OldRepo
#>
param(
    [Parameter(Mandatory = $true)][string]$Path
)

# 'Continue' (not 'Stop'): on Windows PowerShell 5.1, git's stderr from a non-repo
# would otherwise become a terminating error instead of a non-zero exit code.
$ErrorActionPreference = 'Continue'
if (-not (Test-Path -LiteralPath $Path -PathType Container)) { Write-Error "Not a directory: $Path"; exit 1 }

# Only treat $Path as a repo if it IS the repo root (not merely inside a parent repo).
$top = (& git -C $Path rev-parse --show-toplevel 2>$null)
if ($LASTEXITCODE -ne 0 -or -not $top) {
    Write-Output "NOT A GIT REPO: $Path -- nothing here is backed up by git."
    exit 3
}
$topFull = [System.IO.Path]::GetFullPath(($top -replace '/', '\')).TrimEnd('\')
$pathFull = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
if ($topFull -ne $pathFull) {
    Write-Output "NOT A REPO ROOT: $Path is inside the repo at $topFull. Check that repo instead."
    exit 3
}

$status   = @(& git -C $Path status --short)
$unpushed = @(& git -C $Path log --branches --not --remotes --oneline)
$stash    = @(& git -C $Path stash list)
$remotes  = @(& git -C $Path remote -v)

Write-Output "Repo: $Path"
Write-Output ("Remotes:" + $(if ($remotes.Count) { "`n  " + ($remotes -join "`n  ") } else { " NONE" }))
Write-Output ("Uncommitted/untracked: {0}" -f $status.Count)
$status | Select-Object -First 20 | ForEach-Object { Write-Output "  $_" }
Write-Output ("Unpushed commits: {0}" -f $unpushed.Count)
$unpushed | Select-Object -First 20 | ForEach-Object { Write-Output "  $_" }
Write-Output ("Stashes: {0}" -f $stash.Count)

$unsafe = ($status.Count -gt 0) -or ($unpushed.Count -gt 0) -or ($stash.Count -gt 0) -or ($remotes.Count -eq 0)
if ($unsafe) {
    Write-Output "RESULT: NOT SAFE -- deleting would lose work (or there is no remote). Ask the user."
    exit 2
}
Write-Output "RESULT: SAFE -- clean, fully pushed, no stashes. Can be re-cloned from origin."
exit 0
