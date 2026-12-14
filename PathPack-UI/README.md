# PathPack - UI

> **PathPack - UI** saves your whole UI setup as named profiles shared across your characters. It's part
> of the [PathPack](../README.md) pack. This version saves profiles; applying them comes next. Install the
> whole pack from the [main page](../README.md#install). This page is the full reference.

PathPack - UI is the source of truth for your UI setup on WoW Forever. It saves your whole UI (every
addon's settings, plus Blizzard's Edit Mode layouts, CVars, keybinds and which addons are enabled) as
a named profile stored account-wide. You can then swap any character to any profile with a reload,
with an automatic backup and one-click undo. It's part of the PathPack family and needs the
**PathPack** core addon. Version 0.2.x saves profiles: it captures every ticked addon's
SavedVariables into a named profile. Applying a profile comes in 0.3.0.

## Using it

- `/ppui` opens **Interface → UI Profiles** in the PathPack settings window. `/pathpack` (or `/pp`)
  opens the same window.
- Type a name under **Save current UI** and press Save (or `/ppui save <name>`). Every ticked addon in
  **Addons to capture** is copied into the profile over a few frames; a progress line shows how far it
  is. Saving is blocked in combat. Per-character settings are taken from the character you're on.
- Untick addons you don't want in profiles; the choice is remembered. WeakAuras and addons tagged
  DATA (quest, loot and guide databases like Questie, AtlasLoot and RestedXP) start unticked, because
  they hold content rather than UI settings and can be very large. Each row shows the addon's size at
  its last capture. **+ Add global** captures any other SavedVariables table by name.
- Each profile card has Rename, Re-capture (overwrite with the current UI), Delete and Details (each
  addon and global with its size). Profiles over 5 MB get a warning.
- `/ppui status` prints the version, schema versions, the character, where SavedVariables names came
  from (runtime .toc metadata or the fallback sources), detected addons, profiles and total stored size.
- `/ppui debug` writes the raw name, realm and ruleset API results, every AceDB database's keys and
  the storage key into PathPack's debug log, and opens it filtered to PathPack - UI (copy it with
  Select all, then Ctrl+C). With an older PathPack it prints them to chat instead.

## Characters and rulesets

WoW Forever has rulesets (PvE, PvP, RP, RP-PvP, Hardcore) instead of realms, and characters have
surnames. Profiles show their source as "Name Surname · PvE ruleset". Per-character settings are
stored under the key AceDB-3.0 MINOR 40 builds (`"Name Surname"`). AceDB databases created by an
older embedded AceDB keep an older key (`"Name - "`, the same for every character with that first name). So
each captured AceDB database's own keys are recorded with the profile, and those databases are
marked SHARED. `/ppui debug` lists every AceDB database with its key.

## How addons are detected

1. The .toc `SavedVariables` / `SavedVariablesPerCharacter` fields, read at runtime with
   `C_AddOns.GetAddOnMetadata` if the client returns them (checked on PathPack - UI's own .toc).
2. `PathPackUI:Register` calls.
3. `Data/KnownAddons.lua`, a shipped list of addons and their SavedVariables.
4. AceDB-3.0's registry: every AceDB database is matched to its global name.
5. Globals added with **+ Add global**.

Only loaded addons whose globals exist and are tables are captured.

## For PathPack addons: `PathPackUI:Register`

```lua
-- In the addon's .toc: ## OptionalDeps: PathPack-UI
if PathPackUI and PathPackUI.Register then
    PathPackUI:Register("PathPack", "PathPackDB", "PathPackCharDB")
end
```

`PathPackUI:Register(addonName, svNames [, perCharSVNames])`. `addonName` is the addon's folder
name. `svNames` is one account-wide SavedVariables name or a list of them; `perCharSVNames` is the
same for per-character ones. Invalid input raises an error at the caller's line. Registrations are
remembered between sessions.

## Saved variables

| Variable | Scope | Holds |
| --- | --- | --- |
| `PathPackUI_DB` | account-wide | `schemaVersion` (3), `profiles`, `snapshot` (Save settings), `registeredAddons`, and `backups`, `cvarOwners`, `characterAssignments`, `pendingApply` for later versions. Layout documented in `Core/DB.lua` |
| `PathPackUI_CharDB` | per character | `schemaVersion` |

## Load order

`## RequiredDeps: PathPack` makes PathPack - UI load right after PathPack. The client loads the other
addons roughly alphabetically, so any addon that sorts before "PathPack" (Bartender4, Details, ElvUI,
...) has already loaded and read its SavedVariables by then. AceDB addons don't care, because
profiles are applied through their own `profiles` and `profileKeys` tables. Non-AceDB addons have
their tables replaced on `ADDON_LOADED`, and for those, 0.3.0 needs a way to run first, for example a
tiny loader addon with no dependencies that sorts first (`!PathPackUI-Loader`).

## Local testing

This addon lives in the PathPack monorepo (`PathPack-UI/` in the repo). The repo's
`scripts\link-addons.ps1` junctions it into the WoW Forever AddOns folder together with the other
addons; see [Local testing](../CONTRIBUTING.md#local-testing) in CONTRIBUTING.md. Release zips are built
from this folder's `.pkgmeta`; see [Packaging](../CONTRIBUTING.md#packaging-and-releases).

## Roadmap

| Version | Scope |
| --- | --- |
| 0.1.0 | Skeleton: TOC, SavedVariables and schema, data model stubs, `Register` API, UI Profiles page, `/ppui` |
| 0.2.0 | Snapshot engine: addon discovery, coroutine deep copy into named profiles, profile list (rename, re-capture, delete, details) |
| 0.2.1 | Fixes: version display, rulesets instead of realms, AceDB-matching character key, data addons off by default |
| 0.2.2 | Fixes: unique storage key, per-database AceDB keys, shared-key databases flagged |
| 0.2.3 | Debug output in PathPack's unified debug log |
| 0.3.0 | Apply engine: AceDB route (a "PathPack: <Name>" profile + `profileKeys`), non-AceDB route (full table replace on the addon's `ADDON_LOADED` via the early loader `!PathPackUI-Loader`), staged then ReloadUI, never in combat, automatic backup + "Undo last swap", diff view |
| 0.4.0 | Inspect mode: a keybind toggles it; hover highlights UI elements, click opens an info window (owning addon, frame name, Settings / Move via adapters for ElvUI, Bartender4, Plater, Details and Blizzard Edit Mode, with a generic fallback) |
| 0.5.0 | Blizzard side: Edit Mode layouts, CVars, keybinds, addon enable/disable list per profile |
| 0.6.0 | CVar conflict picker: see which addons set the same CVar, pick an owner, owner's value re-asserted after load |
| 0.7.0 | Load screen: profile previews (screenshots, `Tools/` preview-sync script) and a "what loaded with what" report |
| 0.8.0 | Multi-character assignment |
| 0.9.0 | Export/import strings (LibSerialize + LibDeflate), polish, release prep |
| 1.0.0 | Release |
