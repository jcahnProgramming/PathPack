# PathPack - UI

PathPack - UI is the source of truth for your UI setup on WoW Forever. It saves your whole UI (every
addon's settings, plus Blizzard's Edit Mode layouts, CVars, keybinds and which addons are enabled) as
a named profile stored account-wide. You can then swap any character to any profile with a reload,
with an automatic backup and one-click undo. It's part of the PathPack family and needs the
**PathPack** core addon. Version 0.1.0 is a skeleton: it adds the UI Profiles page, the slash
commands, the saved-data layout and the registration API. Saving and applying profiles come in the
next versions.

## Using it

- `/ppui` opens **Interface → UI Profiles** in the PathPack settings window. `/pathpack` (or `/pp`)
  opens the same window.
- `/ppui status` prints the version, schema versions, registered addons and profile count.

## For PathPack addons: `PathPackUI:Register`

```lua
-- In the addon's .toc: ## OptionalDeps: PathPack-UI
if PathPackUI and PathPackUI.Register then
    PathPackUI:Register("PathPack", { "PathPackDB", "PathPackCharDB" })
end
```

`addonName` is the addon's folder name. `svNames` is one SavedVariables name or a list of them.
Invalid input raises an error at the caller's line. In 0.1.0 registrations are kept in memory only.

## Saved variables

| Variable | Scope | Holds |
| --- | --- | --- |
| `PathPackUI_DB` | account-wide | `schemaVersion`, `profiles`, `backups`, `cvarOwners`, `characterAssignments`, `registeredAddons`, `pendingApply` (all empty in 0.1.0; layout documented in `Core/DB.lua`) |
| `PathPackUI_CharDB` | per character | `schemaVersion` |

## Load order

`## RequiredDeps: PathPack` makes PathPack - UI load right after PathPack. The client loads the other
addons roughly alphabetically, so any addon that sorts before "PathPack" (Bartender4, Details, ElvUI,
...) has already loaded and read its SavedVariables by then. AceDB addons don't care, because
profiles are applied through their own `profiles` and `profileKeys` tables. Non-AceDB addons have
their tables replaced on `ADDON_LOADED`, and for those, 0.3.0 needs a way to run first, for example a
tiny loader addon with no dependencies that sorts first (`!PathPackUI-Loader`).

## Local testing

This addon lives in its own repo (`D:\Dev\PathPack-UI`), so `PathPack\scripts\link-addons.ps1` doesn't
link it. Link it by hand once:

```powershell
New-Item -ItemType Junction -Path "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-UI" -Target "D:\Dev\PathPack-UI"
```

## Roadmap

| Version | Scope |
| --- | --- |
| 0.1.0 | Skeleton: TOC, SavedVariables and schema, data model stubs, `Register` API, UI Profiles page, `/ppui` |
| 0.2.0 | Snapshot engine: deep-copy registered and tracked addons' SavedVariables into a named profile |
| 0.3.0 | Apply engine (AceDB profiles + staged full-table replace on load), backups, undo last swap, combat guard |
| 0.4.0 | Blizzard side: Edit Mode layouts, CVars, keybinds, addon enable list |
| 0.5.0 | CVar conflict picker: see which addons set the same CVar and pick an owner |
| 0.6.0 | Load screen, screenshot previews, `Tools/` preview-sync script |
| 0.7.0 | Multi-character assignment |
| 0.8.0 | Export/import strings (LibSerialize + LibDeflate) |
| 0.9.0 | Polish and release prep |
| 1.0.0 | Release, with the author's own UI as the first built-in profile |
