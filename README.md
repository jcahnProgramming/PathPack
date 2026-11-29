# PathPack (monorepo)

PathPack is a family of World of Warcraft addons for WoW Forever. Each top-level folder is its own
addon and its own CurseForge project:

| Folder | Addon | Role |
| --- | --- | --- |
| [PathPack/](PathPack/) | PathPack | Shared core: public API, feature registry, saved settings, settings window, theme presets, minimap button, slash commands. No class-specific code. Embeds LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0 and LibSharedMedia-3.0 in `PathPack/Libs` (see [Libs/LICENSES.md](PathPack/Libs/LICENSES.md)). |
| [PathPack-Priest/](PathPack-Priest/) | PathPack - Priest | Priest class pack. Depends on PathPack. |

Players install **PathPack** plus only the class packs they need. Each class pack declares
`## RequiredDeps: PathPack`, registers a module with `PathPack:RegisterModule`, and adds its fixes with
`PathPack:RegisterFeature` (with an optional `category`/`group` that places it under General, Race or
Class in the settings window). The core owns all saved state (`PathPackCharDB` per character,
`PathPackDB` account-wide). See
[PathPack/README.md](PathPack/README.md#building-a-class-pack) for the class pack API.

New class packs go in new top-level folders named `PathPack-{Class}`.

## Dev-only code (`@debug@` markers)

Some code exists only in dev builds (running straight from this repo) and is stripped by the
CurseForge / BigWigs packager in release builds. Today that's the PathPack dev log:
`/pathpack log`, the "Copy debug log" button in the settings footer, and the dev log's row on the
settings Windows page.

- In a `.toc`, files listed between `#@debug@` and `#@end-debug@` lines are commented out in
  releases. In dev, those marker lines are ordinary toc comments, so the files load.
- In Lua, code between `--@debug@` and `--@end-debug@` is turned into a block comment in releases
  (`--[===[@debug@ ... --@end-debug@]===]`). Don't put `]===]` inside such a block.
- Dev-only files live in `PathPack/Dev/`. The core must work without them. It only uses dev
  hooks behind nil checks (`ns.logSink`, `ns.errorSink`, `ns.DevLog`), so with the file absent,
  output just prints and no button or slash command appears.

## Local testing

The addon folders are linked into the WoW Forever AddOns folder with **directory junctions**, so edits in
this repo are live in-game after `/reload`:

```
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack         -> D:\Dev\PathPack\PathPack
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-Priest  -> D:\Dev\PathPack\PathPack-Priest
```

To create or refresh the links, run:

```powershell
powershell -ExecutionPolicy Bypass -File D:\Dev\PathPack\scripts\link-addons.ps1
```

The script links every top-level folder that contains a `.toc` file, so new class packs are picked up
automatically. It's safe to re-run:

- Existing junctions that already point at the right folder are left alone.
- An existing real folder, or a junction pointing elsewhere, is reported and never deleted or overwritten.
- If Windows denies access, it prints the exact command to run in an elevated (Run as Administrator) PowerShell.

Use `-AddOnsPath <path>` to target a different AddOns folder.

To link one addon by hand:

```powershell
New-Item -ItemType Junction -Path "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack" -Target "D:\Dev\PathPack\PathPack"
```

Removing a junction (`Remove-Item <link>` on the link itself, not `-Recurse`) only removes the link, not the repo folder.
