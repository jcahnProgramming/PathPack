# Generates <Addon>/Changelog.lua from <Addon>/CHANGELOG.md for every top-level addon folder (one with a .toc).
#
# CHANGELOG.md is the single source of truth for the in-game What's New window. Run this after every
# CHANGELOG edit and never edit Changelog.lua by hand:
#
#   powershell -ExecutionPolicy Bypass -File scripts\build-changelogs.ps1
#
# scripts/build-changelogs.sh does the same in Git Bash and produces byte-identical output.
#
# Parsing (matches the CHANGELOG format described in CLAUDE.md):
#   - everything before the first "## [x.y.z]" heading is skipped (title and preamble);
#   - "## [x.y.z]" starts an entry; text after the bracket (minus leading dashes) is its date, if any;
#   - "### Added" and friends become { "h", 0, "Added" };
#   - "- text" / "* text" become { "b", indent/2 + 1, "text" };
#   - a non-blank line right after an item (no blank line between) continues that item;
#   - a line after a blank line becomes a paragraph { "p", indent/2, "text" };
#   - **bold**, `code` and [text](url) markup are stripped. Glyphs Expressway lacks are mapped in Lua.
# Output: UTF-8 without BOM, LF line endings.

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Strip-Markup([string]$s) {
	$s = [regex]::Replace($s, '\[([^\]]*)\]\([^)]*\)', '$1')
	$s = $s.Replace('**', '').Replace('`', '')
	return $s.Trim()
}

function Lua-Quote([string]$s) {
	return '"' + $s.Replace('\', '\\').Replace('"', '\"') + '"'
}

function Convert-Changelog([string]$mdPath) {
	$lines = [System.IO.File]::ReadAllLines($mdPath, $utf8)
	$entries = New-Object System.Collections.ArrayList
	$entry = $null
	$prevBlank = $true
	foreach ($raw in $lines) {
		$line = $raw.TrimEnd("`r", ' ', "`t")
		if ($line -match '^## \[([^\]]+)\](.*)$') {
			$date = $Matches[2].Trim().TrimStart('-', [char]0x2013, [char]0x2014).Trim()
			$entry = @{ version = $Matches[1].Trim(); date = $date; items = (New-Object System.Collections.ArrayList) }
			[void]$entries.Add($entry)
			$prevBlank = $true
			continue
		}
		if ($null -eq $entry) { continue }
		if ($line -eq '') { $prevBlank = $true; continue }
		if ($line -match '^#{3,}\s+(.*)$') {
			[void]$entry.items.Add(@('h', 0, (Strip-Markup $Matches[1])))
			$prevBlank = $false
			continue
		}
		if ($line -match '^( *)[-*] (.*)$') {
			$level = [math]::Floor($Matches[1].Length / 2) + 1
			[void]$entry.items.Add(@('b', $level, (Strip-Markup $Matches[2])))
			$prevBlank = $false
			continue
		}
		$indent = ($line.Length - $line.TrimStart(' ').Length)
		$text = Strip-Markup $line
		$count = $entry.items.Count
		if (-not $prevBlank -and $count -gt 0 -and $entry.items[$count - 1][0] -ne 'h') {
			$last = $entry.items[$count - 1]
			$last[2] = $last[2] + ' ' + $text
		} else {
			[void]$entry.items.Add(@('p', [math]::Floor($indent / 2), $text))
		}
		$prevBlank = $false
	}

	$sb = New-Object System.Text.StringBuilder
	[void]$sb.Append("-- Generated from CHANGELOG.md by scripts/build-changelogs.ps1 (or .sh). Do not edit by hand.`n")
	[void]$sb.Append("local _, ns = ...`n")
	[void]$sb.Append("ns.CHANGELOG = {`n")
	foreach ($e in $entries) {
		$dateLua = if ($e.date -ne '') { Lua-Quote $e.date } else { 'nil' }
		[void]$sb.Append("`t{ version = " + (Lua-Quote $e.version) + ", date = " + $dateLua + ", items = {`n")
		foreach ($it in $e.items) {
			[void]$sb.Append("`t`t{ `"" + $it[0] + "`", " + $it[1] + ", " + (Lua-Quote $it[2]) + " },`n")
		}
		[void]$sb.Append("`t} },`n")
	}
	[void]$sb.Append("}`n")
	return $sb.ToString()
}

$count = 0
foreach ($dir in Get-ChildItem -Path $repo -Directory | Sort-Object Name) {
	# An addon folder: <Addon>.toc or <Addon>_Forever.toc.
	$isAddon = (Test-Path (Join-Path $dir.FullName ($dir.Name + '.toc'))) -or (Test-Path (Join-Path $dir.FullName ($dir.Name + '_Forever.toc')))
	$md = Join-Path $dir.FullName 'CHANGELOG.md'
	if (-not $isAddon -or -not (Test-Path $md)) { continue }
	$out = Join-Path $dir.FullName 'Changelog.lua'
	[System.IO.File]::WriteAllText($out, (Convert-Changelog $md), $utf8)
	Write-Host ("{0}/Changelog.lua" -f $dir.Name)
	$count++
}
Write-Host ("Generated {0} changelog data file(s)." -f $count)
