<#
.SYNOPSIS
    Links every addon folder in this repo into the WoW Forever AddOns folder using directory junctions.

.DESCRIPTION
    An "addon folder" is any top-level folder of the repo that contains a .toc file
    (<Addon>.toc and/or <Addon>_Forever.toc).
    Idempotent and non-destructive:
      - A junction that already points at the right folder is left alone.
      - A real folder, file, or junction pointing elsewhere is reported and NOT touched.
      - On "access denied", prints the exact command to run in an elevated PowerShell.

.PARAMETER AddOnsPath
    The AddOns folder to link into. Defaults to the WoW Forever AddOns folder.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File <repo>\scripts\link-addons.ps1
#>
param(
    [string]$AddOnsPath = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns"
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot

function Normalize-LinkPath([string]$path) {
    if (-not $path) { return '' }
    $p = $path -replace '^\\\\\?\\', '' -replace '^\\\?\?\\', ''
    return $p.TrimEnd('\').ToLowerInvariant()
}

if (-not (Test-Path -LiteralPath $AddOnsPath -PathType Container)) {
    Write-Host "AddOns folder not found: $AddOnsPath" -ForegroundColor Red
    Write-Host "Re-run with -AddOnsPath <correct path>."
    exit 1
}

$addons = Get-ChildItem -LiteralPath $repoRoot -Directory |
    Where-Object { @(Get-ChildItem -LiteralPath $_.FullName -Filter '*.toc' -File).Count -gt 0 }

if (-not $addons) {
    Write-Host "No addon folders (top-level folders containing a .toc) found in $repoRoot." -ForegroundColor Yellow
    exit 0
}

$problems = 0
$elevated = @()
$links = @()

foreach ($addon in $addons) {
    $link = Join-Path $AddOnsPath $addon.Name
    $target = $addon.FullName
    $links += $link

    if (Test-Path -LiteralPath $link) {
        $item = Get-Item -LiteralPath $link -Force
        if ($item.LinkType -eq 'Junction') {
            $current = @($item.Target)[0]
            if ((Normalize-LinkPath $current) -eq (Normalize-LinkPath $target)) {
                Write-Host "OK      $($addon.Name) (already linked)" -ForegroundColor Green
            } else {
                Write-Host "SKIP    $($addon.Name): existing junction points to '$current', not '$target'. Left untouched." -ForegroundColor Yellow
                $problems++
            }
        } else {
            $kind = if ($item.PSIsContainer) { 'a real folder' } else { 'a file' }
            if ($item.LinkType) { $kind = "a $($item.LinkType) to '$(@($item.Target)[0])'" }
            Write-Host "SKIP    $($addon.Name): '$link' already exists and is $kind. Left untouched." -ForegroundColor Yellow
            $problems++
        }
        continue
    }

    try {
        New-Item -ItemType Junction -Path $link -Target $target | Out-Null
        Write-Host "LINKED  $($addon.Name) -> $target" -ForegroundColor Green
    } catch {
        $msg = $_.Exception.Message
        if ($_.Exception -is [System.UnauthorizedAccessException] -or $msg -match 'denied') {
            Write-Host "DENIED  $($addon.Name): $msg" -ForegroundColor Red
            $elevated += "New-Item -ItemType Junction -Path `"$link`" -Target `"$target`""
        } else {
            Write-Host "FAILED  $($addon.Name): $msg" -ForegroundColor Red
        }
        $problems++
    }
}

if ($elevated.Count -gt 0) {
    Write-Host ""
    Write-Host "Run these in an elevated (Run as Administrator) PowerShell window:" -ForegroundColor Yellow
    $elevated | ForEach-Object { Write-Host "  $_" }
}

Write-Host ""
Write-Host "Verification:"
$links | Where-Object { Test-Path -LiteralPath $_ } | ForEach-Object {
    Get-Item -LiteralPath $_ -Force | Select-Object Name, LinkType, @{ n = 'Target'; e = { @($_.Target)[0] } }
} | Format-Table -AutoSize | Out-String -Width 300 | Write-Host

if ($problems -gt 0) { exit 1 } else { exit 0 }
