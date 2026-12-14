# Contributing to PathPack

Developer notes for the PathPack repo: layout, local testing, tests, changelogs, packaging and
releases. Players want the [README](README.md) instead.

PathPack is a family of World of Warcraft addons for WoW Forever. Each top-level folder that contains a
`.toc` is its own addon:

| Folder | Addon | Role |
| --- | --- | --- |
| [PathPack/](PathPack/) | PathPack | Shared core: public API, feature registry, saved settings, settings window, theme presets, minimap button, slash commands, unified debug log. No class-specific code. Embeds LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0 and LibSharedMedia-3.0 in `PathPack/Libs` (see [Libs/LICENSES.md](PathPack/Libs/LICENSES.md)). |
| [PathPack-Priest/](PathPack-Priest/) | PathPack - Priest | Priest class pack. Depends on PathPack. |
| [PathPack-UI/](PathPack-UI/) | PathPack - UI | UI profiles: save and swap your whole UI setup (addon and Blizzard settings) across characters. Depends on PathPack. |
| [PathPack-Gear/](PathPack-Gear/) | PathPack - Gear | Item tooltip upgrade % for your spec and play style, plus why. Works alone; uses PathPack's settings window, theme and debug log when PathPack is installed (`OptionalDeps`). |

Repo rules (line endings, secret values on WoW Forever, the Expressway glyph list, versioning) are in
[CLAUDE.md](CLAUDE.md). They apply to every change, by hand or AI-assisted.

## Repo layout

```
<repo>\
  PathPack\              core addon
  PathPack-Priest\       Priest class pack
  PathPack-UI\           UI profiles addon
  PathPack-Gear\         gear scoring addon
  scripts\
    link-addons.ps1      junctions every addon folder into the AddOns folder (local testing)
    package-release.ps1  builds the GitHub release zip (all addons in one zip) into .release\
    package-addons.sh    builds one zip per addon with the BigWigs packager (CurseForge-style)
    build-changelogs.*   turns each addon's CHANGELOG.md into its generated Changelog.lua
  tests\                 offline checks: static Lua checks + mocked-client scenarios (never shipped)
  .github\workflows\
    release.yml          tag v* builds and publishes the GitHub release
  .previews\              screenshots for the README and WowUp's Hub (never shipped)
  .github\FUNDING.yml    the Buy Me a Coffee link on GitHub and in WowUp
  .gitignore
  README.md              player-facing landing page
  CONTRIBUTING.md        this file
  CLAUDE.md              rules for AI-assisted sessions (secret values, glyphs, versioning, releasing)
```

Each addon folder has its own `README.md`, `CHANGELOG.md`, `.pkgmeta` and two identical `.toc` files
(`<Addon>_Forever.toc` and the plain `<Addon>.toc` fallback), and its own version (the `## Version:` line
in its `.toc` files). PathPack - UI and PathPack - Gear started as separate repos and
were imported with their full history, so `git log -- PathPack-UI` shows their whole past.

Players install **PathPack** plus only the packs they need. Each class pack declares
`## RequiredDeps: PathPack`, registers a module with `PathPack:RegisterModule`, and adds its fixes with
`PathPack:RegisterFeature` (with an optional `category`/`group` that places it under General, Race or
Class in the settings window). The core owns all saved state (`PathPackCharDB` per character,
`PathPackDB` account-wide); the UI and Gear addons keep their own SavedVariables. See
[PathPack/README.md](PathPack/README.md#building-a-class-pack) for the class pack API.

New class packs go in new top-level folders named `PathPack-{Class}`.

## Local testing

The addon folders are linked into the WoW Forever AddOns folder with **directory junctions**, so edits in
this repo are live in-game after `/reload`:

```
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack         -> <repo>\PathPack
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-Priest  -> <repo>\PathPack-Priest
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-UI      -> <repo>\PathPack-UI
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-Gear    -> <repo>\PathPack-Gear
```

To create or refresh the links, run:

```powershell
powershell -ExecutionPolicy Bypass -File <repo>\scripts\link-addons.ps1
```

The script links every top-level folder that contains a `.toc` file, so new addons and class packs are
picked up automatically. It's safe to re-run:

- Existing junctions that already point at the right folder are left alone.
- An existing real folder, or a junction pointing elsewhere, is reported and never deleted or overwritten.
  Remove a stale junction yourself first (see below), then re-run.
- If Windows denies access, it prints the exact command to run in an elevated (Run as Administrator) PowerShell.

Use `-AddOnsPath <path>` to target a different AddOns folder.

To link one addon by hand:

```powershell
New-Item -ItemType Junction -Path "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack" -Target "<repo>\PathPack"
```

To remove a junction, remove only the link with `cmd /c rmdir "<link path>"` (no `/s`). That deletes
the junction and never touches the folder it points to. Avoid `Remove-Item` on junctions: with
`-Recurse`, or on older PowerShell versions, it can delete the target's contents.

## Tests

Offline checks run with Node; see [tests/README.md](tests/README.md).

```sh
cd tests
npm install   # once
npm test      # static Lua checks (parse, locals, upvalues, LF, .toc pairs) + mocked-client scenarios
```

The scenarios load the real addon files into a mocked client where secret values fail every
comparison and truthiness test, as they do on WoW Forever. Run them after changing addon Lua.

## Changelogs and What's New

Each addon's `CHANGELOG.md` is the single source of truth for the in-game What's New window. After
every CHANGELOG edit, regenerate the `Changelog.lua` data files (never edit those by hand):

```powershell
powershell -ExecutionPolicy Bypass -File scripts\build-changelogs.ps1    # or: bash scripts/build-changelogs.sh
```

Format: `## [x.y.z]`, an optional intro line, then `### Added / Changed / Fixed / Removed` with `-`
bullets (nested bullets indented by two spaces). Patch versions for fixes, minor versions for features;
the `## Version:` line in both `.toc` files changes with each entry.

## Dev-only code (`@debug@` markers)

Some code can exist only in dev builds (running straight from this repo) and is stripped by the
CurseForge / BigWigs packager in release builds. Nothing uses the markers right now: the dev log
became the unified debug log (`PathPack/Core/DebugLog.lua`), which ships in every build.

- In a `.toc`, files listed between `#@debug@` and `#@end-debug@` lines are commented out in
  releases. In dev, those marker lines are ordinary toc comments, so the files load.
- In Lua, code between `--@debug@` and `--@end-debug@` is turned into a block comment in releases
  (`--[===[@debug@ ... --@end-debug@]===]`). Don't put `]===]` inside such a block.
- Dev-only files go in a `Dev/` folder inside the addon (listed between the markers in the `.toc`).
  Each addon's `.pkgmeta` leaves its `Dev/` and `Tools/` folders out of release zips. The addon must
  work without them.

## Packaging and releases

**GitHub releases** (what players install): one zip, `PathPack-<tag>-forever.zip`, with every addon
folder at its root, plus `release.json` (flavor `forever`, interface 16001) for WowUp. Pushing a tag `v*`
runs `.github/workflows/release.yml`, which builds it with `scripts/package-release.ps1` and publishes
the release "PathPack <tag>". Build it locally to inspect it first:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\package-release.ps1                # committed HEAD
powershell -ExecutionPolicy Bypass -File scripts\package-release.ps1 -WorkingTree   # uncommitted edits too (checking only)
powershell -ExecutionPolicy Bypass -File scripts\package-release.ps1 -Ref v0.7.1    # a tag or commit
```

Output goes to `.release\` (git-ignored). Each addon folder is copied on its own, minus its `.pkgmeta`
`ignore:` paths and the `.pkgmeta` itself, with a copy of `LICENSE`. The script applies
`@project-version@` and `@debug@` markers as the BigWigs packager does. It fails on:
- a broken `.toc` (missing file, wrong case, no `## Interface:`);
- a missing `<Addon>_Forever.toc`, or one that differs from the plain `<Addon>.toc`;
- a missing addon folder, or CRLF files;
- anything that must not ship (`tests`, `scripts`, `.github`, `.previews`, `.git`, `CLAUDE.md`, ignored
  dev folders).

To cut a release:

1. Bump each changed addon's version and CHANGELOG, then run `scripts\build-changelogs.ps1`.
2. Commit and push. Optional: Actions tab > **Release** > **Run workflow** for a dry run (builds and
   uploads the zip as an artifact, publishes nothing).
3. Tag `v<PathPack core version>` and push the tag: `git tag v0.7.1`, `git push origin v0.7.1`.

Every release needs a new tag that matches the PathPack core version. A release with only sub-addon
changes still bumps the core's patch version (with a one-line core CHANGELOG entry such as "Bundles
PathPack-Priest 0.8.2.").

**WowUp Hub listing:** the Hub reads the `_Forever.toc` names and `release.json`. Categories come from
the repo's GitHub topics, the icon from the repo's social preview image, screenshots from `.previews/`
on the tagged commit, and the support link from `.github/FUNDING.yml`.

**Per-addon zips** (CurseForge-style, not used for GitHub releases): each addon is packaged on its own,
from its own `<Addon>/.pkgmeta` (`package-as: <Addon>`, ignoring `Tools`, `Dev` and `tests`). The BigWigs
packager (`release.sh`) expects the addon at the root of a git checkout, so `scripts/package-addons.sh`
splits each addon folder's history out (`git subtree split`), checks it out into a temporary repo and
runs `release.sh -d` (no upload) there. Run it from Git Bash:

```bash
scripts/package-addons.sh /path/to/release.sh              # every addon
scripts/package-addons.sh /path/to/release.sh PathPack-UI  # just one
```

It packages the committed `HEAD`, not uncommitted edits. Zips land in `.release/` (git-ignored).
