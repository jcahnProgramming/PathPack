#!/usr/bin/env bash
# Generates <Addon>/Changelog.lua from <Addon>/CHANGELOG.md for every top-level addon folder (one with a .toc).
# Same rules and byte-identical output as scripts/build-changelogs.ps1; see that file for the parsing rules.
#
# Usage (Git Bash): bash scripts/build-changelogs.sh
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
count=0
for dir in "$repo"/*/; do
	name=$(basename "$dir")
	# An addon folder: <Addon>.toc or <Addon>_Forever.toc.
	[[ ( -f "$dir/$name.toc" || -f "$dir/${name}_Forever.toc" ) && -f "$dir/CHANGELOG.md" ]] || continue
	LC_ALL=C awk '
	function strip(s) {
		while (match(s, /\[[^]]*\]\([^)]*\)/)) {
			inner = substr(s, RSTART, RLENGTH)
			sub(/\]\(.*$/, "", inner); sub(/^\[/, "", inner)
			s = substr(s, 1, RSTART - 1) inner substr(s, RSTART + RLENGTH)
		}
		gsub(/\*\*/, "", s); gsub(/`/, "", s)
		sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s)
		return s
	}
	function q(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); return "\"" s "\"" }
	function add(kind, level, text) { n++; K[n] = kind; L[n] = level; X[n] = text }
	function flush() {
		if (!have) return
		printf "\t{ version = %s, date = %s, items = {\n", q(ver), (date == "" ? "nil" : q(date))
		for (i = 1; i <= n; i++) printf "\t\t{ \"%s\", %d, %s },\n", K[i], L[i], q(X[i])
		printf "\t} },\n"
	}
	BEGIN {
		print "-- Generated from CHANGELOG.md by scripts/build-changelogs.ps1 (or .sh). Do not edit by hand."
		print "local _, ns = ..."
		print "ns.CHANGELOG = {"
		have = 0; blank = 1
	}
	{
		line = $0
		sub(/[\r \t]+$/, "", line)
		if (line ~ /^## \[[^]]+\]/) {
			flush()
			have = 1; n = 0; blank = 1
			ver = line; sub(/^## \[/, "", ver); rest = ver
			sub(/\].*$/, "", ver); sub(/^[^]]*\]/, "", rest)
			sub(/^[ \t]+/, "", rest)
			while (rest ~ /^(-|\342\200\223|\342\200\224)/) {
				if (rest ~ /^-/) rest = substr(rest, 2); else rest = substr(rest, 4)
			}
			sub(/^[ \t]+/, "", rest); sub(/^[ \t]+/, "", ver); sub(/[ \t]+$/, "", ver)
			date = rest
			next
		}
		if (!have) next
		if (line == "") { blank = 1; next }
		if (line ~ /^###+[ \t]+/) { t = line; sub(/^###+[ \t]+/, "", t); add("h", 0, strip(t)); blank = 0; next }
		if (line ~ /^ *[-*] /) {
			match(line, /^ */); ind = RLENGTH
			t = substr(line, ind + 3)
			add("b", int(ind / 2) + 1, strip(t)); blank = 0; next
		}
		match(line, /^ */); ind = RLENGTH
		t = strip(line)
		if (!blank && n > 0 && K[n] != "h") X[n] = X[n] " " t
		else add("p", int(ind / 2), t)
		blank = 0
	}
	END { flush(); print "}" }
	' "$dir/CHANGELOG.md" > "$dir/Changelog.lua"
	echo "$name/Changelog.lua"
	count=$((count + 1))
done
echo "Generated $count changelog data file(s)."
