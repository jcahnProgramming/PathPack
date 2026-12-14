<#
.SYNOPSIS
  Builds the PathPack release: one zip (PathPack-<tag>-forever.zip) with every addon folder at its
  root, plus release.json (for WowUp, flavor "forever") and release-notes.md (the GitHub release body). The release workflow
  (.github/workflows/release.yml) runs this same script, so a local build is the release.

.DESCRIPTION
  - Packages a commit (default HEAD) exactly as committed: files come from `git archive` with
    end-of-line conversion off (LF stays LF). Uncommitted edits are NOT included.
  - Every top-level folder with a .toc is an addon. Each is copied on its own, minus the paths in its
    own .pkgmeta "ignore:" list and minus the .pkgmeta file. Libs/, Media/ and Changelog.lua ship.
    Each addon folder gets a copy of the repo LICENSE (GPL-3.0).
  - Packager markers are applied as the BigWigs packager would: @project-version@ (the addon's own
    toc version) and @debug@ blocks (#@debug@ toc lines commented out, --@debug@ Lua blocks turned
    into block comments). Any other packager token fails the build.
  - Checks (the build fails with a clear message): every addon has <Addon>_Forever.toc, identical to
    its plain <Addon>.toc if that exists; every .toc has Interface/Title/Version lines and
    every file it lists (and every file those .xml files include) exists, with exact case; the zip
    has PathPack, PathPack-Priest, PathPack-Gear and PathPack-UI at its root and nothing else; no
    .git, tests, scripts, .github, .previews, node_modules, CLAUDE.md, .pkgmeta or ignored dev
    folder is inside.
  - Warns (doesn't fail) when the tag isn't "v" + the PathPack core version.

.PARAMETER Tag
  Release tag, e.g. v0.7.0. Default: "v" + the PathPack core version at -Ref.
.PARAMETER Ref
  Commit, branch or tag to package. Default: HEAD.
.PARAMETER OutDir
  Output folder. Default: <repo>\.release (git-ignored).
.PARAMETER WorkingTree
  Package the working tree (uncommitted and untracked files included, .gitignore'd ones not) instead
  of a commit, to check a release before committing. Never publish such a build.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts\package-release.ps1
  powershell -ExecutionPolicy Bypass -File scripts\package-release.ps1 -Tag v0.7.0 -Ref v0.7.0
  powershell -ExecutionPolicy Bypass -File scripts\package-release.ps1 -WorkingTree
#>
[CmdletBinding()]
param(
	[string]$Tag = "",
	[string]$Ref = "HEAD",
	[string]$OutDir = "",
	[switch]$WorkingTree
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------------------------
$RepoUrl = "https://github.com/jcahnProgramming/PathPack"
$CoreAddon = "PathPack"
$RequiredAddons = @("PathPack", "PathPack-Priest", "PathPack-Gear", "PathPack-UI")
# Release notes order: the core first, then the packs.
$NotesOrder = @("PathPack", "PathPack-Priest", "PathPack-Gear", "PathPack-UI")
# Path segments that must never appear anywhere in the zip.
$NeverShip = @(".git", ".github", ".gitignore", ".gitattributes", ".previews", "tests", "scripts", "node_modules", "CLAUDE.md", "CONTRIBUTING.md", "docs", ".pkgmeta", ".release")
# WowUp reads release.json and installs the zip listed for its client's flavor. WowUp's GitHub
# provider (getMetadataTargetFlavor) maps its Forever client to "forever", the flavor the BigWigs
# packager writes for interface 16xxx (game_flavor: forever, alias camelot). Without a match WowUp
# falls back to asset names, where a Forever client only takes a zip ending in -forever.zip or
# -camelot.zip: hence the zip name's "-forever" suffix too. 16001 is Forever's interface number.
$Flavors = @("forever")
$Interface = 16001
# Every addon ships <Addon>_Forever.toc (WoW Forever loads it first; WowUp's Hub reads the _Forever
# suffix) and an identical plain <Addon>.toc as a fallback, the layout of Questie, AtlasLootClassic and
# LootReserve on Forever. The build fails if the two differ.
$TocSuffix = "_Forever"

$InActions = ($env:GITHUB_ACTIONS -eq "true")
$Utf8 = New-Object System.Text.UTF8Encoding $false
$Errors = New-Object System.Collections.Generic.List[string]

function Write-Note([string]$text) { Write-Host $text }
function Add-Problem([string]$text) { $Errors.Add($text) | Out-Null }
function Write-Warn([string]$text) {
	if ($InActions) { Write-Host "::warning::$text" } else { Write-Warning $text }
}
function Read-Text([string]$path) { return [System.IO.File]::ReadAllText($path, $Utf8) }
function Write-Text([string]$path, [string]$text) { [System.IO.File]::WriteAllText($path, $text, $Utf8) }
function Invoke-Git {
	$out = & git @args
	if ($LASTEXITCODE -ne 0) { throw "git $($args -join ' ') failed (exit $LASTEXITCODE)" }
	return $out
}

# Relative path with forward slashes.
function Get-RelPath([string]$root, [string]$full) {
	$r = [System.IO.Path]::GetFullPath($root).TrimEnd('\', '/')
	return $full.Substring($r.Length + 1).Replace('\', '/')
}

# The "ignore:" list of a .pkgmeta (simple YAML: "ignore:" then "  - item" lines).
function Get-PkgmetaIgnore([string]$path) {
	$list = @()
	if (-not (Test-Path -LiteralPath $path)) { return $list }
	$inIgnore = $false
	foreach ($line in (Read-Text $path) -split "`r?`n") {
		if ($line -match '^\S') { $inIgnore = ($line -match '^ignore\s*:') ; continue }
		if ($inIgnore -and $line -match '^\s+-\s*(.+?)\s*$') { $list += $Matches[1].Trim('"', "'").Trim('/') }
	}
	return $list
}

function Get-PkgmetaPackageAs([string]$path) {
	if (-not (Test-Path -LiteralPath $path)) { return $null }
	foreach ($line in (Read-Text $path) -split "`r?`n") {
		if ($line -match '^package-as\s*:\s*(\S+)') { return $Matches[1] }
	}
	return $null
}

# True if a path (relative to the addon, forward slashes) is covered by an ignore pattern.
function Test-Ignored([string]$rel, [string[]]$patterns) {
	foreach ($p in $patterns) {
		if ($rel -eq $p -or $rel.StartsWith("$p/") -or $rel -like $p -or $rel -like "$p/*") { return $true }
	}
	return $false
}

function Get-TocField([string]$text, [string]$field) {
	$m = [regex]::Match($text, "(?m)^##\s*$([regex]::Escape($field))\s*:\s*(.+?)\s*$")
	if ($m.Success) { return $m.Groups[1].Value }
	return $null
}

# ---------------------------------------------------------------------------------------------
# Source: the commit, exactly as committed
# ---------------------------------------------------------------------------------------------
$repo = (Invoke-Git rev-parse --show-toplevel | Select-Object -First 1).Trim()
Set-Location -LiteralPath $repo
if (-not $OutDir) { $OutDir = Join-Path $repo ".release" }
if ($WorkingTree) {
	# Snapshot of the working tree (tracked + untracked, minus .gitignore'd files) as a temporary commit
	# object, built through a separate index file: your index, branch and stash are not touched. Files
	# are taken as committing them would store them (LF here). For checking a release before you commit.
	$tmpIndex = Join-Path ([System.IO.Path]::GetTempPath()) ("pathpack-index-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
	$oldIndex = $env:GIT_INDEX_FILE
	try {
		$env:GIT_INDEX_FILE = $tmpIndex
		Invoke-Git read-tree HEAD | Out-Null
		Invoke-Git add -A | Out-Null
		$tree = (Invoke-Git write-tree | Select-Object -First 1).Trim()
	} finally {
		$env:GIT_INDEX_FILE = $oldIndex
		if (Test-Path -LiteralPath $tmpIndex) { Remove-Item -LiteralPath $tmpIndex -Force }
	}
	$commit = (Invoke-Git -c user.name=package-release -c user.email=package-release@localhost commit-tree $tree -p HEAD -m "working tree snapshot" | Select-Object -First 1).Trim()
	Write-Warn "Packaging the working tree (uncommitted changes included), not a commit: for checking only, never for a release."
} else {
	$commit = (Invoke-Git rev-parse --verify "$Ref^{commit}" | Select-Object -First 1).Trim()
}
$commitTime = [DateTimeOffset]::Parse((Invoke-Git log -1 --format=%cI $commit | Select-Object -First 1).Trim())

if ($Ref -eq "HEAD" -and -not $WorkingTree) {
	$dirty = Invoke-Git status --porcelain --untracked-files=no
	if ($dirty) { Write-Warn "Uncommitted changes are not packaged: this builds the committed HEAD ($($commit.Substring(0, 7)))." }
}

$work = Join-Path ([System.IO.Path]::GetTempPath()) ("pathpack-release-" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$src = Join-Path $work "src"
$stage = Join-Path $work "stage"
New-Item -ItemType Directory -Force -Path $src, $stage | Out-Null

try {
	$srcZip = Join-Path $work "src.zip"
	# core.autocrlf / core.eol off: files exactly as stored in the commit (LF).
	Invoke-Git -c core.autocrlf=false -c core.eol=lf archive --format=zip -o $srcZip $commit | Out-Null
	[System.IO.Compression.ZipFile]::ExtractToDirectory($srcZip, $src)

	# -----------------------------------------------------------------------------------------
	# Stage each addon folder
	# -----------------------------------------------------------------------------------------
	$licenseSrc = Join-Path $src "LICENSE"
	if (-not (Test-Path -LiteralPath $licenseSrc)) { Add-Problem "LICENSE is missing at the repo root: the GPL-3.0 text must ship in the zip." }

	$addons = @(Get-ChildItem -LiteralPath $src -Directory | Where-Object {
			@(Get-ChildItem -LiteralPath $_.FullName -File -Filter "*.toc").Count -gt 0
		} | Sort-Object Name)
	$info = @{}
	foreach ($dir in $addons) {
		$pkgmeta = Join-Path $dir.FullName ".pkgmeta"
		$ignore = @(Get-PkgmetaIgnore $pkgmeta)
		$name = Get-PkgmetaPackageAs $pkgmeta
		if (-not $name) { $name = $dir.Name }
		$dest = Join-Path $stage $name
		$copied = 0
		foreach ($file in Get-ChildItem -LiteralPath $dir.FullName -Recurse -File -Force) {
			$rel = Get-RelPath $dir.FullName $file.FullName
			if ($rel -eq ".pkgmeta" -or (Test-Ignored $rel $ignore)) { continue }
			if (($rel -split '/') | Where-Object { $_ -like ".git*" }) { continue }
			$target = Join-Path $dest $rel
			New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
			Copy-Item -LiteralPath $file.FullName -Destination $target
			$copied++
		}
		if (Test-Path -LiteralPath $licenseSrc) { Copy-Item -LiteralPath $licenseSrc -Destination (Join-Path $dest "LICENSE") }
		$tocPath = Join-Path $dest "$name$TocSuffix.toc"
		$plainToc = Join-Path $dest "$name.toc"
		if (-not (Test-Path -LiteralPath $tocPath)) {
			Add-Problem "$name/$name$TocSuffix.toc is missing: every addon ships a $TocSuffix.toc (WoW Forever, WowUp Hub)."
			$tocPath = (Get-ChildItem -LiteralPath $dest -File -Filter "*.toc" | Select-Object -First 1).FullName
		} elseif ((Test-Path -LiteralPath $plainToc) -and ((Read-Text $plainToc) -cne (Read-Text $tocPath))) {
			Add-Problem "$name/$name.toc and $name/$name$TocSuffix.toc differ: keep them identical (edit both, or copy $name$TocSuffix.toc over $name.toc)."
		}
		$version = Get-TocField (Read-Text $tocPath) "Version"
		$info[$name] = @{ Dir = $dest; Toc = $tocPath; Version = $version; Ignore = $ignore; Source = $dir.FullName }
		Write-Note ("{0,-16} {1,-8} {2} files{3}" -f $name, $version, $copied, $(if ($ignore.Count) { " (ignoring: " + ($ignore -join ", ") + ")" } else { "" }))
	}

	$coreVersion = $null
	if ($info.ContainsKey($CoreAddon)) { $coreVersion = $info[$CoreAddon].Version }
	if (-not $Tag) {
		if (-not $coreVersion) { throw "No -Tag given and no PathPack core version found." }
		$Tag = "v$coreVersion"
	}
	if ($Tag -notmatch '^[A-Za-z0-9._-]+$') { throw "Tag '$Tag' has characters that can't go in a file name." }
	if ($coreVersion -and $Tag -ne "v$coreVersion") {
		Write-Warn "Tag $Tag doesn't match the PathPack core version ($coreVersion in PathPack/PathPack.toc): expected v$coreVersion."
	}

	# -----------------------------------------------------------------------------------------
	# Packager markers (BigWigs packager behavior)
	# -----------------------------------------------------------------------------------------
	$knownToken = '@project-version@'
	$anyToken = '@(project|file)-[a-z-]+@|@build-time@|@(no-)?lib-strip@|@do-not-package@|@non-debug@|@retail@|@version-[a-z]+@'
	foreach ($name in $info.Keys) {
		$a = $info[$name]
		foreach ($file in Get-ChildItem -LiteralPath $a.Dir -Recurse -File | Where-Object { $_.Extension -in ".lua", ".toc", ".xml" }) {
			$rel = Get-RelPath $stage $file.FullName
			$text = Read-Text $file.FullName
			$orig = $text
			$lines = $text -split "`n"
			$changed = $false
			if ($file.Extension -eq ".toc") {
				$inDebug = $false
				for ($i = 0; $i -lt $lines.Count; $i++) {
					$l = $lines[$i]
					if ($l -match '^#@debug@\s*$') { $inDebug = $true; continue }
					if ($l -match '^#@end-debug@\s*$') { $inDebug = $false; continue }
					if ($inDebug -and $l -notmatch '^#') { $lines[$i] = "#$l"; $changed = $true }
				}
			} elseif ($file.Extension -eq ".lua") {
				for ($i = 0; $i -lt $lines.Count; $i++) {
					if ($lines[$i] -match '^(\s*)--@debug@\s*$') { $lines[$i] = "$($Matches[1])--[===[@debug@"; $changed = $true }
					elseif ($lines[$i] -match '^(\s*)--@end-debug@\s*$') { $lines[$i] = "$($Matches[1])--@end-debug@]===]"; $changed = $true }
				}
			}
			if ($changed) { $text = $lines -join "`n" }
			# Tokens in code (Lua string text in Changelog.lua describes markers; that's data, not a token).
			if ($rel -notmatch '/Changelog\.lua$') {
				if ($text.Contains($knownToken)) { $text = $text.Replace($knownToken, $a.Version) }
				$m = [regex]::Match($text, $anyToken)
				if ($m.Success) { Add-Problem "$rel uses packager token $($m.Value), which this release script doesn't implement." }
			}
			if ($text -ne $orig) {
				Write-Text $file.FullName $text
				Write-Note "  markers applied: $rel"
			}
		}
	}

	# -----------------------------------------------------------------------------------------
	# Checks
	# -----------------------------------------------------------------------------------------
	$staged = New-Object System.Collections.Generic.HashSet[string]
	foreach ($f in Get-ChildItem -LiteralPath $stage -Recurse -File) { $staged.Add((Get-RelPath $stage $f.FullName)) | Out-Null }

	# A file referenced by a toc or xml: exact-case match against the staged files (Linux runners are
	# case-sensitive, Windows isn't; the exact check catches a mismatch on both).
	function Test-Ref([string]$fromRel, [string]$baseRel, [string]$refPath, [System.Collections.Generic.HashSet[string]]$seen) {
		$parts = New-Object System.Collections.Generic.List[string]
		foreach ($p in ($baseRel + "/" + $refPath.Replace('\', '/')).Split('/')) {
			if ($p -eq "" -or $p -eq ".") { continue }
			if ($p -eq "..") { if ($parts.Count) { $parts.RemoveAt($parts.Count - 1) }; continue }
			$parts.Add($p)
		}
		$rel = $parts -join "/"
		if (-not $staged.Contains($rel)) {
			$ci = $staged | Where-Object { $_ -ieq $rel } | Select-Object -First 1
			if ($ci) { Add-Problem "$fromRel lists '$refPath', but the file is '$ci' (case differs)." }
			else { Add-Problem "$fromRel lists '$refPath', which isn't in the package ($rel)." }
			return
		}
		if ($rel -like "*.xml" -and $seen.Add($rel)) {
			$xml = Read-Text (Join-Path $stage $rel)
			$dir = ($rel -split '/' | Select-Object -SkipLast 1) -join "/"
			foreach ($m in [regex]::Matches($xml, '<(?:Script|Include)\s+file\s*=\s*"([^"]+)"')) {
				Test-Ref $rel $dir $m.Groups[1].Value $seen
			}
		}
	}

	foreach ($tocFile in Get-ChildItem -LiteralPath $stage -Recurse -File -Filter "*.toc" | Where-Object { $info.ContainsKey($_.Directory.Name) -and $_.Directory.Parent.FullName -eq (Get-Item -LiteralPath $stage).FullName }) {
		$name = $tocFile.Directory.Name
		$tocRel = Get-RelPath $stage $tocFile.FullName
		$toc = Read-Text $tocFile.FullName
		$iface = Get-TocField $toc "Interface"
		if (-not $iface -or $iface -notmatch '^\d+(\s*,\s*\d+)*$') { Add-Problem "$tocRel has no valid '## Interface:' line." }
		foreach ($field in "Title", "Version") {
			if (-not (Get-TocField $toc $field)) { Add-Problem "$tocRel has no '## ${field}:' line." }
		}
		$seen = New-Object System.Collections.Generic.HashSet[string]
		$files = 0
		foreach ($line in $toc -split "`r?`n") {
			$l = $line.Trim()
			if ($l -eq "" -or $l.StartsWith("#")) { continue }
			$files++
			Test-Ref $tocRel $name $l $seen
		}
		if ($files -eq 0) { Add-Problem "$tocRel lists no files." }
	}

	$top = @(Get-ChildItem -LiteralPath $stage | ForEach-Object { $_.Name } | Sort-Object)
	foreach ($r in $RequiredAddons) {
		if ($top -notcontains $r) { Add-Problem "The zip has no $r/ folder at its root (found: $($top -join ', '))." }
	}
	foreach ($t in $top) {
		if (-not $info.ContainsKey($t)) { Add-Problem "Unexpected item at the zip root: $t (only addon folders belong there)." }
	}
	foreach ($rel in $staged) {
		$segments = $rel -split '/'
		foreach ($s in $segments) {
			if ($NeverShip -contains $s -or $s -like ".git*") { Add-Problem "Must not ship: $rel ('$s')."; break }
		}
		$addon = $segments[0]
		if ($info.ContainsKey($addon)) {
			$inner = ($segments | Select-Object -Skip 1) -join "/"
			if (Test-Ignored $inner $info[$addon].Ignore) { Add-Problem "Must not ship: $rel (in $addon/.pkgmeta ignore)." }
		}
		$full = Join-Path $stage $rel
		if ($rel -match '\.(lua|toc|xml|md)$' -and (Read-Text $full).Contains("`r`n")) {
			Add-Problem "$rel has CRLF line endings; files must ship as committed (LF)."
		}
	}

	if ($Errors.Count) {
		foreach ($e in $Errors) { if ($InActions) { Write-Host "::error::$e" } else { Write-Host "ERROR: $e" -ForegroundColor Red } }
		throw "Release checks failed ($($Errors.Count) problem(s)); nothing was written to $OutDir."
	}

	# -----------------------------------------------------------------------------------------
	# Zip (forward-slash entry names, folder entries, commit time on every entry, stable order)
	# -----------------------------------------------------------------------------------------
	New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
	$zipName = "PathPack-$Tag-forever.zip"
	$zipPath = Join-Path $OutDir $zipName
	if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
	$fs = [System.IO.File]::Open($zipPath, [System.IO.FileMode]::CreateNew)
	$zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
	try {
		$dirs = New-Object System.Collections.Generic.SortedSet[string] ([StringComparer]::Ordinal)
		foreach ($rel in $staged) {
			$segments = $rel -split '/'
			for ($i = 1; $i -lt $segments.Count; $i++) { $dirs.Add((($segments[0..($i - 1)]) -join "/") + "/") | Out-Null }
		}
		$entries = New-Object System.Collections.Generic.SortedSet[string] ([StringComparer]::Ordinal)
		foreach ($d in $dirs) { $entries.Add($d) | Out-Null }
		foreach ($rel in $staged) { $entries.Add($rel) | Out-Null }
		foreach ($name in $entries) {
			if ($name.EndsWith("/")) {
				$e = $zip.CreateEntry($name)
				$e.LastWriteTime = $commitTime
				continue
			}
			$e = $zip.CreateEntry($name, [System.IO.Compression.CompressionLevel]::Optimal)
			$e.LastWriteTime = $commitTime
			$out = $e.Open()
			try {
				$bytes = [System.IO.File]::ReadAllBytes((Join-Path $stage $name))
				$out.Write($bytes, 0, $bytes.Length)
			} finally { $out.Dispose() }
		}
	} finally {
		$zip.Dispose()
		$fs.Dispose()
	}

	# -----------------------------------------------------------------------------------------
	# release.json (WowUp / BigWigs packager format)
	# -----------------------------------------------------------------------------------------
	$meta = ($Flavors | ForEach-Object { '        { "flavor": "' + $_ + '", "interface": ' + $Interface + ' }' }) -join ",`n"
	$releaseJson = @"
{
  "releases": [
    {
      "name": "PathPack",
      "version": "$Tag",
      "filename": "$zipName",
      "nolib": false,
      "metadata": [
$meta
      ]
    }
  ]
}
"@
	Write-Text (Join-Path $OutDir "release.json") (($releaseJson -replace "`r`n", "`n") + "`n")

	# -----------------------------------------------------------------------------------------
	# Release notes: each addon's version and its newest CHANGELOG entry
	# -----------------------------------------------------------------------------------------
	$sb = New-Object System.Text.StringBuilder
	[void]$sb.Append("Install with WowUp: Install from URL -> $RepoUrl`n`n")
	[void]$sb.Append("One download with all four addons. PathPack - Priest only turns on for priests.`n`n")
	[void]$sb.Append("| Addon | Version |`n| --- | --- |`n")
	$ordered = @($NotesOrder | Where-Object { $info.ContainsKey($_) }) + @($info.Keys | Where-Object { $NotesOrder -notcontains $_ } | Sort-Object)
	foreach ($name in $ordered) { [void]$sb.Append("| $name | $($info[$name].Version) |`n") }
	foreach ($name in $ordered) {
		$a = $info[$name]
		$changelog = Join-Path $a.Source "CHANGELOG.md"
		[void]$sb.Append("`n## $name $($a.Version)`n`n")
		if (-not (Test-Path -LiteralPath $changelog)) { [void]$sb.Append("_No CHANGELOG.md._`n"); continue }
		$text = (Read-Text $changelog) -replace "`r`n", "`n"
		$m = [regex]::Match($text, '(?ms)^## \[([^\]]+)\][^\n]*\n(.*?)(?=^## \[|\z)')
		if (-not $m.Success) { [void]$sb.Append("_No changelog entry found._`n"); continue }
		$entryVersion = $m.Groups[1].Value
		if ($entryVersion -ne $a.Version) {
			Write-Warn "$name/CHANGELOG.md's newest entry is [$entryVersion], but its .toc says $($a.Version)."
			[void]$sb.Append("_Newest changelog entry: $entryVersion._`n`n")
		}
		# Demote the entry's headings one level under the addon heading.
		$body = [regex]::Replace($m.Groups[2].Value.Trim(), '(?m)^(#{2,5}) ', '#$1 ')
		[void]$sb.Append($body + "`n")
	}
	Write-Text (Join-Path $OutDir "release-notes.md") $sb.ToString()

	# -----------------------------------------------------------------------------------------
	# Summary
	# -----------------------------------------------------------------------------------------
	$check = [System.IO.Compression.ZipFile]::OpenRead($zipPath)
	try {
		$roots = @($check.Entries | ForEach-Object { ($_.FullName -split '/')[0] } | Sort-Object -Unique)
		$count = @($check.Entries | Where-Object { -not $_.FullName.EndsWith("/") }).Count
	} finally { $check.Dispose() }
	Write-Note ""
	Write-Note "Built $zipPath ($count files, $([math]::Round((Get-Item -LiteralPath $zipPath).Length / 1KB)) KB) from $($commit.Substring(0, 7))"
	Write-Note "  zip root: $($roots -join ', ')"
	Write-Note "  also: $(Join-Path $OutDir 'release.json'), $(Join-Path $OutDir 'release-notes.md')"
	if ($InActions -and $env:GITHUB_OUTPUT) {
		Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "tag=$Tag" -Encoding utf8
		Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "zip=$zipPath" -Encoding utf8
		Add-Content -LiteralPath $env:GITHUB_OUTPUT -Value "zipname=$zipName" -Encoding utf8
	}
} finally {
	if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
