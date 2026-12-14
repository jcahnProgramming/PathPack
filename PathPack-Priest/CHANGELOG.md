# Changelog: PathPack - Priest

All notable changes to PathPack - Priest are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

## [0.9.0]

New: Shadow Word: Death Guard. Shadow Word: Death hurts you if the target survives, and that backlash can kill you. The guard grays out the spell on your action bars while it could.

### Added
- **Shadow Word: Death Guard** (on by default; settings: Class > Priest, right after Dark Sacrifice Guard). Every action button holding Shadow Word: Death (any rank, directly or through a macro) is grayed out while the backlash could kill you. It returns to normal as soon as you're healed above that.
  - On WoW Forever the backlash is 30% of your maximum health, whatever the hit did. Crits and spell power don't change it. The guard reads this from the spell's tooltip, so a future change to the spell is picked up.
  - Worst case: it assumes the full backlash lands with no shield to soak it, so it can gray out when you'd actually survive (the target dies first, or Power Word: Shield absorbs the hit). An info line on its settings page says so.
  - Works in combat. Your health stays hidden from addons on WoW Forever, so the game itself compares it with the threshold.
  - Blizzard bars, ElvUI (with Masque) and Bartender4, the same as Dark Sacrifice Guard. Visual only; it can't block the cast.
  - Runs once you know the spell (level 32). Before that it's greyed in the Priest list with "Learned at level 32".
- `/pathpack status` (Shadow Word: Death Guard): ranks known, the tooltip, the parsed damage and backlash rule, the worst case used and why no crit multiplier is needed, how health is compared, the buttons found per bar type, the overlay method and the guard's state.

### Changed
- Dark Sacrifice Guard now runs on the same shared engine as the new guard. It looks and behaves exactly as before, and your on/off setting carries over.

### Fixed
- A spell text update from the game carrying a hidden (secret) spell ID could cause a Lua error in Dark Sacrifice Guard. It's now ignored safely.

## [0.8.1]

Clicking the PoM tracker now casts. In 0.8.0 a click did nothing at all: no cast, no error and no tooltip. Clicks are also no longer limited to Renew: left, middle and right click each cast their own spell and rank on whoever has your PoM.

### Fixed
- Clicking the PoM tracker did nothing (0.8.0). There were two causes:
  - **The click never reached the click button.** The game-drawn overlay sits over the tracker, and its frames were layered above the tracker's click button. They swallowed the mouse, which is also why no click tooltip showed. The overlay's frames now ignore the mouse entirely. The click button sits above them, exactly over the tracker. It is still hidden as combat starts, so in combat the overlay slot of whoever has your PoM is the clickable frame.
  - **The button listened for the wrong half of the click.** It was registered for the button release only, but by default the game casts from action buttons on the press (the "Cast action keybinds on key down" option). The press was ignored and the release never arrived. Click buttons now take both the press and the release and cast once, on the release, whatever that option says. Popular action bar addons set their buttons up the same way.

### Added
- **Three mouse buttons** (PoM Tracker settings, under the **Click to cast on the PoM holder** switch, off by default). Left, middle and right click each have a spell and a rank:
  - Spell: None, or any spell you know that targets a friendly player: Renew, Lesser Heal, Heal, Greater Heal, Flash Heal, Power Word: Shield, Prayer of Mending, Dispel Magic, Abolish Disease, Cure Disease, Power Word: Fortitude, Divine Spirit, Shadow Protection and Fear Ward. Other such spells found in your spellbook are listed too.
  - Rank: "Highest known (auto)" (moves up when you learn a rank, without a `/reload`) or any rank you know, with its level.
  - Defaults: left Renew (highest), middle Flash Heal (highest), right Flash Heal Rank 1.
  - Under a row set to a direct heal: "Direct heals pop a PoM charge on the holder."
  - The rows are greyed out while the switch is off. Changes made in combat apply when combat ends.
- The tooltip lists each button: "Left: Renew (Rank 10) on Undead", or why clicks are unavailable.
- `/pp pomclick debug` (toggle, off by default) writes click diagnostics to the debug log (`/pp debug`):
  - the frames under the mouse while it is over the tracker, and on every mouse press there;
  - every hover, press, release and click our click buttons receive;
  - each click button's settings and state.
  - `/pp pomclick` without `debug` prints whether clicks are active and what each button casts.
- In combat, every 5 seconds, the overlay asks the game to redraw your PoM, as a backup in case a jump was missed. If the game refuses or reports an error, this stops for the session and `/pathpack status` says so. Nothing extra runs out of combat.
- `/pathpack status` (click casting): each mouse button's spell, rank and spell ID; the click diagnostics counts; the in-combat refresh (running, ticks, calls, or off and why).

### Changed
- Settings: **Click to cast Renew** and **Renew rank** are replaced by the switch and the three rows above. Your 0.8.0 choices carry over once: if Click to Renew was on, the switch is on, and a chosen Renew rank becomes the left click's rank.
- The test harness (mocked client with secret-value checks) now lives in the repository under `tests/`. It isn't part of the addon download.

## [0.8.0]

Click the Prayer of Mending tracker to cast Renew on whoever has your PoM. Renew heals over time, so the holder gets healed without using up a PoM charge.

### Added
- **Click to cast Renew on the PoM holder** (PoM Tracker settings; off by default, because it changes what clicking the frame does). Left-click casts Renew on the current holder.
  - **In combat**, a click works on the game-drawn overlay. Each group member's overlay slot carries its own click button, set up before combat. The game shows only the slot of whoever has your PoM, so a click always lands on the current holder, even right after a jump. Addons can't change a click's target in combat, so nothing is retargeted; the game decides which slot is shown.
  - **Out of combat**, a click on the tracker casts on the holder confirmed by the aura scan.
  - **In combat with no overlay showing** (estimated or unconfirmed), clicking does nothing. The tracker's own click is switched off as combat starts, so it can never cast on a holder from before the pull. The tooltip says why.
  - **Unlocked frame**: clicks never cast, so you can drag it.
  - The tooltip says what a click does: "Click: Renew (Rank 7) on <holder>", or why a click is unavailable.
- **Renew rank** setting: "Highest known (auto)" (default) or any rank you know, listed with its level. Auto moves up when you learn a new rank, without a `/reload`. A change made in combat applies when combat ends.
- `/pathpack status` (Click to Renew): on or off and why; the chosen rank and its spell ID; click buttons built, changes applied, rebuilds and anything queued until combat ends; what the tracker click is aimed at; and a count of "action blocked" events (`ADDON_ACTION_BLOCKED` / `ADDON_ACTION_FORBIDDEN`) that name PathPack - Priest. That count should stay at 0.

### Changed
- The Prayer of Mending file is restructured to stay under the game's limit of 200 local variables per file. 0.7.3 was exactly at the limit, and the new feature would have stopped the whole file from loading. No change in behavior.

## [0.7.3]

The client-drawn overlay (tier 3b) works in combat on WoW Forever: when your Prayer of Mending jumps, the game finds it on the new holder and draws it. This release finishes its look and fixes tracker display bugs from the first dungeon test. The per-unit listener (tier 3a) is confirmed blocked in combat there, and stays off for the session after the first combat, as before.

### Fixed
- The overlay showed only a bare icon, with a "FontString:SetText(): Font not set" error in the debug log. The button setup set its "live" text before that text had a font. The error stopped the setup right after the game had wired the icon, so the background, edges, name, timer and charges were never built.
  - Every overlay text now gets Expressway (with a safe fallback font) before any text is set.
  - The setup runs in independent steps: frame, background, icon, timer, name, charges and tag. Each is protected on its own and logged once if it fails, so a cosmetic failure never blocks the rest.
- The overlay now looks like the tracker in its "confirmed (live)" state: same size and spot, opaque themed background and accent edges, the PoM icon, the holder's name (class-colored), the game's countdown on the icon and its duration bar, charges (when Show charges is on) and a "live" tag. A filled slot fully covers the tracker. With no slot shown, the normal tracker is what you see, so you never see just an icon.
- The tracker could disappear in combat while the overlay kept drawing. A spell event in combat could make Prayer of Mending look unknown, which turned the tracker off. The overlay can't be hidden in combat, so it was left drawing on its own. "Known" now stays known until combat ends and is checked again then. If the tracker really stops in combat, the overlay is hidden as soon as combat ends.
- The holder's name could show the full "Name Surname" (e.g. "Undead Warriors" for a tank whose raid frames say "Undead"). WoW Forever characters have surnames, and the cast reports the full name.
  - Out of combat, the cast's target is now matched to your group member (exact name, or first name followed by the surname) and shown with their own name, class-colored.
  - In combat that text is secret, so it's still shown exactly as the game sends it; it's never parsed. The overlay always uses the group member's own name.
- The estimated countdown read like negative time ("-12"): Expressway draws the tilde marker like a minus. Estimated times now say "12 est." (dimmer), and `/pathpack status` says "(est.)".

### Added
- **Test overlay** button on the PoM Tracker settings page (out of combat). For 15 seconds it adds one of your own buffs on yourself (Inner Fire, Power Word: Fortitude and the like, found with the normal out-of-combat aura read) to your overlay's spell list. You can check the styled slot without a pull. Then it goes back to Prayer of Mending only. It also ends as soon as combat starts. If you have no buff of your own on you, it says what to cast.
- `/pathpack status` (overlay):
  - the host frame (shown or hidden, size), containers shown, and slot buttons created and shown now;
  - every setup step's ok and failed counts, with the last error;
  - whether a test is running;
  - where the last cast's holder name came from;
  - how many "not known" answers in combat were set aside.

## [0.7.2]

### Added
- **Prayer of Mending: live tracking in combat (tier 3).** Two experiments, both guarded so a client that blocks them falls back to the 0.7.1 behavior with no errors:
  - **Per-unit listener.** Each group member gets its own hidden frame with `RegisterUnitEvent("UNIT_AURA", unit)`, rebuilt on roster changes (out of combat; a change in combat is queued until it ends). In combat, any payload field that is readable is used: the added and updated aura instance IDs, or else the unit's aura slots. A Prayer of Mending buff counts only when its spell ID is plain and `C_UnitAuras.IsAuraFilteredOutByInstanceID(unit, id, "HELPFUL|PLAYER")` plainly says it's yours (never from `sourceUnit`). When found, the holder, a jump, the time left (drawn by the client from `C_UnitAuras.GetAuraDuration`) and the charges (`GetAuraApplicationDisplayCount`) update live, and the state reads **confirmed (live)**. A readable removal of the tracked aura clears the holder. Every call is wrapped; a call that errors is turned off for the session. If the first combat shows every payload secret, the listener stops reading payloads in combat (as in 0.7.1).
  - **Client-drawn overlay.** A small row next to the tracker, built from the client's `AuraContainer` frames (the method ElvUI uses on WoW Forever for raid-frame HoTs). It shows your Prayer of Mending on any group member, with icon, holder name, time and charges drawn by the client, even when the aura data is secret to addons. It's laid out only out of combat. Settings: **Client-drawn live overlay** (on by default). On a client without `AuraContainer` it stays off and the status says why.
  - The cast timer (tier 1) is still the fallback, and the out-of-combat aura read (tier 2) is unchanged.
- `/pathpack status` (Prayer of Mending): the active tier; which units the listener is on (or why it's off for the session); readable vs secret combat payloads per unit; per `C_UnitAuras` call, how many calls succeeded, errored or returned secrets; live finds, jumps followed and removals; and the overlay's state and wiring.
- What's New notes for PathPack - Priest (shown only on priests; needs PathPack 0.7.0).

### Changed
- The tracker's main frame no longer registers `UNIT_AURA` for the whole group; the per-unit frames do.
- **Dark Sacrifice Guard** moved from RACE › Undead to **CLASS › Priest**, right after PoM Tracker. On WoW Forever, Dark Sacrifice is an Undead *priest* racial; other Undead classes don't get it.
  - It now runs only when your character knows the spell (any of the known-spell APIs, or the spellbook), not based on race. It's learned at level 20. Until then it's greyed in the Priest list with "Undead racial: shown once learned", and it turns on by itself when you learn it, without a `/reload` (needs PathPack 0.7.0).
  - Your enabled/disabled setting carries over. It was always saved under Priest / Dark Sacrifice Guard, so nothing needs migrating.
  - `/pathpack status` shows it as "[class / Priest, Undead racial]", with a **Learned** line (yes, or no and why).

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
