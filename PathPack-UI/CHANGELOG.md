# Changelog: PathPack - UI

All notable changes to PathPack - UI are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

## [0.2.4]

### Added
- What's New notes for PathPack - UI in PathPack's What's New window (needs PathPack 0.7.0).

### Changed
- Docs, code comments and older changelog entries use a made-up example character ("Name Surname · PvE ruleset") and a repo-relative path.

## [0.2.3]

Debug output moves to PathPack's unified debug log (needs a PathPack with `PathPack:DebugLog`, added in PathPack's unreleased version).

### Changed
- `/ppui debug` no longer prints to chat. It writes everything it printed into the PathPack debug log under the source "PathPack - UI", then opens the log window filtered to that source. That covers the name, realm and ruleset API results, one line per AceDB database, and the storage-key summary. With a PathPack too old to have the debug log, it prints to chat as before, with a note to update PathPack.
- PathPack - UI's diagnostics (SavedVariables discovery mode, registrations, character-key migrations) go to the debug log as "PathPack - UI" lines instead of chat debug lines.
- `/ppui status` stays in chat: it's short and meant to be read there. So do user-facing messages (save results, the large-profile warning, migration failures); PathPack also copies every chat line into the log.

### Added
- Every debug log copy's header includes a PathPack - UI block: version, account and character schema versions, storage key, SavedVariables source, detected addon count, profile count and stored size (`PathPack:AddDebugLogHeader`).

## [0.2.2]

Fixes the AceDB character-key mismatch found in-game (`/ppui debug` on Name Surname: live `"Name - "`, rebuilt `"Name Surname"`).

Cause: AceDB databases don't all share one key. When a newer embedded AceDB-3.0 loads, it swaps in its methods for existing databases but keeps each database's `keys`. AtlasLoot's copy (MINOR 28, `UnitName .. " - " .. GetRealmName()`) loads before the MINOR 40 copies, so the databases it created keep `"Name - "` for the whole session. With no realm, that key is the same for every character with that first name. 0.2.1 sampled one live database and could pick that key.

### Fixed
- PathPack - UI's own per-character storage key is always built the way AceDB-3.0 MINOR 40 builds it: `"Name Surname"` when the client has surnames, otherwise `"Name - Realm"`, and just the name when there is neither. It's never read from a live database.

### Added
- Per-database AceDB keys. A capture records each captured AceDB database's own keys under `addons[addon].aceKeys[global] = { char, realm, profile, profileKeyFound, profileKeyValue, sharedCharKey }`. Here `profileKeyFound` and `profileKeyValue` give this character's entry in that database's `profileKeys`. 0.3.0 will apply per database with that database's key.
- Shared-key databases. A database whose character key doesn't contain this character's surname (e.g. `"Name - "`) is marked `sharedCharKey`, and so is its addon entry. Card Details show "SHARED" on the addon and its global, with the note "This addon can't tell your same-named characters apart — applying will affect all of them."
- `/ppui debug` lists every AceDB database, one line each: owning addon, global, character key, which AceDB generation built the key (MINOR 39+ or older), its `profileKeys` entry, and OK / SHARED. It also shows the live AceDB library's MINOR. The summary line shows the storage key (source: built), the earlier keys migrated from, and the display text.
- The `/ppui status` Character line shows the storage key and how many AceDB databases use a shared key.

### Changed
- `PathPackUI_DB` schema 4. The 3 → 4 migration moves per-character captures that 0.2.1 stored under `"Name - "` (and any left under 0.2.0's `"Name-Unknown"`) to the storage key, for the character you're on. A profile counts as yours when its `source.surname` matches yours. Profiles from before 0.2.1 have no surname, so first name and class must match instead. Other characters' profiles move when those characters log in. Profiles saved before 0.2.2 have no `aceKeys`; Re-capture adds them.

## [0.2.1]

Fixes from the first in-game test of 0.2.0.

### Fixed
- Versions starting with "v" or "V" no longer show twice ("vv4.11.37"). A leading v/V is dropped before PathPack - UI adds its own. This applies everywhere a version is shown: the checklist, card details, `/ppui status` and the page footer.
- Cards showed "Name-Unknown (Priest)". WoW Forever has rulesets instead of realms, and `GetRealmName()` is empty there. Cards and the status line now show "Name Surname · PvE ruleset". When the client has no rulesets they show just the name, never "Unknown" and never "realm".
- Per-character captures are now stored under the exact key AceDB-3.0 uses for `profileKeys` on this client, so 0.3.0 can apply them. The installed AceDB (MINOR 40) uses `"Name Surname"` from `UnitNameUnmodified("player")` when `RegionalUniqueNamesEnabled()` is true; otherwise it uses `"Name - Realm"`. PathPack - UI reads the key from a live AceDB database (`db.keys.char`). It rebuilds it with AceDB's own code only when no AceDB database is loaded. The ruleset is stored separately (`source.ruleset`).

### Added
- `/ppui debug` prints the raw results of the name, realm and ruleset APIs on this client: `GetRealmName`, `GetNormalizedRealmName`, `UnitName`, `UnitNameUnmodified`, `UnitFullName`, `RegionalUniqueNamesEnabled`, the three `C_GameRules` rulesets, `IsHardcoreActive`, the surname separator and `WOW_PROJECT_ID`. It also prints the live and rebuilt AceDB character keys (with a match check), PathPack - UI's key, the 0.2.0 key and the display text. `/ppui status` gains a Character line.
- Data addons: `Data/KnownAddons.lua` tags content databases with `kind = "data"`: Questie, QuestieTrace, RestedXP Guides, AtlasLoot and its modules, AtlasBIStooltips, Gargul_ItemData and !BugGrabber. They start unticked and show a DATA tag with a tooltip. Choices you've stored are kept. From now on every tick and untick is stored, so a later change to an addon's default never overrides a choice you made.
- Each checklist row shows the addon's size at its last capture ("last 1.2 MB"), so the big ones stand out.

### Changed
- `PathPackUI_DB` schema 3. The 2 → 3 migration:
  - Moves the current character's per-character captures from 0.2.0's key (`Name-Unknown`) to the AceDB key.
  - Removes the `"Unknown"` realm placeholder from profile sources.
  - Fills `snapshot.lastBytes` from each addon's most recent capture.
  
  0.2.0's key was the same for every character with the same first name. So a profile is only moved when the character you're on matches its source's first name and class. Other characters' profiles are moved when those characters log in.
- Profile `source` gains `surname`, `fullName`, `ruleset` and `charKey`. `realm` is set only on clients that have realms.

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
