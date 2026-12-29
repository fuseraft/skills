<#
.SYNOPSIS
  Delete one cleanup target, with a running-app guard, and report size freed.

.DESCRIPTION
  - Refuses if any -BlockIfRunning process is running (open apps lock caches).
  - -OlderThanDays deletes only files older than N days (for Temp-style folders)
    and prunes empty directories afterward; the folder itself is kept.
  - -KeepRoot deletes the contents but keeps the folder (e.g. Notepad++\backup).
  - -DryRun reports what would happen without deleting.
  Prints "<MB> MB  <path>  exists-after=<bool>" so the result is verifiable.

.EXAMPLE
  pwsh -File Remove-CleanupTarget.ps1 -Path "$env:APPDATA\Code\CachedExtensionVSIXs" -BlockIfRunning Code
.EXAMPLE
  pwsh -File Remove-CleanupTarget.ps1 -Path "$env:LOCALAPPDATA\Temp" -OlderThanDays 2 -DryRun
#>
param(
    [Parameter(Mandatory = $true)][string]$Path,
    [string[]]$BlockIfRunning = @(),
    [int]$OlderThanDays = 0,
    [switch]$KeepRoot,
    [switch]$DryRun
)

$ErrorActionPreference = 'Continue'

function Get-SizeMB([string]$p) {
    if (-not (Test-Path -LiteralPath $p)) { return 0 }
    $item = Get-Item -LiteralPath $p -Force
    if (-not $item.PSIsContainer) { return [math]::Round($item.Length / 1MB, 1) }
    $sum = (Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
    return [math]::Round(([double]$sum) / 1MB, 1)
}

# Never delete a drive root or the user profile itself.
$full = [System.IO.Path]::GetFullPath($Path).TrimEnd('\')
if ($full.Length -le 3 -or $full -ieq $env:USERPROFILE.TrimEnd('\')) {
    Write-Error "Refusing to delete protected path: $full"; exit 1
}
if (-not (Test-Path -LiteralPath $full)) { Write-Output "MISSING   $full (nothing to do)"; exit 0 }

foreach ($name in $BlockIfRunning) {
    $n = (Get-Process -Name $name -ErrorAction SilentlyContinue | Measure-Object).Count
    if ($n -gt 0) {
        Write-Output "SKIPPED   $full -- '$name' is running ($n processes). Ask the user to close it."
        exit 4
    }
}

$before = Get-SizeMB $full

if ($DryRun) {
    Write-Output ("DRY-RUN   {0,8} MB  {1}" -f $before, $full)
    exit 0
}

if ($OlderThanDays -gt 0) {
    $cut = (Get-Date).AddDays(-$OlderThanDays)
    Get-ChildItem -LiteralPath $full -Recurse -File -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.LastWriteTime -lt $cut } |
        Remove-Item -Force -ErrorAction SilentlyContinue
    Get-ChildItem -LiteralPath $full -Recurse -Directory -Force -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } -Descending |
        Where-Object { -not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue) } |
        Remove-Item -Force -ErrorAction SilentlyContinue
    Write-Output ("PRUNED    {0} MB -> {1} MB  {2}  (files older than {3}d)" -f $before, (Get-SizeMB $full), $full, $OlderThanDays)
    exit 0
}

if ($KeepRoot) {
    Get-ChildItem -LiteralPath $full -Force -ErrorAction SilentlyContinue |
        Remove-Item -Recurse -Force -ErrorAction Continue
    Write-Output ("EMPTIED   {0,8} MB  {1}  remaining={2} MB" -f $before, $full, (Get-SizeMB $full))
    exit 0
}

Remove-Item -LiteralPath $full -Recurse -Force -ErrorAction Continue
Write-Output ("DELETED   {0,8} MB  {1}  exists-after={2}" -f $before, $full, (Test-Path -LiteralPath $full))
