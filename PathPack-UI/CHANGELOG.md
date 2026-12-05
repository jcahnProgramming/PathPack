# Changelog: PathPack - UI

All notable changes to PathPack - UI are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

## [0.2.0]

Snapshot engine: save your current UI as a named profile. Profiles can't be applied yet (0.3.0).

### Added
- **Discovery** of every capturable addon and its SavedVariables. On load, PathPack - UI checks whether the client returns the `SavedVariables` / `SavedVariablesPerCharacter` .toc fields through `C_AddOns.GetAddOnMetadata` (it asks for its own fields, which must contain `PathPackUI_DB`). If it does, that is the main source. Merged in either way: `PathPackUI:Register` registrations, a shipped known-addons table (`Data/KnownAddons.lua`, checked against the .toc files of the addons installed for WoW Forever), AceDB-3.0's registry (each database's SavedVariables table matched to its global name), and globals you add yourself. Only loaded addons whose globals exist and are tables are listed. Each one records its version and whether it uses AceDB. PathPack - UI's own SavedVariables are never captured.
- **Capture**: the ticked addons' SavedVariables are deep-copied into the profile. The copy runs a few milliseconds per frame, so large addons (ElvUI, WeakAuras) don't freeze the game or cause "script ran too long", and it pauses during combat. It keeps key types and stops at loops. It leaves out functions, userdata and frames, counts what it left out, and estimates each table's size. Per-character SavedVariables are captured for the current character only, under its `Name-Realm` key. A cancelled or failed capture saves nothing.
- **UI Profiles page**:
  - "Save current UI as..." box and Save button. Saving is refused during combat with a message. A status line shows progress (addon, table count, size so far, progress bar, Cancel).
  - "Addons to capture" checklist. Every detected addon is ticked by default except WeakAuras (its data can be very large). Your choices are kept between saves, with All / None buttons and Hide / Show. Hover a row to see its globals and where they were found.
  - "+ Add global" field to capture any other SavedVariables table by name. Globals you added can be removed again.
  - A card per profile with name, date, source character (class and spec), addon count and size. Each card has Rename, Re-capture and Delete, with a red confirm strip for Delete and Re-capture. A Details expander lists each captured addon with its version, AceDB flag and size, and each global with its size. A warning appears on profiles over 5 MB (the profile is still saved). A disabled "Apply (0.3.0)" button stands in for applying.
- `/ppui save <name>` saves the current UI from chat. `/ppui status` also shows the SavedVariables source (runtime metadata or fallback), the detected and ticked addon counts, the profile count and the total stored size.
- `PathPackUI:Register(addonName, svNames [, perCharSVNames])`: the optional third argument lists per-character SavedVariables. Registrations are now saved in `PathPackUI_DB.registeredAddons` between sessions.

### Changed
- `PathPackUI_DB` schema 2. Profiles have the documented 0.2.0 shape (`id`, `source`, `addons[addon] = { version, isAceDB, aceDB, sv, perChar, bytes, ... }`, `totalBytes`, `previewCapturedAt`), and the new `snapshot` table holds the Save settings. The 1 → 2 migration converts any profile in the 0.1.0 draft shape (`strategy` → `isAceDB`, `screenshotAt` → `previewCapturedAt`, sizes totalled). It also drops entries that aren't tables and gives every saved registration a `svNames` list.
- Roadmap reordered: inspect mode is now 0.4.0, which moves the later versions up by one (see README).

## [0.1.0]

Skeleton release. Nothing is saved or applied yet.

### Added
- Addon `PathPack - UI` (`## RequiredDeps: PathPack`), registered with PathPack as the "UI" module.
- SavedVariables: `PathPackUI_DB` (account-wide) and `PathPackUI_CharDB` (per character), each with a `schemaVersion` (1). A migration runner runs on load. It has no steps yet, and it leaves a table saved by a newer version untouched.
- Data model stubs in `PathPackUI_DB`, all empty and documented in `Core/DB.lua`: `profiles`, `backups`, `cvarOwners`, `characterAssignments`, `registeredAddons`, `pendingApply`.
- `PathPackUI:Register(addonName, svNames)`: records which SavedVariables belong to an addon. Registrations are kept in memory only. It validates its input and raises an error at the caller's line for an empty addon name, a bad or duplicate SavedVariables name, or an empty or non-list `svNames`. Registering the same addon again replaces its entry. Also `PathPackUI:GetRegistration(addonName)` and `PathPackUI:GetRegisteredCount()`.
- **UI Profiles** page in the PathPack settings window (Interface → UI Profiles), with the empty state "No profiles yet — saving arrives in 0.2.0". It's built with PathPack's settings widget kit, so it uses the theme colors and the Expressway font. Needs PathPack with `RegisterSettingsPage`.
- `/ppui` opens the UI Profiles page. `/ppui status` prints the version, both schema versions, the registered addon count and names, and the profile count.
- `Previews/manifest.lua` (an empty list of profile ids that have a preview), loaded from the .toc.
- `Tools/` with a README describing the planned preview-sync script. `.pkgmeta` leaves `Tools/` and `Dev/` out of release packages.
