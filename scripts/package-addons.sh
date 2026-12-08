#!/usr/bin/env bash
# Builds one release zip per addon with the BigWigs packager (release.sh), without uploading.
#
# The packager expects the addon at the root of a git checkout, with its .pkgmeta there. This repo
# holds several addons, so for each one this script splits that folder's history out
# (git subtree split), checks it out into a temporary standalone repo, and runs release.sh in it.
# Each addon's own <Addon>/.pkgmeta is used unchanged, exactly as when the addons had separate repos.
#
# Usage (Git Bash):
#   scripts/package-addons.sh /path/to/release.sh              # every top-level folder with a .toc
#   scripts/package-addons.sh /path/to/release.sh PathPack-UI  # only the named addon(s)
#
# Zips land in .release/ at the repo root (git-ignored). Extra release.sh options can be passed in
# RELEASE_ARGS, e.g. RELEASE_ARGS="-g 1.15.0". Uploading is always skipped (-d).
set -euo pipefail

release_sh=$(realpath "${1:?usage: scripts/package-addons.sh /path/to/release.sh [Addon ...]}")
shift
repo=$(git -C "$(dirname "$0")/.." rev-parse --show-toplevel)
out="$repo/.release"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

addons=("$@")
if [ ${#addons[@]} -eq 0 ]; then
	for d in "$repo"/*/; do
		compgen -G "$d*.toc" >/dev/null && addons+=("$(basename "$d")")
	done
fi

mkdir -p "$out"
for a in "${addons[@]}"; do
	if [ ! -f "$repo/$a/.pkgmeta" ]; then
		echo "SKIP $a: no $a/.pkgmeta" >&2
		continue
	fi
	echo "== $a"
	commit=$(git -C "$repo" subtree split -q --prefix="$a" HEAD)
	ref="refs/package-addons/$a"
	git -C "$repo" update-ref "$ref" "$commit"
	git init -q "$work/$a"
	# autocrlf off: package the LF files exactly as committed.
	git -C "$work/$a" -c core.autocrlf=false fetch -q "$repo" "$ref"
	git -C "$work/$a" -c core.autocrlf=false -c advice.detachedHead=false checkout -q FETCH_HEAD
	git -C "$repo" update-ref -d "$ref"
	(cd "$work/$a" && bash "$release_sh" -d -r "$out" ${RELEASE_ARGS:-})
done
echo "Done. Zips are in $out"
