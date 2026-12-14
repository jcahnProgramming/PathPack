# PathPack

> **PathPack** is the core of the [PathPack](../README.md) addon pack for WoW Forever: the settings window,
> themes and minimap button, plus Time To Level, Group Buffs and Soulstone Watch for every character.
> Install the whole pack from the [main page](../README.md#install). This page is the full reference.

PathPack is the shared core for a family of small quality-of-life addons for WoW Forever.
It provides the settings window, saved settings and the feature switches that the class packs use,
plus a few **General** features that work on every character.

Install PathPack plus the class packs you want, for example **PathPack - Priest**.

## Opening the settings

- Click the round **PP** minimap button.
- Type `/pathpack` (or `/pp`) to open the PathPack window.
- Or open **Options > AddOns > PathPack** and click **Open PathPack settings**.

The settings window has a navigation list on the left and a page on the right. Drag it by its
header; Escape or the x closes it. The list and the page each scroll (mouse wheel or the slim
scrollbar) when they're taller than the window. The small slider in the header, left of the x, sets
the window's absolute background opacity (0% to 100%, saved account-wide): 100% is fully solid, 0%
is fully transparent, and the theme preset only sets the background color. Text, borders and widgets stay
fully opaque, so even at 0% the window stays readable and usable. The list only shows what applies to this character:

| Section | Pages |
| --- | --- |
| **General** | Time To Level, Group Buffs, Soulstone Watch, Minimap Button |
| **Race** | one group per race, for race features. Hidden when no race feature applies to you (none do today). |
| **Class** | one group per class pack, e.g. **Priest** → PoM Tracker, Dark Sacrifice Guard, Fortitude, Divine Spirit, Shadow Protection, Inner Fire, Fear Ward. Packs for other classes appear greyed out as "Not available on this character". A feature that needs something you don't have yet (Dark Sacrifice Guard before you learn the spell) is greyed with a short note. |
| **Interface** | Appearance (theme presets), Windows (every PathPack window), and pages added by other PathPack addons, e.g. **UI Profiles** from PathPack - UI |
| **About** | PathPack and its installed addons with versions, links (source, bug reports, support), license and credits. Also `/pp about`. |

Each feature page has the feature's description, an **Enabled** switch and the feature's own
options. Changes apply immediately. They're saved per character, except the theme and the minimap
button, which are account-wide.

The footer has **Reset positions**, which moves every PathPack window back to its default spot.

## General features

### Time To Level (on by default)

A small window showing how long until your next level, for example `TTL: 1h 23m`.

- Format: `Xh Ym` over an hour, `Ym Zs` under an hour, and `--` while there isn't enough data yet.
  You need at least 2 XP gains and 60 seconds of tracking.
- Drag it anywhere with the left mouse button; it stays on screen. The position is saved per
  character and restored at login.
- **Click** it (without dragging) to open or close the **TTL History** window.
- Hover it for smoothed XP per hour, XP remaining, progress through the level, and rested XP.
- Hidden at max level, when XP gain is turned off, and when the feature is switched off.
- The rate is smoothed: recent XP counts most, with a 10 minute half-life. One big quest turn-in
  doesn't make it jump, and standing idle slowly lowers it. The text updates every 5 seconds and
  counts down smoothly between kills.
- The rate runs on **played time** and is **kept across sessions** (0.5.0). It's saved on logout,
  `/reload` and every minute, and restored at login. Time spent logged out doesn't count, so the
  estimate pauses while you're offline instead of fading. It only starts over when the saved rate is
  from more than 1 level away from your current level, or more than 7 days old (real time).
  Level-ups are handled, so XP carried into the new level isn't lost.
- Played time comes from the server: at login (and after each `/reload`) PathPack asks once with
  `RequestTimePlayed()` and hides that one "Total time played" chat message. A `/played` you type
  yourself still prints. See [How played time is read](#how-played-time-is-read).
- If the game ever hides your XP from addons (a "secret value"), the window shows `--`.
  `/pathpack status` reports this.

#### TTL History

A 520 x 380 window with one row per level you've recorded, newest first, and the level you're on
now at the top marked **LIVE**. Open it by clicking the TTL box, with **Open history** on the Time
To Level settings page, or from the Windows page. Drag it by its header; Escape or the x closes it.
It's a plain window (nothing secure), so it opens fine in combat.

- **Summary**: your level and progress with the current TTL, the average played time per level over
  your last 5 completed levels, and the smoothed XP/hour.
- **Legend chips**: Quests, Kills, Exploration, Other, Rested bonus and Dead time. Click a chip to
  exclude that type, or click it again to include it. An excluded chip is dimmed and struck through.
  Hover a chip for "Click to exclude/include …". Excluding a type takes it out of everything in the
  window:
  - each row's Played and XP/h
  - the sparkline bars
  - both Sources bars
  - the summary strip, which then shows a **FILTERED** tag

  Excluding an XP type removes its XP and the played time attributed to it. Excluding Rested bonus
  removes only that part of kill XP (it has no time of its own). Excluding Dead time removes only dead
  time, which leaves your *active* time. At least one of the four XP types must stay on; clicking the
  last one shows "At least one XP type must stay on." A **Reset** link next to the chips (shown only
  while something is off) includes everything again. The chips are saved account-wide.
- While filtered, the summary's XP/hour becomes **XP / HOUR (FILTERED)**: the included XP divided by
  the included played time over this level and the 2 before it. TTL is the XP you still need at that
  rate. The average per level uses each level's filtered played time.
- **Rows**: `45 › 46`, the played time for that level (`52m so far` while live), the average
  XP/hour over the level, a sparkline and a sources bar. Records that started mid-level are marked
  `(partial)`.
- **Sparkline** ("XP over the level"): 45 bars, each one slice of the level's played time. The
  height is the XP gained in that slice, and the color is its main source: **Quests** blue,
  **Kills** orange, **Exploration** purple, **Other** gray. On the live row, the slices still to
  play (estimated from the TTL) are faint stubs.
- **Sources**: a stacked bar with each source's share of the XP, with the **rested bonus** (part of
  kill XP) in teal. Under it, a thin bar shows each type's share of the level's **played time**, with
  dead time in dark gray. Time that isn't attributed yet stays empty. Hover the Sources column for XP,
  % of XP, time and % of time per type. Levels recorded before time tracking existed use a time
  breakdown **estimated** from their XP timeline (see below): it works like recorded data everywhere,
  and their Played value has a small **est.** tag. Only a level with no XP timeline at all shows "—"
  for time.
- Hover a row for the breakdown: XP per source (turn-ins and the biggest quest, kills and the main
  zone, rested bonus) and **detected sessions**:
  - *Grinding session*: kill XP in one zone with gaps under 3 minutes, for 10 minutes or more
    ("Grinding session: 42m in Tanaris, 18k XP/h").
  - *Quest turn-in burst*: 3 or more turn-ins within 5 minutes ("Quest turn-in burst: 6 quests in 3m").
- Hover a single bar for that slice: when it is, its XP per source, and for quest-heavy slices the
  quests turned in ("+7,840 XP · 6 quests in 3m", the biggest one, and the quest share).

Settings (Time To Level page, **LEVELING HISTORY**): **Track level history** (on by default, saved per
character; off stops recording but keeps the data), **Dead time threshold** (a slider from 1 to 15
minutes, default 3, saved account-wide), **Open history**, and **Clear history for this
character**, which asks for confirmation first. History is recorded while Time To Level is enabled.

How played time is attributed to XP types:

- The played time between two XP events (a *gap*) goes to the type of the event that ends it. A kill
  ends it as Kills, a quest turn-in as Quests, a discovery as Exploration, and any other XP gain as
  Other.
- **Dead time** instead:
  - the whole gap, if it lasts at least the dead-time threshold;
  - the part of a shorter gap you spent flagged AFK;
  - the time from your last XP to logging out. A `/reload` isn't a logout: if tracking resumes within
    60 seconds, the gap simply continues.
- The gap still open at a level-up goes to the type of the new level's first XP event, if that comes
  within 30 seconds; otherwise it goes to Other. On the live level, the gap since your last XP counts
  as dead time once it reaches the threshold. Before that it's "not attributed yet".
- Gaps are stored by length, so changing the threshold re-sorts all recorded levels at once.
- Time before tracking started (the start of a partial record, or the live level when this feature
  arrived) is "not attributed" while the level is live. It's never counted as any type, and filters
  don't remove it.

Levels recorded before time tracking (backfill): those levels kept no timestamp per XP event (only
quest turn-ins have one), so their time is **estimated** from the level's XP timeline instead. The
timeline is the per-minute XP buckets for the newest 10 levels, or the 45 bars for older ones; each is
a *slice* of equal length.

- A slice with XP: its own time goes to its XP types, in proportion to that slice's XP per type.
- A run of empty slices is a gap as long as the run. It goes to the XP types of the slice that ends
  it, in the same proportions, or to **dead time** if it's at least the dead-time threshold. It's
  stored by length like a recorded gap, so the threshold slider re-sorts estimated levels too.
- The empty run after the last XP slice (until the level-up or logout) is dead time.
- For a partial level whose start was moved back to the level's real start, the empty run before the
  first XP slice is time before recording began: not attributed.
- AFK isn't known for these levels. The estimate is accurate to about one slice (1 minute for buckets,
  1/45 of the level for bars), so a gap close to the threshold may land on either side of it.
- A level that was live when time tracking arrived keeps its recorded time from then on; only the time
  before it is estimated. The estimate is computed once, the first time the level is shown after it
  closed, and saved with the level. Recorded time data is never replaced by an estimate.
- Estimated levels have an **est.** tag under Played, and the Sources tooltip says "Time breakdown
  estimated from the level's XP timeline (±1 slice)". `/pathpack status` counts exact, estimated and
  missing breakdowns.

How XP is attributed:

| Source | From |
| --- | --- |
| Kills | `CHAT_MSG_COMBAT_XP_GAIN` messages that name a mob, matched with the client's own `COMBATLOG_XPGAIN_*` format strings (so any client language works). XP and rested bonus come from the message, the zone from `GetRealZoneText()`. |
| Quests | `QUEST_TURNED_IN` (quest ID and XP reward). The name from the quest log or the turn-in window. The "You gain N experience." chat line for the same reward isn't counted again. |
| Exploration | `CHAT_MSG_SYSTEM` messages matching `ERR_ZONE_EXPLORED_XP` |
| Other | Everything else: the XP you actually gained in the level minus the three above. So the sources always add up to the real XP. |

If the game hides a chat message from addons (a "secret value", for example chat lockdown in some
instances), PathPack doesn't read it, and that XP shows up as Other. Recording starts at your
current level, so your first record is partial. When the server's "time played this level" is
known, its played time still covers the whole level.

#### How played time is read

PathPack calls `RequestTimePlayed()` once per UI session, about 2 seconds after the loading screen.
Just before, it unregisters `TIME_PLAYED_MSG` from each chat frame that has it registered, and it
registers it again one frame after the answer arrives (or after 10 seconds). Only frame methods are
called; no Blizzard function or variable is replaced, so chat code isn't tainted. If a client's chat
doesn't listen on its chat frames, nothing is hidden and the message just prints; `/pathpack status`
says which happened. Between server answers the clock is the last answer plus the time since.

### Group Buffs (on by default)

Two windows: the buff **menu** (cast from it) and the **timer grid** (time left). The Group Buffs
page in the settings has:

- **Enabled**: the whole feature, menu and grid.
- **Show timer grid**: the timer window (green > 25% · yellow 5–25% · red < 5%).
- **Fade out-of-range players** in the menu (on by default).

Each buff also has its own switch under **Class** (for example Class → Priest → Fortitude). A buff
that's switched off disappears from the menu and the grid.

#### The menu

Type `/pathpack buffs` (or `/pp buffs`) to open a window listing **Self**, then your **Party**,
or your **Raid Group 1-8** (your own group first). Each row is a class-colored name followed by
one icon per buff your class packs provide and you know. Self-only buffs, like Inner Fire, appear
only on the Self row.

- **Full-color icon**: the player is missing that buff. Click it to cast it on them.
- **Dimmed gray icon**: they already have it. A plain click does nothing.
- **Icon with "?"**: unknown. The game hides that player's aura data from addons right now.
  A plain click does nothing.
- **Shift-click** any icon to cast that buff even if it's active, for example to refresh everyone
  before a pull. While Shift is held, active icons light up on hover. Shift-click works in combat
  too.
- Click a **name** to cast that player's first missing buff. Shift-click a name to cast their
  first buff (in column order), even if it's active. One click casts one spell.
- Offline and dead players are greyed out. Players out of range are faded, unless you turn off
  "Fade out-of-range players".
- If the target is too low level for your highest rank, the highest rank they can receive is cast
  (target level must be at least the rank's level minus 10). This only happens for buffs whose rank
  levels are known; otherwise the highest rank is cast. `/pathpack status` shows which method each
  buff uses.
- **In combat**, the game doesn't let addons change click targets. The layout and click targets
  freeze, the icons still update, and a small "Updates after combat" note shows when something
  is waiting. Opening, closing and moving the window also wait until combat ends.
- Close it with Escape or the x in the corner. Drag it to move it; the position is saved per character.

#### The timer grid ("Show timer grid", on by default)

A small window with one row per group member (same order as the menu) and how long each buff has
left: `24m`, `45s`. It's display only; cast from the menu.

| Cell | Meaning |
| --- | --- |
| green | more than 25% of the buff's duration left |
| yellow | 5% to 25% left |
| red | less than 5% left |
| gray `-` | doesn't have it |
| `?` | hidden from addons right now (secret), so the state isn't known |
| `?` with a green left edge | the buff is there, but its time left is unknown |
| corner dot, dimmed text | estimated: in combat, counting down from the last real value |
| a number (e.g. `18`) | charge buffs such as Inner Fire: charges left, colored by charges left / max |

Hover a cell for details, for example "18 charges, 8m left".

In combat, WoW Forever doesn't let addons read buffs at all. The window keeps counting down from
the last real expiration time it saw before combat, and marks those cells as estimated. A buff
only goes gray in combat in two cases: the game's buff-change event says that exact buff was
removed, or its estimate reaches 0. A cell never turns gray just because the game refused to
answer. When combat ends, everything is rescanned at once and the real values replace the
estimates.

It's shown whenever at least one buff from your class packs is known, including when you're solo
(Self row only). Drag it to move it; the position is saved per character. The countdown redraws
once per second. If the game hides buff timings from addons but still lets its widgets show them,
the cells are drawn by the game itself, so they keep counting down.

In combat, PathPack doesn't call `C_UnitAuras.GetAuraDuration` either: on Forever it errors there.
The game-drawn countdown is only used out of combat.

If no class pack has registered buffs, or you know none of them, both windows stay quiet.
`/pathpack status` says why.

### Soulstone Watch (on by default)

For every class, healers especially: know when a Soulstone is on you and when it drops off.

- **Icon**: while a Soulstone is on you, a small icon shows its texture and the time left (`9:42`).
  Hover it for the warlock who cast it (class-colored), the time left and when it was applied. Its
  ring turns the warning color under the warning time. It's hidden when there's no soulstone. Drag
  it to move it.
- **Alerts** appear as a small toast next to the icon, with a sound if you want one. Nothing goes to chat.

  | Alert | Text |
  | --- | --- |
  | Applied | "Soulstone on you — from <Warlock>", or "Soulstone refreshed by <Warlock>" on a reapply |
  | Warning | "Soulstone: 1:00 left", at the warning time |
  | Expired | "Soulstone expired" |
  | Used / gone | "Soulstone used — you were resurrected", or "Soulstone gone" with the reason (removed early, you released your spirit, you took another resurrection) |

- **How "used" is told apart**: the soulstone went away around your death, and you came back without
  releasing your spirit. PathPack notices the self-resurrect call (`UseSoulstone` /
  `C_DeathInfo.UseSelfResurrectOption`) when the game has one. Otherwise a revive in place with no
  resurrect offer from anyone else counts as used. If it's gone within 3 seconds of its expiry, it
  expired.

The Soulstone Watch page in the settings has:

- **Enabled**, then a switch for each alert (**Applied alert**, **Warning alert**, **Expired alert**,
  **Used / gone alert**) and **Alert sound**.
- **Warning time**: 0:15 to 3:00 (default 1:00).
- **Icon scale**: 50% to 200% (the toasts follow it).
- **Lock icon** (the same as Lock on the Windows page) and **Reset position**.
- **Test**: shows a fake soulstone a little above the warning time, with its alerts, so you can place
  the icon and see the warning and the expiry. Click it again (**Stop test**) to end it early.

#### Detection

Soulstone Resurrection is matched by spell ID: 20707, 20762, 20763, 20764 and 20765 (ranks 1 to
5, from the Minor to the Major Soulstone). As a fallback it's matched by those spells' names, as the
client gives them, so any client language works. On WoW Forever the buff lasts 10 minutes, so the
timer is the last seen application + 10:00 (the aura's own expiry is used when it's readable,
for example for a soulstone that was already on you at login). The timer survives `/reload`.

#### In combat and encounters

On this client, addons can't read auras in combat. During a boss encounter, the aura data can
also be restricted (secret). Soulstone Watch handles that:

- It keeps its own timer, so the countdown, the warning and the expiry keep working.
- It uses what the game's aura-change events still say plainly. For example, a Soulstone applied
  in combat is seen at once when that event's details are readable.
- When it can't confirm the soulstone is still there, the icon shows a small **?**, and the tooltip
  reads "Unconfirmed - will re-sync after combat".
- When combat or the encounter ends, it re-reads the real aura. Then it catches a reapply it
  missed ("Soulstone refreshed by …", marked "seen after combat"), or a soulstone that was used or is gone.

The debug log (`/pathpack debug`) records at login which case applies on this client, and what the
first combat and the first encounter actually showed. `/pathpack status` has a **Soulstone** line
(active or not, time left, caster, confirmed or unconfirmed) and the details.

### Minimap Button (on by default)

A round **PP** button on the minimap ring, tinted with the theme's accent color.

- Click it to open or close the settings. Drag it to move it around the ring.
- **Enabled** shows or hides it. **Lock to minimap ring** stops it from being dragged.
- Its position, lock and hidden state are saved account-wide (`PathPackDB.minimap`).
- If the game has an addon compartment (the addons drop-down by the minimap), PathPack is listed
  there too.
- Its tooltip follows the **Settings** window's Tooltips switch on the Windows page.

## Interface

### Appearance: theme presets

Pick one of five presets. Every PathPack window re-skins at once, and the choice is saved
account-wide, so it survives `/reload` and applies to all your characters. Status colors (buff
timer green/yellow/red/gray) are the same in every preset.

| Preset | Look |
| --- | --- |
| **Dark** (default) | translucent black, teal accent |
| **Alliance** | deep blue, gold accent |
| **Horde** | dark red, bronze accent |
| **Light** | parchment, brown accent |
| **Class** | near-black, your class color as the accent (white/silver for priests) |

Text uses the **Expressway** font when ElvUI (or another addon) has registered it with
LibSharedMedia, otherwise the normal game font. `/pathpack status` shows which one is in use.

### Windows

One row per PathPack window: Settings, Time To Level, TTL History, Group Buffs menu, Group Buffs
timers, Soulstone Watch and Debug log.

| Column | What it does |
| --- | --- |
| **Show** | Shows or hides the window. For Time To Level, the timer grid and Soulstone Watch this is the same as the feature's switch (the soulstone icon itself only appears while a Soulstone is on you). |
| **Lock** | A locked window can't be dragged. |
| **Tooltips** | Turns that window's hover tooltips on or off. This is the only tooltip setting. |
| **Reset** | Moves that window back to its default position. |

Positions, locks and tooltip settings are saved per character.

## Slash commands

| Command | What it does |
| --- | --- |
| `/pathpack`, `/pp` | Open or close the settings window |
| `/pathpack buffs`, `/pp buffs` | Open or close the group buff menu |
| `/pathpack status` | Show every module and feature (enabled or disabled) with debug details |
| `/pathpack reload`, `/rl` | Reload the UI |
| `/pathpack debug`, `/pathpack log` | Open the debug log. `/pathpack debug <source>` opens it filtered (e.g. `/pathpack debug PathPack - UI`) |
| `/pathpack help` | List the commands |

`/pp` and `/rl` are only registered if no other addon already uses them. `/pathpack` always works.

## Debug log

All debug output from PathPack and the PathPack addons goes into one in-memory log, never to chat.
Open it with `/pathpack debug` or the **Copy debug log** button in the settings footer. Chat shows at
most one line per session: "PathPack: debug log updated — /pathpack debug".

- The window is movable, resizable (bottom-right corner) and scrollable, and Escape closes it. The
  text is plain and read-only, so Ctrl+A / Ctrl+C work. **Select all** highlights everything (then
  press Ctrl+C), and **Clear** empties the log (only the selected source while filtered). The
  **Source** menu filters to All, PathPack, PathPack - UI or any other source that has logged.
- Every copy starts with a header: PathPack and PathPack addon versions, `API_VERSION`, PathPack data
  versions, `WOW_PROJECT_ID`, client build, date and time, and the character ("Name Surname · PvE
  ruleset" on WoW Forever). PathPack addons add their own lines, e.g. schema versions.
- What it holds: `PathPack:Debug` and diagnosis lines, every line PathPack prints to chat, and every
  error PathPack catches (with its stack; the error still reaches BugSack / the error popup).
- The newest 2000 lines are kept, in memory only: they're gone after a reload and never saved.

## Building a class pack

A class pack is a separate addon that depends on PathPack. Adding a feature or a whole new pack never
requires changing PathPack itself.

`PathPack-Mage/PathPack-Mage.toc`:

```toc
## Interface: <same as PathPack>
## Title: PathPack - Mage
## Author: Path
## Version: 0.1.0
## RequiredDeps: PathPack

Init.lua
Features\MyFeature.lua
```

`Init.lua`: check the API version and register the module:

```lua
local _, ns = ...
ns.ok = false

local PathPack = _G.PathPack
if type(PathPack) ~= "table" or (PathPack.API_VERSION or 0) < 1 then
    print("PathPack - Mage: please install or update PathPack.")
    return
end

-- class is the class file token ("MAGE"), or nil for a general module.
PathPack:RegisterModule("Mage", { name = "Mage", class = "MAGE" })
ns.PathPack = PathPack
ns.ok = true
```

`Features/MyFeature.lua`: register a feature:

```lua
local _, ns = ...
if not ns.ok then return end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, ...) --[[ do the thing ]] end)

ns.PathPack:RegisterFeature("Mage", {
    id = "myFeature",                 -- stable; used as the saved-settings key
    name = "My Feature",              -- page title and tree label
    description = "What it does.",    -- shown on the feature's settings page
    defaultEnabled = true,
    OnEnable = function()
        frame:RegisterEvent("PLAYER_TARGET_CHANGED")
    end,
    OnDisable = function()
        frame:UnregisterAllEvents()
        -- undo anything the feature changed
    end,
    GetStatus = function()            -- optional: lines shown by /pathpack status
        return { "Something: yes" }
    end,
})
```

Optional fields that place the feature in the settings window (since 0.4.0, additive; older
cores ignore them):

```lua
ns.PathPack:RegisterFeature("Mage", {
    id = "myFeature",
    name = "My Feature",
    category = "class",          -- "general", "race" or "class" (default: "class" in a class module)
    group = "Mage",              -- group label in the tree (default for "class": the module name)
    races = { "Gnome" },         -- "race" features: only listed for these UnitRace file tokens
    navName = "Short label",     -- tree label (default: name)
    options = {                  -- switches on the feature's page
        { key = "loud", label = "Play a sound", sub = "Optional second line", default = true,
          OnChange = function(value) end },
    },
    info = "Text for an info box at the bottom of the page.",
    -- parent = "otherFeatureId", optionLabel = "...", optionSub = "...":
    --   shown as a switch on the parent's page; runs only while the parent is enabled
    -- storage = "account": the enabled state is saved account-wide (PathPackDB)
    -- isAvailable = function() return IsPlayerSpell(12345) end (0.7.0): runs only while this returns
    --   true; re-checked on SPELLS_CHANGED and level-up. unavailableNote = "..." is shown in the tree
    --   and on the page meanwhile; statusTag = "..." is added to its /pathpack status tag.
    ...
})
```

Option values are saved per character (`PathPackCharDB.options`) and read with
`PathPack:GetFeatureOption(moduleId, featureId, key)`. `SetFeatureOption` saves one and calls its
`OnChange`. An option can provide its own `get`/`set` functions instead.

How features are run:

- After login, `OnEnable` is called for every enabled feature of every module available to the
  current character. Features of a module whose `class` doesn't match are never enabled. A
  feature with a `parent` only runs while its parent is enabled.
- Flipping its Enabled switch calls `OnEnable` / `OnDisable` straight away. `OnDisable` must undo
  everything the feature changed.
- State is saved in `PathPackCharDB.modules[moduleId][featureId]`. Missing keys fall back to
  `defaultEnabled`. Settings for packs that aren't loaded are kept.
- Errors inside `OnEnable` / `OnDisable` go to the normal Lua error handler and don't affect other features.

Other helpers on `PathPack`: `IsFeatureEnabled`, `SetFeatureEnabled`, `IsFeatureActive`,
`IsModuleAvailable`, `OpenSettings`, `Print(msg, moduleId)`, `Debug(msg, moduleId)` (writes to
the debug log; source "PathPack" for the core, "PathPack - <moduleId>" for a pack),
`DebugLog(source, text)`, `OpenDebugLog([source])` and `AddDebugLogHeader(source, fn)` (0.6.0,
additive: see Debug log above; `fn()` returns lines for the copy header),
`IsSecret(value)` (secret-value check, safe on clients without the API), and
`SafeRegisterEvent(frame, event [, unit])` (won't error on event names this client lacks),
`SafeCall(fn, ...)` and `Protect(fn)` (run handlers so errors go to the default error handler
without breaking the caller; since 0.3.1).

`PathPack.API_VERSION` is 2 since 0.3.0 (adds `RegisterBuffs` and `Panel`). Packs check
`API_VERSION >= N` for the features they use.

### Settings pages: `PathPack:RegisterSettingsPage` (0.6.0, additive)

An addon that needs a whole page of its own, not a feature page, adds one under **Interface**
(after Appearance and Windows). PathPack - UI uses it for its UI Profiles page. `API_VERSION` stays
2, so check that the function exists:

```lua
if type(PathPack.RegisterSettingsPage) == "function" then
    PathPack:RegisterSettingsPage("myPage", {
        label = "My Page",            -- nav label and page title
        order = 100,                  -- optional; lower comes first
        build = function(page, kit)   -- runs once, the first time the page is shown
            page.desc:SetText("What this page is for.")
            local text = kit.newText(page, 12, "text.primary")
            text:SetPoint("TOPLEFT", page.desc, "BOTTOMLEFT", 0, -12)
            page.Refresh = function(self) end -- optional; runs whenever the page is shown
        end,
    })
end
PathPack:OpenSettings("myPage")
```

`kit` is the settings window's widget kit (`newText`, `colorTex`, `addBorder`, `createButton`,
`newSwitchRow`, `createSlider`, `createScrollArea`, `showTooltip`, ...). Everything made with it is
restyled when the theme changes. Pages scroll inside the window automatically, so a page never needs
its own scroll frame.
The keys `appearance`, `windows` and `feature:...` are reserved.

### Group buffs: `PathPack:RegisterBuffs` (API 2)

A class pack describes its buffs; the core does the rest (roster, aura scanning, the buff menu
and the timer window). No engine changes are needed for a new class.

```lua
if (PathPack.API_VERSION or 0) >= 2 then
    PathPack:RegisterBuffs("Mage", {
        {
            id = "arcaneIntellect",                    -- unique within the module
            displayName = "Arcane Intellect",
            single = { 1459, 1460, 1461, 10156, 10157 },  -- every rank, low to high (IDs or names)
            group = { 23028 },                         -- optional group version (stored, not cast yet)
            auraNames = { "Arcane Intellect", "Arcane Brilliance" }, -- names that satisfy it
            selfOnly = false,                          -- true: Self row only
            class = "MAGE",                            -- optional class token
            condition = function(def) return true end, -- optional extra check
            rankLevels = { [1459] = 1, [1460] = 14 },  -- optional verified required level per rank
            rankLevelsSource = "where the levels come from",
            display = "time",                          -- optional: "time" (default) or "charges"
        },
    })
end
```

- A definition is active only when the player knows at least one rank of `single`. That's
  checked with `IsPlayerSpell` and the other known-spell APIs, the same way Dark Sacrifice Guard
  does it, and re-checked on `SPELLS_CHANGED` and level-up.
- An aura counts as the buff if its spell ID is any rank of `single`, `group` or `auraIDs`, or its
  name is in `auraNames` or is the localized name of any of those spells.
- Rank selection: the menu casts the highest known rank whose level is at most the target's level
  + 10. The levels come from the client's `GetSpellLevelLearned` when it answers for every known
  rank. Otherwise they come from `rankLevels` when it covers every known rank. When both exist and
  disagree, the table wins. When neither is available, the highest rank is always cast.
- `display = "charges"` (since 0.3.2) makes the timer cell show the buff's charge count instead
  of time left, for buffs like Inner Fire. The count comes from the aura's `applications` field
  (falling back to `charges`). The color is charges left / max charges, using the same thresholds;
  1 of 20 charges counts as critical. Max is the highest count seen since the buff was last
  applied. The time left is still tracked, and the cell's tooltip shows both ("18 charges, 8m
  left"). The cell goes gray when the time runs out.
- Each definition is also registered as a feature of its module (id `buff_<id>`, category
  `"class"`, on by default), so it gets its own switch in the settings tree. An optional
  `shortName` (since 0.4.0) is its label there.
- The illustrative IDs above are not verified; resolve real IDs for the client you target.

### Movable windows: `PathPack.Panel` (API 2)

```lua
local panel = PathPack.Panel:Create({
    key = "myWindow",                          -- PathPackCharDB.frames key for the saved position
    name = "MyAddonWindow",                    -- optional global name
    defaultPoint = { "TOP", "TOP", 0, -140 },  -- point, relativePoint, x, y on UIParent
    strata = "MEDIUM",                         -- optional
    lockInCombat = false,                      -- true if the panel holds secure buttons
})
panel:RestorePosition()    -- after login (SavedVariables loaded)
panel:Show()
```

The panel has a `panel.background` fill and a 1px `panel.border` edge, re-applied when the theme
changes. Left-drag moves it, it is clamped to the screen, and the position is saved per
character. `PathPack.Panel.ApplyFont(fontString, token, sizeDelta)` applies a font token with a
safe fallback. The settings window, the Time To Level window, the buff menu, the timer window and
the debug log all use it.

Since 0.4.0:

```lua
panel:SetDragHandle(header)          -- only `header` starts a drag
if panel:TooltipsEnabled() then ... end  -- check before showing any hover tooltip

-- List the window on the settings Windows page (Show / Lock / Tooltips / Reset):
PathPack.Panel:Describe("myWindow", {
    title = "My Window",
    order = 50,
    isShown = function() return panel:IsShown() end,
    setShown = function(show) panel:SetShown(show) end,
})
```

A locked panel (`Panel:SetLocked(key, true)`) ignores drags. `Panel:ResetPosition(key)` and
`Panel:ResetAllPositions()` move windows back to their defaults. Lock and tooltip state are saved in
`PathPackCharDB.frames[key]` next to the position.

## Theme tokens

UI code never hardcodes colors or fonts. It asks `PathPack.Theme` for a named token:

```lua
local Theme = PathPack.Theme
frame.bg:SetColorTexture(Theme:Get("panel.background"))  -- r, g, b, a
text:SetFont(Theme:Get("font.primary"))                   -- file, size, flags
```

Token values come from three layers, highest first: overrides (`Theme:Set` / `Theme:Apply`), the
active preset (`Theme:SetPreset`), and the defaults (the Dark preset).

| Token | Kind | Preset key | Dark default |
| --- | --- | --- | --- |
| `panel.background` | color | bg | rgba(0,0,0,0.5) |
| `panel.border` | color | border | #3a3a3a |
| `panel.head` | color | head | rgba(255,255,255,0.04): window header strip |
| `text.primary` | color | text | #ffffff |
| `text.secondary` | color | text2 | #b8b8b8 |
| `accent` | color | accent | #3fc1c9 |
| `accent.soft` | color | accentSoft | rgba(63,193,201,0.16): selected nav item, active card |
| `accent.on` | color | onAccent | #06191a: text and knobs on an accent fill |
| `field` | color | field | rgba(255,255,255,0.06): buttons, inputs, info boxes |
| `field.border` | color | fieldBorder | #4a4a4a |
| `switch.off` | color | off | rgba(255,255,255,0.16): switch track when off |
| `row.line` | color | rowLine | rgba(255,255,255,0.06): row separators |
| `font.primary` | font | | Expressway via LibSharedMedia at 12, or the game font (`GameFontHighlight`) |
| `buff.good` | color | green: buff timer with more than 25% left |
| `buff.warn` | color | yellow: 5% to 25% left |
| `buff.critical` | color | red: less than 5% left |
| `buff.missing` | color | gray: doesn't have the buff |
| `buff.unknown` | color | neutral blue-gray: state hidden (secret aura data) |
| `buff.estimated` | color | light gray: "estimated" timer marker (dimmed text and a corner dot) while counting down from a snapshot in combat |
| `xp.quests` | color | #4da3ff: quest XP (TTL History, 0.5.0) |
| `xp.kills` | color | #e8743b: kill XP |
| `xp.exploration` | color | #b07cf0: exploration XP |
| `xp.other` | color | #8c8c8c: other XP |
| `xp.rested` | color | #6ad0c8: rested bonus |
| `xp.dead` | color | #5c5c5c: dead time (TTL History time bar, 0.6.0) |
| `danger` | color | #e05a5a: destructive actions (Clear, confirm strip border) |
| `danger.soft` | color | the same red at 16% opacity: confirm strip background |

The `buff.*` status colors, the `xp.*` source colors and `danger` / `danger.soft` are the same in
every preset.

Presets (Alliance, Horde, Light and Class values are in `Core/Theme.lua`):

```lua
PathPack.Theme:GetPresets()          -- { { id = "dark", name = "Dark" }, ... }
PathPack.Theme:GetPreset()           -- "dark", "Dark"
PathPack.Theme:SetPreset("horde")    -- applies live, saves PathPackDB.theme
PathPack.Theme:GetPresetTokens("light") -- { [token] = { r, g, b, a } } for previews
PathPack.Theme:GetFontSource()       -- "Expressway via LibSharedMedia" or the fallback reason
```

The Class preset's `accent` is the player's class color (`C_ClassColor` / `RAID_CLASS_COLORS`)
and `accent.soft` is the same color at 13% opacity.

Overrides change token values on top of the preset without touching feature code:

```lua
PathPack.Theme:Apply({
    ["panel.background"] = { 0.05, 0.05, 0.1, 0.8 },
    ["text.primary"]     = { 1, 0.95, 0.8, 1 },
    ["font.primary"]     = { "Fonts\\ARIALN.TTF", 13, "OUTLINE" },
})
PathPack.Theme:Set("panel.border", 0.4, 0.3, 0.1, 1)  -- one token
PathPack.Theme:Reset()                                 -- drop overrides (the preset stays)
```

Windows that use tokens register `PathPack.Theme:OnChanged(fn)` and re-read their tokens when it
fires, so a theme change applies at once. Unknown tokens and invalid values are ignored.
`Get(token)` is the stable contract: its name, argument and return values won't change.
`GetDefault(token)` returns the default value, ignoring any override.

Fonts: a FontString created without a font template has no font, and `SetText` on it errors.
Right after `CreateFontString`, call
`PathPack.Theme:ApplyFont(fontString, "font.primary", sizeDelta)`. It applies the token, or a
safe built-in font if the token is missing or `SetFont` fails. For template fonts, call
`PathPack.Theme:EnsureFont(fontString [, fontObject])`, which only fills in a missing font.

## General features in this addon

General features live in `PathPack/Features/`, one file per feature, listed in `PathPack_Forever.toc` (and the identical `PathPack.toc`) after
the Core files. They register with the core's own module:
`PathPack:RegisterFeature("General", { ... })`. Window state (position, lock, tooltips) is stored in
`PathPackCharDB.frames[key]` (`settings`, `timeToLevel`, `ttlHistory`, `groupBuffsMenu`,
`groupBuffsTimers`, `soulstoneWatch`, `debugLog` (also its size: `w`, `h`)).

## Saved variables

| Variable | Scope | Holds |
| --- | --- | --- |
| `PathPackCharDB` | per character | feature on/off, feature options, window positions/locks/tooltips, (0.5.0) the Time To Level data and (0.6.0) the Soulstone Watch data below |
| `PathPackDB` | account-wide (0.4.0) | theme preset, minimap button (`hide`, `lock`, `minimapPos`), features with `storage = "account"`, settings window absolute background opacity (`settingsOpacity`, 0–100 percent, 100 = fully solid; 0.6.0), TTL History filter chips and dead-time threshold (`ttlHistory = { exclude, deadMinutes }`; 0.6.0) |

Time To Level data in `PathPackCharDB` (0.5.0):

| Key | Holds |
| --- | --- |
| `played` | `{ total, wall, synced }`: the played-time clock at the last save, so the clock keeps running from it until the server answers |
| `ttlRate` | the XP/hour state: `acc`, `accTime`, `trackStart` (played seconds), `norm`, `rate`, `gains`, `levelUps`, `level`, `savedPlayed`, `savedWall` |
| `ttlHistory` | `{ version, records }`, one record per level (at most 70): `level`, `startPlayed`/`endPlayed` (played seconds), `startWall`/`endWall`, `xpToLevel`, `partial`, `startXP`, `totals` (quests, kills, exploration, other), `restedBonus`, `quests` (count, biggest, up to 200 turn-ins with name, XP and time), `kills` (count, XP per zone), `buckets` (XP per source per played minute), detected `sessions`. Records older than the newest 10 keep 45 pre-binned bars instead of per-minute buckets. Version 2 (0.6.0) adds `time`: played seconds per XP type, binned by gap length in minutes (`bins`, `afkBins`), plus `logout` (dead time at logout), `cur` (last XP event), `from` (when time tracking began) and `pending` (the gap open at the level-up). Records from version 1 have no `time`; once closed they get `timeEst` (the backfill estimate, same `bins` / `logout` shape, plus `v` and `span`; `{ v, none = true }` when there's nothing to estimate from) and `estimated = true`. |
| `options.General.timeToLevel.trackHistory` | the "Track level history" switch (`false` = off) |

A busy level takes a few KB; `/pathpack status` shows an estimate.

Soulstone Watch data in `PathPackCharDB` (0.6.0):

| Key | Holds |
| --- | --- |
| `soulstone` | the Soulstone on you at the last save (logout, `/reload`, every change): `expiresWall`, `appliedWall`, `savedWall` (real time), `caster`, `casterClass`, `spellId`; `nil` when none. Restored if it hasn't expired yet. |
| `options.General.soulstoneWatch` | `alertApplied`, `alertWarning`, `alertExpired`, `alertConsumed`, `sound` (switches), `warnSeconds` (15–180), `scale` (50–200 percent) |

## Embedded libraries

`PathPack/Libs` embeds LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0 (minimap
button) and LibSharedMedia-3.0 (Expressway lookup), loaded by `Libs/Libs.xml` before the Core
files. They were copied unchanged from other installed addons (no downloads). Versions, sources and
licenses are listed in [Libs/LICENSES.md](Libs/LICENSES.md), and the license files that shipped
with them are kept next to them. `PathPack/Media` holds two small generated textures (a circle for
the minimap icon and the "PP" ring). No font is bundled.
