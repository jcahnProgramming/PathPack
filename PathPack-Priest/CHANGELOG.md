# Changelog: PathPack - Priest

All notable changes to PathPack - Priest are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

## [0.7.1]

### Changed
- **Prayer of Mending Tracker**: the spell IDs confirmed on WoW Forever are built in: cast 401859, 1240826, 1240827, and buff 401877, 1240848. The runtime spellbook and name discovery stays as a fallback for other ranks and clients.
- In-combat jump tracking (tier 3) is off on WoW Forever. The whole `UNIT_AURA` payload is secret in combat there: ~3,000 events in a dungeon run, none readable. The first combat `UNIT_AURA` with a secret `updateInfo` or `addedAuras` turns it off for the session. After that, combat aura events return immediately instead of being processed one by one. `/pathpack status` says "Tier 3 (combat UNIT_AURA payload): not supported on this client (combat aura payload is secret)".
- In combat the tracker stays on the cast timer ("~", gray "unconfirmed" after 30 seconds). Out of combat, the aura scan is unchanged: it shows the real holder, time and charges after jumps.

### Fixed
- Secret values were sometimes compared before being checked. The checks affected: a secret target name from `UNIT_SPELLCAST_SENT`, a secret spell ID from `UNIT_SPELLCAST_SUCCEEDED`, secret charges, the payload and aura-field helpers, and the end-of-list test in the aura scan. Each now checks for a secret first. A secret target name only ever goes to `FontString:SetText`: never to the class-color lookup, a name lookup, a comparison or a string operation.

## [0.7.0]

### Added
- **Prayer of Mending Tracker** (on by default; settings: **Class → Priest → PoM Tracker**). A small movable frame shows who has your Prayer of Mending: the icon, the holder's name (class-colored), a countdown bar with seconds left on the current jump, and the charges left ("3/5"). It only runs while you know Prayer of Mending (the 31-point Holy talent). Learning or unlearning it (talents, respec) turns it on or off without a `/reload`.
  - **Every rank**: the cast and buff spell IDs are built at load from the spellbook (by the spell's localized name) plus known PoM IDs from other clients. Buff IDs seen on a real aura are added too.
  - **Cast tracking** (always on, works in combat): your own cast (`UNIT_SPELLCAST_SENT` for the target, `UNIT_SPELLCAST_SUCCEEDED` for the spell) starts a 30-second countdown on PathPack's own clock. A new cast replaces the old PoM. A secret target name is still shown (the game draws it) but never compared.
  - **Aura reconciliation** (whenever aura data is readable: out of combat, outside encounters): you and your party or raid are scanned for your PoM buff. The real holder, time left and charges replace the cast estimate. A PoM put on the tank before the pull is shown exactly, jumps included. Rescans run after combat, after encounters, on roster changes, on `UNIT_AURA` out of combat, and right after a cast.
  - **In-combat jumps** (best effort): aura APIs can't be called in combat on Forever, so the tracker reads the `UNIT_AURA` event payload instead. If the game gives a readable PoM from you landing on a group member, the tracker follows the jump and restarts the 30-second clock. A secret charge count is shown through the game without being read. Whether this works on your client is detected during play and shown in `/pathpack status`.
  - **Display states**: confirmed (normal), estimated (in combat on PathPack's own clock: dimmer, with "~" before the seconds), unconfirmed (the clock ran out in combat without confirmation: gray "PoM: last on <name>" + "unconfirmed" until your next cast or the rescan after combat), hidden (nothing out).
  - **Options**: Always show frame (off), Show charges (on), Lock frame (on), and a Scale slider (50–200%) plus a Reset position button on the feature's page. The frame shows while unlocked, so it can be placed. It's also listed on the **Windows** page.
  - A `/reload` mid-chain keeps the PoM (estimated until the next aura read).
  - `/pathpack status` shows the PoM line, which tracking tier is active now (1 cast timer, 2 aura scan, 3 combat payload), whether tier 3 was detected as supported, payload counters, the resolved spell IDs and the known check.
- Needs PathPack 0.4.0 or newer (feature options). Older cores print a message and skip only this feature. The scale slider needs PathPack 0.5.0.

### Changed
- Saved settings are additive: the new options get their defaults, and nothing existing changes. The tracker's options are saved per character under `PathPackCharDB.options.Priest.pomTracker`, and its frame position and lock under `PathPackCharDB.frames.priestPomTracker`.

## [0.6.0]

### Changed
- Version bump to match PathPack 0.6.0, which adds Soulstone Watch, the unified debug log and the TTL History filters. No functional changes in this pack.

## [0.5.0]

### Changed
- Version bump to match PathPack 0.5.0, which adds the TTL History window and keeps the Time To Level estimate across sessions. No functional changes in this pack.

## [0.4.1]

### Changed
- Version bump to match PathPack 0.4.1, which stops the last aura call in combat (Inner Fire's charge count) and logs the combat summary only once per session. No functional changes in this pack.

## [0.4.0]

### Changed
- **Dark Sacrifice Guard** is listed under **Race → Undead** in the new PathPack 0.4.0 settings window, since it's an Undead racial. It's still part of this pack and still priest-only, and its saved on/off state is kept. New description: "Grays out Dark Sacrifice when casting it would kill you. Visual only; it can't block the cast."
- The five Priest buffs (Fortitude, Divine Spirit, Shadow Protection, Inner Fire, Fear Ward) each get an on/off switch under **Class → Priest**. A switched-off buff disappears from the Group Buffs menu and timer grid. Each definition has a `shortName` for its label in the tree.
- Works with older PathPack cores too: they ignore the new fields.

## [0.3.3]

### Changed
- Version bump to match PathPack 0.3.3, which stops aura reads in combat and fixes buffs being falsely grayed out mid-fight. It also adds shift-click recasting in the buff menu. There are no functional changes in this pack.

## [0.3.2]

### Changed
- **Inner Fire** now uses `display = "charges"`: its timer cell shows the charges left, colored by charges left / max, and the time left is in the cell's tooltip. Requires PathPack 0.3.2; older cores show time as before.
- PathPack 0.3.2 also keeps the Priest buff timers counting in combat (estimated from the last real value).

## [0.3.1]

### Changed
- Dark Sacrifice Guard's event handler and timers run through PathPack's protected call when the core provides it (PathPack 0.3.1+). Errors are captured by the dev log in dev builds and still reach the default error handler. Behavior is unchanged.
- The "PathPack is too old" warning goes through PathPack's output when possible, so the dev log (dev builds only) captures it.

## [0.3.0]

### Added
- **Group buffs**: registers the Priest buffs with the PathPack buff engine (needs PathPack API 2; prints a clear message and skips only the buffs on an older core). They appear in the PathPack buff menu (`/pathpack buffs`) and timer window:
  - Power Word: Fortitude (Prayer of Fortitude counts as present), with rank selection by target level
  - Divine Spirit (talent; Prayer of Spirit counts)
  - Shadow Protection (Prayer of Shadow Protection counts), with rank selection by target level
  - Inner Fire (Self row only)
  - Fear Ward (only if you know it)
  - Only buffs you know are shown. Spell IDs come from ElvUI's Forever aura lists and RXPGuides' Forever trainer data. Rank levels for Fortitude and Shadow Protection come from the RXPGuides trainer data.

### Changed
- Dark Sacrifice Guard is unchanged. It still needs only PathPack API 1.

## [0.2.0]

### Changed
- Version bump to match PathPack 0.2.0. There are no functional changes; Dark Sacrifice Guard is unchanged.

## [0.1.3]

### Added
- **Dark Sacrifice Guard** now works on ElvUI action bars, and on Bartender4 (untested). It uses LibActionButton-1.0: ElvUI's embedded `LibActionButton-1.0-ElvUI` and the standard `LibActionButton-1.0`. The library's buttons are read through its own API (`GetSpellId`, `GetAction`). The guard refreshes on the `OnButtonCreated`, `OnButtonUpdate`, `OnButtonContentsChanged` and `OnButtonState` callbacks.
- `/pathpack status` shows "Button sources", with each source's state and button counts, and names every button holding the spell along with its source.

### Changed
- Finding buttons now goes through pluggable button sources: Blizzard and LibActionButton so far. The 0.1.2 overlay design is unchanged and doesn't depend on the source.
- The gray copy now follows the icon's texcoords, draw layer and mask textures on every refresh. ElvUI's icon cropping and Masque skins are matched, and the copy stays just above the icon.
- Hidden Blizzard buttons (for example, when ElvUI replaces the default bars) get no overlay and aren't counted. A Blizzard button that's shown again later is picked up.
- Bar addons that load after PathPack - Priest are detected on `ADDON_LOADED` and at login.
- The guard also refreshes on stance and vehicle bar changes (`UPDATE_SHAPESHIFT_FORM`, `UPDATE_VEHICLE_ACTIONBAR`, `UPDATE_OVERRIDE_ACTIONBAR`).

## [0.1.2]

### Fixed
- **Dark Sacrifice Guard** never grayed out the button on WoW Forever. On Forever, the player's own health is always a secret value to addons, so the guard always stopped with "health is secret here". The addon no longer reads health at all. An invisible status bar per button gets `SetMinMaxValues(drain, drain + 1)` and `SetValue(UnitHealth("player"))`, and the secret value is passed straight to the client. A desaturated copy of the icon is anchored to the bar's fill, so the client decides whether it shows.

### Changed
- The gray-out now works in combat and in restricted content too. The feature tooltip no longer says "Open world only".
- The gray copy sits on the button, one layer above the icon. The hotkey, charge count, cooldown swipe, border and highlight stay visible. Icon masks (Masque, round skins) are copied onto it.
- Overlays are only created out of combat. A button that needs one during combat gets it when combat ends.
- `/pathpack status` reports "Current HP: secret (compared by the client)" and "Overlay method: statusbar" with the number of overlays shown and icon masks copied. "Health secret" and "State: safe/unsafe" are gone. "State: active" now means the feature is running, the spell is known and a flat drain was parsed.

### Removed
- The old icon desaturation path (`SetDesaturated` on the button's own icon) and its hooks on `UpdateUsable` and `UpdateCooldown`.

## [0.1.1]

### Fixed
- **Dark Sacrifice Guard** never activated on some Undead priests. The "is the spell known" check stopped at the first API it found (`C_SpellBook.IsSpellKnown`), and that API can return false for the racial. The guard no longer depends on that check: it runs whenever the spell is resolved, and every known-check API is tried for diagnostics (`IsPlayerSpell`, `IsSpellKnownOrOverridesKnown`, `IsSpellKnown`, and the `C_SpellBook` versions).
- The spell is now looked up by its WoW Forever spell ID (1277326) first, with the English name as a fallback. This makes the guard work on non-English clients.
- The one-time debug line (spell ID, tooltip text, parsed drain) now always prints after login, even when the spell isn't on an action bar or the tooltip data loads late.

### Added
- Dark Sacrifice Guard details in `/pathpack status`: spell resolved, spell known (and which API answered), raw tooltip, parsed drain, current HP, whether health is secret, how many buttons hold the spell, and the current state (safe / unsafe / inactive).

## [0.1.0]

### Added
- **Dark Sacrifice Guard** (on by default): grays out Dark Sacrifice on the default Blizzard action bars while your current health is at or below the spell's total health drain. The drain is read from the spell's tooltip, so every rank works. Visual only; open world only.
- Requires PathPack API version 1 or newer. Prints a clear message and stays inactive if PathPack is missing or too old.
