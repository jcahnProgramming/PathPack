# PathPack (monorepo)

PathPack is a family of World of Warcraft addons for WoW Forever. Each top-level folder that contains a
`.toc` is its own addon and its own CurseForge project:

| Folder | Addon | Role |
| --- | --- | --- |
| [PathPack/](PathPack/) | PathPack | Shared core: public API, feature registry, saved settings, settings window, theme presets, minimap button, slash commands, unified debug log. No class-specific code. Embeds LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0 and LibSharedMedia-3.0 in `PathPack/Libs` (see [Libs/LICENSES.md](PathPack/Libs/LICENSES.md)). |
| [PathPack-Priest/](PathPack-Priest/) | PathPack - Priest | Priest class pack. Depends on PathPack. |
| [PathPack-UI/](PathPack-UI/) | PathPack - UI | UI profiles: save and swap your whole UI setup (addon and Blizzard settings) across characters. Depends on PathPack. |
| [PathPack-Gear/](PathPack-Gear/) | PathPack - Gear | Item tooltip upgrade % for your spec and play style, plus why. Works alone; uses PathPack's settings window, theme and debug log when PathPack is installed (`OptionalDeps`). |

## Repo layout

```
D:\Dev\PathPack\
  PathPack\              core addon
  PathPack-Priest\       Priest class pack
  PathPack-UI\           UI profiles addon
  PathPack-Gear\         gear scoring addon
  scripts\
    link-addons.ps1      junctions every addon folder into the AddOns folder (local testing)
    package-addons.sh    builds one release zip per addon (packaging)
  .gitignore
  README.md
```

Each addon folder has its own `README.md`, `CHANGELOG.md`, `.toc` and `.pkgmeta`, and its own version
(the `## Version:` line in its `.toc`). PathPack - UI and PathPack - Gear started as separate repos and
were imported with their full history, so `git log -- PathPack-UI` shows their whole past.

Players install **PathPack** plus only the packs they need. Each class pack declares
`## RequiredDeps: PathPack`, registers a module with `PathPack:RegisterModule`, and adds its fixes with
`PathPack:RegisterFeature` (with an optional `category`/`group` that places it under General, Race or
Class in the settings window). The core owns all saved state (`PathPackCharDB` per character,
`PathPackDB` account-wide); the UI and Gear addons keep their own SavedVariables. See
[PathPack/README.md](PathPack/README.md#building-a-class-pack) for the class pack API.

New class packs go in new top-level folders named `PathPack-{Class}`.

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

## Packaging

Each addon is packaged on its own, from its own `<Addon>/.pkgmeta` (`package-as: <Addon>`, ignoring
`Tools` and `Dev`). The BigWigs packager (`release.sh`) expects the addon at the root of a git
checkout, so `scripts/package-addons.sh` splits each addon folder's history out
(`git subtree split`), checks it out into a temporary repo and runs `release.sh -d` (no upload) there.
Run it from Git Bash:

```bash
scripts/package-addons.sh /path/to/release.sh              # every addon
scripts/package-addons.sh /path/to/release.sh PathPack-UI  # just one
```

It packages the committed `HEAD`, not uncommitted edits. Zips land in `.release/` (git-ignored).

## Local testing

The addon folders are linked into the WoW Forever AddOns folder with **directory junctions**, so edits in
this repo are live in-game after `/reload`:

```
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack         -> D:\Dev\PathPack\PathPack
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-Priest  -> D:\Dev\PathPack\PathPack-Priest
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-UI      -> D:\Dev\PathPack\PathPack-UI
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-Gear    -> D:\Dev\PathPack\PathPack-Gear
```

To create or refresh the links, run:

```powershell
powershell -ExecutionPolicy Bypass -File D:\Dev\PathPack\scripts\link-addons.ps1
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
New-Item -ItemType Junction -Path "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack" -Target "D:\Dev\PathPack\PathPack"
```

To remove a junction, remove only the link with `cmd /c rmdir "<link path>"` (no `/s`). That deletes
the junction and never touches the folder it points to. Avoid `Remove-Item` on junctions: with
`-Recurse`, or on older PowerShell versions, it can delete the target's contents.
