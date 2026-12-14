# Changelog: PathPack

All notable changes to PathPack (core) are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

## [0.7.2]

Bundles PathPack - Priest 0.9.0.

## [0.7.1]

WowUp polish: PathPack now installs and updates in WowUp as a WoW Forever addon, and is set up to show correctly in WowUp's search (WowUp Hub). No in-game changes.

### Fixed
- WowUp could skip the PathPack download on a WoW Forever install. The release listed the zip for every game version except WoW Forever, and WowUp looks for "forever". The release's `release.json` now lists the zip under WoW Forever only, and the zip is named `PathPack-v0.7.1-forever.zip`, which is the name WowUp looks for when it can't read `release.json`.

### Changed
- All four addons (PathPack, PathPack - Priest, PathPack - Gear, PathPack - UI) now ship a WoW Forever .toc (`PathPack_Forever.toc` and so on) next to the plain one, as Questie and other Forever addons do. WoW Forever loads it, and WowUp's search reads it to list PathPack under WoW Forever. Both files are identical; the release build fails if they ever differ. The other addons keep their versions: only this file was added.
- The GitHub page is now a player-facing landing page: what each addon does, how to install and update (WowUp or manual), getting started, and how to report bugs. Developer notes moved to `CONTRIBUTING.md`. It also has a Buy Me a Coffee link (shown on the repo and in WowUp) and a place for screenshots that WowUp shows. None of this is part of the addon download.

## [0.7.0]

### Added
- **What's New** window: after an update, PathPack shows once what changed in every PathPack addon you use.
  - Shown about 4 seconds after login, once loading has settled. In combat or during an encounter it waits until both are over.
  - Grouped by addon (PathPack first), newest version first, scrollable. Themed with the settings widget kit and Expressway, movable by its header, and Escape closes it. **Got it** closes it; **All versions** / **Latest only** switches between what's new and the full history.
  - Which notes you see: PathPack always; a class pack only on that class (PathPack - Priest only on priests); PathPack - UI and PathPack - Gear whenever they're loaded.
  - Tracked per character: every entry after the last version you saw, up to the installed one. An addon you've never seen notes for (a new install, or the first time with What's New) shows only its latest entry. Closing the window marks everything shown as seen, so `/reload` doesn't show it again.
  - `/pp changelog` (also `/pathpack changelog`, `whatsnew`, `news`) reopens it at any time. The footer says so.
  - Settings → General → What's New: **Show What's New after updates** (on by default; account-wide) and **Open What's New**. Turned off, new versions are marked seen without showing.
  - `/pathpack status` (What's New): whether the popup is on, shown or pending (and why, e.g. waiting for combat to end), and per addon the installed and last-seen versions, whether its notes are relevant here and why, and how many entries are new.
- Changelog data: each addon's `CHANGELOG.md` is the single source of truth. `scripts/build-changelogs.ps1` (or `scripts/build-changelogs.sh`) turns it into a generated `Changelog.lua`, listed in the addon's .toc.
- `PathPack:RegisterChangelog(addonName, entries [, opts])` (additive; `API_VERSION` stays 2): a PathPack addon registers its generated changelog data. `opts.title` is the heading; `opts.moduleId` limits the notes to characters where that module is available. Documented in `Features/WhatsNew.lua`.
- Feature registration gains `enabledLabel` and `enabledSub`, to give a feature's Enabled switch a clearer label.
- **About** page, the last entry in the settings sidebar (ABOUT › About), also `/pp about` (or `/pathpack about`; listed in `/pp help`):
  - PathPack and a one-line description, and "Built by Path · MeowNetStudios".
  - Installed PathPack addons with their versions (only loaded ones). An addon whose notes don't apply here (PathPack - Priest on other classes) is marked "(not used on this character)", using the What's New rules.
  - Links in read-only boxes: source code, bug reports and Buy Me a Coffee. WoW can't open links, so clicking a box selects the whole link for Ctrl+C, and typing can't change it.
  - License (GPL-3.0) and credits for the embedded libraries, with their authors and licenses (also recorded in `Libs/LICENSES.md`).
  - An **Open What's New** button.
- Feature registration gains `isAvailable`, `unavailableNote` and `statusTag` (additive; `API_VERSION` stays 2). A feature with `isAvailable` runs only while it returns true. It's re-checked on `SPELLS_CHANGED`, level-up and the learned-spell events, so it turns on without a `/reload`. Until then its entry is greyed in the settings tree with the note under it, its page says why (its switches still work and are saved), and `/pathpack status` shows "not running: <note>". Used by PathPack - Priest's Dark Sacrifice Guard.

### Changed
- The settings sidebar's RACE section no longer appears when no race feature applies. Dark Sacrifice Guard moved to CLASS › Priest (PathPack - Priest 0.7.2), so today it's always hidden. Race features are still supported.
- Docs and code comments use a made-up example character ("Name Surname · PvE ruleset") and repo-relative paths.

## [0.6.1]

### Fixed
- **Soulstone Watch** spammed Lua errors in combat: "attempt to compare local 'full' (a secret boolean value)". On WoW Forever the whole `UNIT_AURA` payload is secret in combat, `isFullUpdate` included, and the code compared it with `true` before checking whether it was secret. It now checks `IsSecret` first and treats a secret flag as unknown. The soulstone shows as unconfirmed, keeps counting on its own 600-second timer, and re-syncs on `PLAYER_REGEN_ENABLED` / `ENCOUNTER_END`, as intended.
- Audit for the same pattern (a value from an aura or a `UNIT_AURA` payload compared, even with `nil`, before the secret check):
  - Soulstone Watch: the `plain`, `getField` and `rawField` helpers, the payload list helper, the `updateInfo` check, the `UnitAura` fallback reader, the end-of-list test in the aura scan, and the `UNIT_AURA` unit argument. They all check for a secret first now. Secret tables (`issecrettable`) count as secret.
  - Group Buffs engine: the `UnitAura` fallback reader, the end-of-list and table test in the aura scan (a secret aura counts as unidentified), a secret `updateInfo` table in combat, and the event's unit argument (never used as a table key when secret).
- No behavior change when nothing is secret.

## [0.6.0]

### Added
- **Soulstone Watch** (General, all classes, on by default): know when a Soulstone is on you, who cast it, how long it has left, and how it ended.
  - Detection: the player's helpful auras are matched against Soulstone Resurrection by spell ID (20707, 20762, 20763, 20764, 20765: ranks 1 to 5), with the client's localized name of those IDs as a fallback. The caster comes from the aura's `sourceUnit` (name, class-colored). On WoW Forever the buff lasts 10 minutes, so the expiry is the last seen application + 600 seconds; the aura's own `expirationTime` is used when it's readable.
  - Icon: a small movable icon with the soulstone texture and an m:ss countdown below it. Hover it for the caster, time left and when it was applied. Its 2px ring turns the warning color (`buff.warn`) under the warning time. It's hidden when there's no soulstone. Scale 50% to 200%. Lock, Tooltips and Reset are on the Windows page ("Soulstone Watch"), and Lock and Reset position are also on the feature page.
  - Alerts are a themed toast next to the icon with an optional sound, never chat. Each has a switch: **Applied** ("Soulstone on you — from <Warlock>", and "Soulstone refreshed by <Warlock>" on a reapply), **Warning** ("Soulstone: 1:00 left" at the warning time), **Expired** ("Soulstone expired") and **Used / gone**. "Soulstone used — you were resurrected" means it went around your death and you came back without releasing. PathPack hooks `UseSoulstone` and `C_DeathInfo.UseSelfResurrectOption` where the client has them; without a hook, a revive in place with no resurrect request counts as used. Any other ending is "Soulstone gone", with the reason: removed early, you released your spirit, or you took another resurrection.
  - **Restricted aura data.** Aura reads are blocked in combat (aura guard) and during an encounter whose restriction state (`C_RestrictedActions`) is active, or any encounter when the client has no restriction API. The timer keeps counting on its own, and `UNIT_AURA` payloads are used where their fields are plain: a readable added Soulstone is an application, and a readable removal or refresh of its aura instance ID is seen. When the state can't be confirmed, a small **?** shows on the icon, and the tooltip reads "Unconfirmed - will re-sync after combat". `PLAYER_REGEN_ENABLED`, `ENCOUNTER_END` and `ADDON_RESTRICTION_STATE_CHANGED` (when the client has it) re-read the real aura and re-sync, catching a reapply that was missed or a consumption. If the timer reaches 0 while reads are blocked, the soulstone counts as expired; a re-sync that still finds one brings it back.
  - At login, the debug log records which case applies on this client: `issecretvalue`, `C_Secrets.ShouldAurasBeSecret()`, the combat and encounter restriction states, the restriction CVars, the spell IDs and names it found, and the self-res hooks. The first combat and the first encounter each log what was observed then, and so does each payload field the first time it's readable or secret.
  - Settings → General → Soulstone Watch: Enabled, the four alert switches, **Alert sound**, **Warning time** (0:15 to 3:00 in 15-second steps, default 1:00), **Icon scale**, **Lock icon**, **Test** and **Reset position**. **Test** shows a fake soulstone (with its applied, warning and expired alerts) a little above the warning time so you can position the icon; click it again to stop. Options are saved per character.
  - Survives `/reload`, including in combat: the timer and caster are saved to `PathPackCharDB.soulstone` and confirmed by the first aura read.
  - `/pathpack status` (Soulstone Watch): a **Soulstone** line (active or not, time left, caster, confirmed or unconfirmed), whether aura data is readable now, the restriction case, detection and scan counts, readable/secret payload fields, re-syncs, self-res hooks, the last alert, and the options.
- **Unified debug log**, in every build: one copyable log for PathPack and every PathPack addon. It replaces the dev-build-only dev log.
  - `/pathpack debug` (or `/pathpack log`, and the **Copy debug log** button in the settings footer, now in every build) opens it. `/pathpack debug <source>` opens it filtered.
  - The window uses the settings widget kit and Expressway. It's movable, resizable (size saved per character), scrollable, and Escape closes it. Its body is a read-only plain-text box, so Ctrl+A / Ctrl+C work. Buttons: **Select all**, **Clear** (only the selected source while filtered), and a **Source** menu (All / PathPack / PathPack - UI / any source that has logged).
  - Every copy starts with a header: PathPack and PathPack addon versions, `API_VERSION`, PathPack data versions, `WOW_PROJECT_ID`, client build, date and time, and the character display name ("Name Surname · PvE ruleset" on WoW Forever).
  - What it holds is what the dev log collected (every line PathPack prints, and every error caught by `SafeCall` with its stack) plus all debug and diagnosis lines.
  - It keeps the newest 2000 lines in memory only (never in SavedVariables). It's listed on the settings Windows page as "Debug log".
- Public API (additive; `API_VERSION` stays 2):
  - `PathPack:DebugLog(source, text)` appends lines under a source name.
  - `PathPack:OpenDebugLog([source])` opens the window, optionally filtered.
  - `PathPack:AddDebugLogHeader(source, fn)` adds a PathPack addon's lines (e.g. schema versions) to the copy header.

- **Window opacity slider** in the settings window's title bar, just left of the close button. It sets the **absolute background opacity** of the window and title-bar fills from 0% to 100% in 5% steps: 100% is fully solid and 0% is fully transparent, whatever alpha the theme preset's background has. The preset still sets the background color, and switching presets keeps the slider's value. Only the settings window is affected; other PathPack windows keep their preset background. Text, borders and widgets stay fully opaque, even at 0% (fully transparent background), so the window stays usable. Drag it, click it or use the mouse wheel on it. Hover it for "Window opacity" and the current value. Saved account-wide (`PathPackDB.settingsOpacity`, 0–100, default 100% = fully solid; out-of-range saved values are clamped) and applied whenever the window opens. `/pathpack status` (Interface) shows it.
- `PathPack:RegisterSettingsPage(key, { label, order, build })` (additive; `API_VERSION` stays 2): other PathPack addons can add a page under **Interface** in the settings window, built with the settings widget kit. `PathPack:OpenSettings(key)` opens it. Used by PathPack - UI for its **UI Profiles** page.
- Settings widget kit (`ns.SettingsKit`, as passed to `pageExtra` and `RegisterSettingsPage` builders): `createScrollArea(parent)` and `createSlider(parent, width, min, max, step, onChange)`.
- **TTL History: filter chips.** The legend is now a row of toggle chips: Quests, Kills, Exploration, Other, Rested bonus and a new **Dead time** chip.
  - Clicking a chip excludes that type, and clicking again includes it. An excluded chip is dimmed and struck through. The tooltip reads "Click to exclude/include …".
  - The filter applies to every row's Played and XP/h, the sparkline bars (excluded XP is left out of bar heights and colors), both Sources bars, both tooltips, and the summary strip, which shows a **FILTERED** tag.
  - While filtered, the summary's XP/hour is **XP / HOUR (FILTERED)**: included XP over included played time across this level and the 2 before it. TTL uses that rate, and the 5-level average uses filtered played time.
  - Excluding an XP type removes its XP and its attributed time. Rested bonus removes only that XP. Dead time removes only dead time, which shows active time.
  - The last of the four XP types can't be turned off ("At least one XP type must stay on.").
  - A **Reset** link appears while anything is off.
  - Saved account-wide in `PathPackDB.ttlHistory.exclude`.
- **TTL History: time attribution and dead time.** Each level's played time is split by XP type. A gap between two XP events goes to the type of the event that ends it. The whole gap counts as **dead time** if it lasts at least the threshold. So do time flagged AFK (`PLAYER_FLAGS_CHANGED`) and the time from the last XP to logout; a `/reload` within 60 seconds isn't a logout. The gap open at a level-up goes to the new level's first XP type (within 30 played seconds, else Other). The live level's current gap becomes dead time once it reaches the threshold. Gaps are stored by length in minutes, so changing the threshold re-sorts all recorded levels at once. The rule is documented in `Features/TTLHistory.lua` and the README.
- **TTL History: time-share bar.** A thin bar under each row's XP-share bar shows each type's share of played time, with dead time in a neutral gray. Hovering the Sources column shows XP, % of XP, time and % of time per type, the current gap, and time not attributed. Levels recorded before time tracking use an estimated breakdown (see the backfill entry).
- **TTL History: time backfill for older levels.** Levels recorded before time tracking no longer show "—" for time. Their breakdown is estimated from the level's XP timeline (the per-minute buckets, or the 45 bars of older levels).
  - Each slice with XP splits its own time by its XP per type. A run of empty slices is a gap that goes to the next slice's XP types, or to dead time when it's at least the threshold. The empty run after the last XP is dead time.
  - Gaps are stored by length, so the dead-time threshold slider re-sorts estimated levels too. Accuracy is about one slice (1 minute, or 1/45 of the level).
  - Estimated levels work like recorded ones for every chip, Played, XP/h, both Sources bars and the summary strip's averages. They show a small **est.** tag under Played, and the Sources tooltip says "Time breakdown estimated from the level's XP timeline (±1 slice)".
  - The level that was live when time tracking arrived gets an estimate for its time before that only; its recorded time is kept.
  - Computed once, the first time a level is shown after it closed, and saved in the record (`timeEst`, `estimated = true`). Recorded time data is never overwritten. Only a level with no XP timeline at all still shows "—".
  - `/pathpack status` (Time To Level) counts closed levels with exact, estimated and no time breakdown.
- Settings → General → Time To Level: a **Dead time threshold** slider (1–15 minutes, default 3, saved account-wide in `PathPackDB.ttlHistory.deadMinutes`).
- Theme token `xp.dead` (#5c5c5c, the same in every preset).
- `/pathpack status` (Time To Level): the live level's time per type (quests, kills, exploration, other, dead, open gap, not attributed, and AFK now), the window filter and the dead-time threshold.

### Changed
- The aura guard (`Buffs.AuraCall`) now tracks combat at all times, not only while the Group Buffs engine runs, so it also guards Soulstone Watch when Group Buffs is off. Its error diagnosis line reads "Aura guard: …" instead of "Group Buffs: …".
- `PathPackCharDB.ttlHistory` is version 2. Each record gets a `time` table, and the migration from version 1 runs on load. Levels closed before it keep no time data. The live level starts attributing time when tracking resumes, so its earlier time shows as "not attributed".
- `PathPack:Debug` and diagnosis lines no longer print to chat; they go to the debug log. Source: "PathPack" for the core and General features, "PathPack - <module>" for packs (e.g. "PathPack - Priest"). Chat gets at most one line per session: "PathPack: debug log updated — /pathpack debug".
- `/pathpack debug` opens the debug log instead of turning debug messages on or off. The old per-character `debug` flag in `PathPackCharDB` is ignored. `/pathpack status` shows the log's line count instead of "Debug messages: on/off".

### Removed
- `PathPack/Dev/DevLog.lua` and its `#@debug@` toc entry (replaced by `Core/DebugLog.lua`).

### Fixed
- **Settings window scrolling.** The left navigation list had outgrown the window: with a page added under Interface (UI Profiles), the last row overlapped the footer ("Copy debug log" in dev builds). The nav list now sits in its own scroll area between the header and the footer, and the content pane scrolls too. Every page, including pages added with `RegisterSettingsPage`, scrolls inside the pane when it's taller than the pane. Pages don't need any changes: each page's height is measured from what it shows. A slim scrollbar in the theme's colors appears only when something overflows. Use the mouse wheel or drag the scrollbar. Switching pages starts the new page at the top.
- `PathPack:OpenSettings(key)` (and so `/ppui`) scrolls the nav list so the selected page's row is visible.
- **TTL History level column** showed a box instead of the arrow ("58 ▯ 59"): Expressway has no U+2192 (→). The old width check couldn't catch it, because a missing glyph still has a width. The column now reads "58 › 59" (U+203A, which Expressway has), and the row tooltips say "Level 58 to 59". Every non-ASCII character PathPack and PathPack - UI draw (·, —, –, ›) was checked against Expressway's character map; → was the only one missing.

## [0.5.0]

### Added
- **TTL History window**: click the Time To Level box (a click without dragging; dragging still moves it) to open a 520 x 380 window with your leveling history. It's also on the settings Windows page (Show / Lock / Tooltips / Reset) and opens with **Open history** on the Time To Level page. Drag it by its header; Escape closes it. Plain frames only, so it works in combat.
  - Summary: level and progress with the current TTL, average played time per level over the last 5 completed levels, smoothed XP/hour.
  - One 38px row per level, newest first, with the live level on top ("● LIVE", faint accent edge). Partial records say "(partial)". Each row has the played time, the average XP/hour over the level, a 45-bar sparkline (height = XP in that slice of played time, color = its main source; slices still to play are faint stubs on the live row) and a stacked sources bar. Mouse wheel or the slim scrollbar scrolls the list.
  - Row tooltip: XP share per source with turn-ins and the biggest quest, kills and the main zone, the rested bonus, and **detected sessions** ("Grinding session: 42m in Tanaris, 18k XP/h", "Quest turn-in burst: 6 quests in 3m"). Bar tooltip: the slice's time and XP per source, and for quest-heavy slices the quests in it, the biggest one and the quest share. Both follow the window's Tooltips switch.
- **Leveling history recording** (`PathPackCharDB.ttlHistory`, one record per level, at most 70). XP is attributed to Quests (`QUEST_TURNED_IN`), Kills (`CHAT_MSG_COMBAT_XP_GAIN` with the client's `COMBATLOG_XPGAIN_*` formats, including the rested bonus and the zone), Exploration (`ERR_ZONE_EXPLORED_XP`) and Other (the real XP gained minus the rest, so the sources always add up). Format strings are turned into patterns, so any client language works. Quest XP isn't counted twice when its chat line also arrives. A kill or quest that dings is split between the two levels. Chat values are checked with `issecretvalue` first; secret ones are never parsed, and their XP counts as Other. Recording starts at your current level as a partial record. Records older than the newest 10 are compacted to 45 bars.
- Settings → General → Time To Level: a **LEVELING HISTORY** section with **Track level history** (saved per character, on by default; off stops recording and keeps the data), **Open history**, and **Clear history for this character** with an inline confirm strip.
- **Played-time clock**: PathPack calls `RequestTimePlayed()` once per UI session and hides that one chat printout by unregistering `TIME_PLAYED_MSG` from the chat frames until the answer arrives. No Blizzard code is replaced, so chat isn't tainted. A `/played` you type still prints.
- Theme tokens `xp.quests`, `xp.kills`, `xp.exploration`, `xp.other`, `xp.rested`, `danger` and `danger.soft` (the same in every preset).
- `RegisterFeature` accepts `pageExtra = fn(page, kit)` (core-internal, additive; `API_VERSION` stays 2): an extra section on a feature's settings page, built with the settings window's widget kit.
- `/pathpack status` (Time To Level): the played-time source and whether the chat printout was suppressed, the saved rate state, the current record (level, played so far, XP per source), the record count, attribution counters per source, unattributed XP, secret chat values seen, and an estimate of the saved data size.

### Changed
- **Time To Level keeps its rate.** The XP/hour average now runs on played time and is saved on logout, `/reload`, every minute and when the feature is switched off, then restored. `/reload` and logging out no longer reset the estimate, and offline time doesn't count, so it pauses instead of fading. It starts over only when the saved state is from more than 1 level away or older than 7 days. Level-ups keep the rate, as before.
- The Time To Level tooltip says "Click: leveling history".

## [0.4.1]

### Fixed
- **No aura API calls at all in combat.** 0.4.0 still called `C_UnitAuras.GetAuraApplicationDisplayCount` once in combat for Inner Fire's charge count, which errored on Forever ("Auras cannot be accessed when secret while tainted by 'PathPack'"). Every aura API call now goes through one guard, `Buffs.AuraCall`, which checks `Buffs:CanReadAuras()` first. That's false from `PLAYER_REGEN_DISABLED` until `PLAYER_REGEN_ENABLED`, during combat lockdown, and for 10 seconds after any aura API error. A blocked call is never attempted. Calls routed through it: `GetAuraDataByIndex`, `GetBuffDataByIndex` and `UnitAura` (the aura scan), `GetAuraDuration` and `GetAuraApplicationDisplayCount`. The timer grid's duration-object rendering checks the same guard.
- In combat, charge buffs (Inner Fire) show the last known count with the "estimated" marker straight away, without trying the blocked call first.

### Changed
- **Quieter combat logging**: the "no aura reads" presence summary is logged once per session (on the first combat), not on every fight. The "UNIT_AURA … is secret in combat" lines stay once per session.
- `/pathpack status` (Group Buffs engine) now shows the aura guard (allowed or blocked right now, with calls, blocked calls and errors per API) and a combat counter: combats seen, combats on snapshot-only (`removedAuraInstanceIDs` never readable) and combats with readable removals.

## [0.4.0]

### Added
- **New settings window** (replaces the old checkbox list): 640 x 440, drag it by its header, Escape closes it, and the position is saved per character (the old position is carried over).
  - Header: a round "PP" mark, the title, the version from the .toc, and a close button.
  - Left navigation with four sections, built from what this character actually has:
    - **General**: Time To Level, Group Buffs, Minimap Button
    - **Race**: Undead → Dark Sacrifice Guard (only for races a feature applies to)
    - **Class**: Priest → Fortitude, Divine Spirit, Shadow Protection, Inner Fire, Fear Ward. Packs for other classes appear greyed as "Not available on this character".
    - **Interface**: Appearance, Windows
  - Feature pages: name, description, an **Enabled** switch, and the feature's own options. Group Buffs has "Show timer grid", "Fade out-of-range players" and a click/shift-click hint. Minimap Button has "Lock to minimap ring".
  - Flat switches built from textures (real buttons; click the row or the switch).
  - Footer: **Reset positions** (every window) and, in dev builds only, **Copy debug log**.
  - The Blizzard **Options > AddOns > PathPack** page and its "Open PathPack settings" button are still there.
- **Theme presets** (Interface → Appearance): **Dark** (default), **Alliance**, **Horde**, **Light** and **Class** (accent = your class color). Each card shows a small preview. Clicking a card re-skins every open PathPack window right away. The choice is saved account-wide and survives `/reload`. Status colors (`buff.*`) are the same in every preset.
  - New theme tokens: `panel.head`, `accent`, `accent.soft`, `accent.on`, `field`, `field.border`, `switch.off`, `row.line`. `panel.background`, `panel.border`, `text.primary` and `text.secondary` now come from the preset.
  - `PathPack.Theme:GetPresets()`, `GetPreset()`, `SetPreset(id)`, `GetPresetTokens(id)`, `GetFontSource()`. `Theme:Set`/`Apply` overrides still win over the preset, and `Theme:Reset()` drops them.
- **Expressway font**: `font.primary` is LibSharedMedia's "Expressway" (registered by ElvUI) when it's available, otherwise the game font. No font file is bundled. If ElvUI registers it after PathPack loads, PathPack switches to it at once (`LibSharedMedia_Registered`).
- **Windows page** (Interface → Windows): one row per PathPack window (Settings, Time To Level, Group Buffs menu, Group Buffs timers, and Debug log in dev builds), each with **Show**, **Lock** (a locked window can't be dragged), **Tooltips** and **Reset** (position).
  - The Tooltips switch is the only tooltip setting. Every window checks its own switch before showing a hover tooltip. The minimap button follows the Settings window's switch.
- **Minimap button**: a round "PP" button tinted with the theme's accent (LibDataBroker-1.1 + LibDBIcon-1.0). Click it to open or close the settings; drag it around the minimap. The Minimap Button page has **Enabled** (show/hide) and **Lock to minimap ring**. Its position, lock and hidden state are saved account-wide. If the client has an addon compartment, PathPack is added there too.
- **Per-buff switches**: each buff a class pack registers is listed under Class → its class with an on/off switch ("Include … in the Group Buffs menu and timer grid", on by default). A buff that's switched off disappears from the menu and the timer grid.
- `RegisterFeature` accepts optional settings-tree metadata (additive, `API_VERSION` stays 2): `category` (`"general"`, `"race"`, `"class"`; the default is `"class"` in a class module and `"general"` otherwise), `group`, `races`, `navName`, `parent`, `optionLabel`, `optionSub`, `options`, `info` and `storage = "account"`. New helpers: `PathPack:GetFeatureOption` and `SetFeatureOption`. `RegisterBuffs` definitions accept `shortName` (the label in the tree).
- `PathPack.Panel`: `Panel:Describe(key, info)` (Windows page entry), `panel:SetDragHandle(frame)`, `panel:TooltipsEnabled()`, `Panel:IsLocked`/`SetLocked`, `Panel:TooltipsEnabled`/`SetTooltipsEnabled`, `Panel:ResetPosition`/`ResetAllPositions`.
- New account-wide SavedVariables `PathPackDB` (theme and minimap button). Window positions stay per character. Feature options are saved per character in `PathPackCharDB.options`.
- Embedded libraries in `PathPack/Libs` (loaded by `Libs/Libs.xml` before Core): LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0 and LibSharedMedia-3.0. See `Libs/LICENSES.md`.
- `/pathpack status`: the active theme preset, the font source (Expressway via LibSharedMedia or the fallback), the minimap button state, every window's shown/locked/tooltips/position state, and each feature's category and group.

### Changed
- **Group Buffs** is one entry now. "Group Buffs: Menu" became **Group Buffs** (Enabled), and "Group Buffs: Timers" became its **Show timer grid** switch. The saved settings carry over (same feature IDs). The timer grid now only runs while Group Buffs is enabled.
- Out-of-range fading in the buff menu can be turned off ("Fade out-of-range players", on by default).
- Theme changes (presets, the late Expressway switch) re-skin every PathPack window, the dev log included. In combat, the buff menu only recolors and re-fonts; its size and anchors still change only after `PLAYER_REGEN_ENABLED`.

### Fixed
- **No `GetAuraDuration` error in combat.** On Forever, `C_UnitAuras.GetAuraDuration` errors in combat ("Auras cannot be accessed when secret while tainted"). Group Buffs now skips it entirely from `PLAYER_REGEN_DISABLED` until `PLAYER_REGEN_ENABLED` (and during combat lockdown), like the other aura reads. The timer grid's widget path (duration objects) is only used out of combat; in combat the cells count down from snapshots. Status counts how many calls were skipped.

## [0.3.3]

### Fixed
- **No aura reads in combat.** On Forever, addon code can't read auras in combat at all: `GetAuraDataByIndex` errors with "Auras cannot be accessed when secret while tainted by 'PathPack'". From `PLAYER_REGEN_DISABLED` (and for 10 seconds after any aura read error) until `PLAYER_REGEN_ENABLED`, PathPack calls no aura-reading API (`GetAuraDataByIndex`, `GetAuraDataBySpellName`, `GetAuraDataByAuraInstanceID`), so there are no errors or spam. Leaving combat rescans everyone at once, and again half a second later in case lockdown lasts a little longer.
- **False "gone" in combat.** 0.3.2 could gray out buffs that were still up: a lookup returned nothing because access was blocked, and that was read as "removed". Lookups are no longer used for presence at all. In combat a buff turns gray only when:
  - a plain (non-secret) ID in the `UNIT_AURA` event's `removedAuraInstanceIDs` equals the aura instance ID saved in its snapshot, or
  - its snapshot counts down to 0.
- **Spell-name lookup removed.** `C_UnitAuras.GetAuraDataBySpellName` found nothing on Forever even out of combat, with every buff up (8 tries, 0 found). It's no longer called anywhere. Status lists it as "not used".

### Changed
- In combat, the timers come from the snapshots and the `UNIT_AURA` payload (`updateInfo`). Every value is checked with `issecretvalue`, and secrets are never compared.
  - `removedAuraInstanceIDs`: a matching snapshot ID turns the cell gray and drops the snapshot.
  - `addedAuras`: an aura whose spell ID or name is readable and matches a buff shows as present. Its time is used if readable; otherwise it shows "?" and its instance ID is kept so a later removal is still seen. Auras that can't be tied to a buff are ignored until combat ends.
  - `updatedAuraInstanceIDs`: a matching snapshot ID on a time buff means it was refreshed, so the cell shows present with "?" time. Charge buffs keep their estimate.
  - If `removedAuraInstanceIDs` is secret, that's logged once and the timers use snapshots only (gray at 0).
- `GetAuraDuration` and `GetAuraApplicationDisplayCount` are only called with the plain instance IDs saved before combat. If either errors in combat, it isn't called again in combat, and the reason is logged once.
- Each combat logs (once) which presence logic is in use.
- `/pathpack status`: whether aura access is blocked right now, which `UNIT_AURA` payload fields were readable, secret or absent in combat, how many removals, adds and refreshes were matched, and the presence logic.

### Added
- **Shift-click to recast** in the buff menu. A plain left-click on a buff icon casts only when that buff is missing. Shift+left-click always casts it, even if it's active.
  - Secure modifier attributes: `shift-type1`/`shift-spell1`/`shift-unit1` are always set (rank-selected) for players who can be cast on. The plain `type1`/`spell1`/`unit1` are set only while the buff is missing.
  - Attributes still change only out of combat. In combat, the plain click keeps its last state and shift-click always works.
  - A name: a plain click casts the first missing buff; a shift-click casts the first buff in column order.
  - Active icons get a subtle hover highlight while Shift is held (`MODIFIER_STATE_CHANGED`).
  - Icon and name tooltips describe both actions, and the footer reads "Click: cast if missing · Shift-click: recast".
- **Dev log (dev builds only)**: the "Copy all" button is now "Select all". WoW can't write to the clipboard, so it focuses the text box, highlights everything (again one frame later, so the click can't steal focus) and shows "Now press Ctrl+C". It also reloads the text first, so lines logged since the window opened (for example `/pathpack status` output) are included. Before, they only appeared after reopening. The footer counts the lines logged since the last refresh.

## [0.3.2]

### Fixed
- **Group Buffs timers kept no time in combat.** When aura timings came back secret, the cells had nothing to count down from. The engine now keeps an in-memory snapshot per player and buff each time the timing is readable: expiration time, duration, the spell and aura instance that satisfied it, and when it was taken. While timings are secret, the timers count down from that snapshot, colored by the same thresholds. These cells are marked "estimated" with dimmed text and a small corner dot (new theme token `buff.estimated`). A snapshot that reaches 0 shows gray, never a negative time. Leaving combat rescans everything at once, and the real values replace every snapshot. Snapshots are dropped when a player leaves the roster, and they reset on reload.
- **Presence checks in combat.** Two lookups can tell whether a buff is still there: by the aura's instance ID (`C_UnitAuras.GetAuraDataByAuraInstanceID`, using the ID saved in the snapshot) and by spell name (`GetAuraDataBySpellName`). Each lookup is only trusted after it has been verified this session against a buff a readable scan also found. A buff confirmed gone turns gray right away and its snapshot is dropped. A buff that's confirmed present but has no valid snapshot shows a neutral "?" with a green edge, not "missing". With no verified lookup, the snapshot is used alone, and status says so.
- A failed aura read no longer makes every buff on that player look missing; they show as unknown.
- The aura instance ID is no longer compared when it may be secret.

### Added
- **Charge display**: buff definitions can set `display = "charges"`. This is an optional `RegisterBuffs` field; `API_VERSION` stays at 2.
  - The cell shows the charge count from the aura's `applications` field (falling back to `charges`).
  - It's colored by charges left / max charges, with the same tokens and thresholds; 1 of 20 charges is critical. Max is the highest count seen since the buff was last applied. A new aura instance, a higher count or a later expiration counts as a new application, and `maxCharges` is used when it's readable. While max is unknown, the color is neutral.
  - Time left is still tracked (with snapshots) and shown in the tooltip, and the cell goes gray when it runs out.
  - In combat, a secret count goes straight to `FontString:SetText` through `C_UnitAuras.GetAuraApplicationDisplayCount` (the way ElvUI shows secret stack counts), or as the raw secret value, so the number stays live. The color stays the last known one, marked estimated. If `SetText` rejects the secret, the last known count is shown, estimated. Which of these happened is logged once and shown in status.
- Timer cells have a hover tooltip (buff, player, charges and/or time left, estimated or not). It doesn't block dragging the window.
- The widget path is checked and its result logged once per session (debug lines, and `/pathpack log` in dev builds). The check covers whether `GetAuraDuration` exists, returns nil or fails, whether the client actually set the curve-driven text, and whether the Cooldown fallback can show anything (it needs the `countdownForCooldowns` CVar). When the widget path works, it's preferred over the snapshot. When it doesn't, the snapshot is the combat source.
- `/pathpack status`:
  - Engine: the source per buff ("live", "snapshot (estimated)", "widget", "unknown"), the in-combat presence check and its counts, the snapshot count, the `GetAuraDuration` call results, and the outcome for each case where timing was secret.
  - Timers: the source per buff in the last redraw, the widget path's state and reason, and the Cooldown countdown CVar.

## [0.3.1]

### Fixed
- `/pp buffs` failed with "FontString:SetText(): Font not set". The buff menu's title, close "x" and hint text were created without a font template and given text before `applyTheme()` set their font. Every FontString now gets its font right after it's created.

### Added
- `PathPack.Theme:ApplyFont(fontString, token, sizeDelta)` applies a font token. If the token is missing or `SetFont` fails, it falls back to `GameFontHighlightSmall`, then `GameFontNormal`, then `GameFontHighlight`, so a FontString is never left without a font. `PathPack.Theme:EnsureFont(fontString [, fontObject])` keeps a template font and only fills in a missing one. Every FontString in PathPack goes through one of them; the settings window keeps its Blizzard template fonts. `PathPack.Panel.ApplyFont` now calls `Theme:ApplyFont`.
- `PathPack.SafeCall(fn, ...)` and `PathPack.Protect(fn)` are now public. Errors still go to the default error handler, so popups and BugSack keep working. `API_VERSION` stays at 2.
- **Dev log (dev builds only, never shipped)**: `/pathpack log` (or `/pp log`) and a "Copy debug log" button in the settings window open a copy window. It holds everything PathPack printed since the last reload (timestamped, color codes stripped, last 2000 lines) and the Lua errors caught in PathPack's handlers, with stacks. A header lists versions, client interface, character, relevant addons and combat/instance state. The text is pre-selected for Ctrl+C. The window has "Copy all", "Clear" and close buttons, and Escape closes it. It lives in `Dev/DevLog.lua` and is stripped by the packager's `@debug@` markers.

### Changed
- All PathPack chat output, including `/pathpack status` and help lines, now goes through the core's output function. In release builds this still just prints.
- PathPack's own event handlers, slash commands and timers run through `ns.SafeCall`, so errors can be logged. Errors still reach the default error handler, and nothing else changes.

## [0.3.0]

### Added
- **Group buff engine** (class-agnostic, `Core/Buffs.lua`). Class packs only describe their buffs with the new `PathPack:RegisterBuffs(moduleId, definitions)`. A definition is active when you know at least one rank of its single-target spell.
  - Roster: Self first, then Party (party1-4) in a party, or Raid groups 1-8 in a raid, with your own group first. Rebuilt on `GROUP_ROSTER_UPDATE`, `PLAYER_ENTERING_WORLD` and `UNIT_NAME_UPDATE`. Offline and dead players are greyed out and can't be cast on.
  - Aura scanning on `UNIT_AURA` matches every rank of the single and group versions by spell ID and by name, so a Prayer of Fortitude from another priest counts.
  - Every aura field is checked for secret values. Secret fields are counted per situation (in or out of combat, instance or open world) and shown in `/pathpack status`. A buff that can't be identified because the aura data is secret is shown as "unknown", never as missing. `C_UnitAuras.GetAuraDataBySpellName` can still prove it's present.
  - Rank selection: casts the highest rank the target can receive (target level >= rank level - 10). Rank levels come from the client (`GetSpellLevelLearned`) or a verified table in the class pack. A buff with neither always casts its highest rank, and status says so.
- **Group Buffs: Menu** (General, on by default): `/pathpack buffs` (or `/pp buffs`) opens a themed window with a row per player and an icon per buff. A full-color icon means the buff is missing: click it to cast. A dimmed, gray icon means it's present, and a "?" icon means unknown. Click a name to cast that player's first missing buff. Out-of-range players are faded. Close it with Escape or the x button.
  - It uses `SecureActionButtonTemplate` buttons. During combat, the layout and click targets are frozen, changes are queued until combat ends, and a small "Updates after combat" note appears. The icons still update in combat. Opening, closing and moving the window wait until combat ends.
- **Group Buffs: Timers** (General, on by default): a small draggable window with time left per player and buff ("24m", "45s"). Cells are green above 25% left, yellow from 5% to 25%, red below 5%, gray when missing, and neutral ("?") when unknown. It redraws once per second. If the timing is secret, the client's duration object is rendered through curves (color and text). A Cooldown frame countdown is the fallback.
- **`PathPack.Panel`** (`Core/Panel.lua`): a shared movable panel with a theme-token background and border, left-drag to move, clamped to the screen, and a per-character saved position. The Time To Level window now uses it, with the same behavior and the same saved position.
- Theme tokens `buff.good`, `buff.warn`, `buff.critical`, `buff.missing` and `buff.unknown`.
- `/pathpack status` has a "Group Buffs (engine)" section with the active definitions and the spells and ranks they resolved to, the rank-selection method, roster counts, aura fields that came back secret and in what situation, and buff state counts. The menu's status lists the updates queued for after combat.

### Changed
- `API_VERSION` is now 2 (adds `RegisterBuffs` and `Panel`). Nothing was removed, so packs that require 1 keep working.

## [0.2.0]

### Added
- **General module**: PathPack registers its own class-agnostic module, "General". Its features live in `PathPack/Features/`, one file per feature. The settings window shows the General section above the class sections.
- **Time To Level** (General, on by default): a small window showing "TTL: 1h 23m".
  - Drag it with the left mouse button; it stays on screen and its position is saved per character.
  - Hover it for smoothed XP/hour, XP remaining, % of level and rested XP.
  - Hidden at max level, when XP gain is turned off, and when the feature is disabled.
  - The rate is a time-weighted moving average with a 10 minute half-life. It is session-only and resets on login or reload.
  - The text is redrawn every 5 seconds and counts down smoothly between XP gains. It shows "--" until there are 2 XP gains and 60 seconds of tracking.
  - Level-ups add the old level's leftover XP, so no XP is lost or counted as negative.
  - Every XP read is checked for secret values. A secret read shows "--" and is reported in `/pathpack status`.
- **Theme tokens**: `PathPack.Theme:Get(token)` returns colors as r, g, b, a and fonts as file, size, flags. The defaults are `panel.background`, `panel.border`, `text.primary`, `text.secondary` and `font.primary`. `Theme:Set`, `Theme:Apply` and `Theme:Reset` override them, and `Theme:OnChanged` lets windows re-apply a new theme. The Time To Level window reads every color and font from these tokens.
- Saved variables: `PathPackCharDB.frames[key]` stores the positions of feature windows.

The API change is additive, so `API_VERSION` stays at 1.

## [0.1.3]

### Changed
- Version bump to match PathPack - Priest 0.1.3. There are no functional changes to the core; the API is unchanged and `API_VERSION` stays at 1.

## [0.1.2]

### Changed
- Version bump to match PathPack - Priest 0.1.2. There are no functional changes to the core; the API is unchanged and `API_VERSION` stays at 1.

## [0.1.1]

### Added
- `/pathpack status`: lists every loaded module and feature (enabled/disabled, running or not), followed by any details the feature provides. Features opt in with a new optional `GetStatus` field on `RegisterFeature`. This is not a breaking change, and `API_VERSION` stays at 1.

### Fixed
- Chat lines from `Print` and `Debug` during login are now held until chat is ready, about 1 second after `PLAYER_ENTERING_WORLD`. Before this, they could be lost.
- Debug messages now follow an explicit rule: on by default for 0.x and dev builds, off from 1.0. A choice saved with `/pathpack debug` still wins.

## [0.1.0]

### Added
- Public API on the global `PathPack` table (`API_VERSION = 1`): `RegisterModule`, `RegisterFeature`, `IsFeatureEnabled`, `SetFeatureEnabled`, `IsModuleAvailable`, `OpenSettings`, `Print`, `Debug`, `IsSecret`, `SafeRegisterEvent`.
- Feature registry with live enable/disable (no `/reload` needed) and per-character saved state (`PathPackCharDB`).
- Class-restricted modules: features stay off on other classes, and their section shows as "Not available on this character".
- Pop-out settings window (movable, remembers its position, closes with Escape) generated from the registry.
- Category in the Blizzard Settings > AddOns panel with a button that opens the pop-out.
- Slash commands: `/pathpack`, `/pathpack reload`, `/pathpack debug`, `/pathpack help`. `/pp` and `/rl` are registered only if no other addon already uses them.
