# PathPack

PathPack is the shared core for a family of small quality-of-life addons for WoW Forever.
It provides the settings window, saved settings and the feature switches that the class packs use,
plus a few **General** features that work on every character.

Install PathPack plus the class packs you want, for example **PathPack - Priest**.

## Opening the settings

- Type `/pathpack` (or `/pp`) to open the PathPack window.
- Or open **Options > AddOns > PathPack** and click **Open PathPack settings**.

The window has one section per installed pack, with a checkbox for each feature. Hover a checkbox
for a description. Changes apply immediately and are saved per character. Packs for other classes
appear greyed out as "Not available on this character".

The **General** section comes first, followed by one section per class pack.

## General features

### Time To Level (on by default)

A small window showing how long until your next level, for example `TTL: 1h 23m`.

- Format: `Xh Ym` over an hour, `Ym Zs` under an hour, and `--` while there isn't enough data yet.
  You need at least 2 XP gains and 60 seconds of tracking.
- Drag it anywhere with the left mouse button; it stays on screen. The position is saved per
  character and restored at login.
- Hover it for smoothed XP per hour, XP remaining, progress through the level, and rested XP.
- Hidden at max level, when XP gain is turned off, and when the feature is switched off.
- The rate is smoothed: recent XP counts most, with a 10 minute half-life. One big quest turn-in
  doesn't make it jump, and standing idle slowly lowers it. The text updates every 5 seconds and
  counts down smoothly between kills.
- The rate is for this session only. It starts over on login or `/reload`, and when you switch the
  feature off and on again. Level-ups are handled, so XP carried into the new level isn't lost.
- If the game ever hides your XP from addons (a "secret value"), the window shows `--`.
  `/pathpack status` reports this.

### Group Buffs: Menu (on by default)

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
- Offline and dead players are greyed out. Players out of range are faded.
- If the target is too low level for your highest rank, the highest rank they can receive is cast
  (target level must be at least the rank's level minus 10). This only happens for buffs whose rank
  levels are known; otherwise the highest rank is cast. `/pathpack status` shows which method each
  buff uses.
- **In combat**, the game doesn't let addons change click targets. The layout and click targets
  freeze, the icons still update, and a small "Updates after combat" note shows when something
  is waiting. Opening, closing and moving the window also wait until combat ends.
- Close it with Escape or the x in the corner. Drag it to move it; the position is saved per character.

### Group Buffs: Timers (on by default)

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

If no class pack has registered buffs, or you know none of them, both features stay quiet.
`/pathpack status` says why.

## Slash commands

| Command | What it does |
| --- | --- |
| `/pathpack`, `/pp` | Open or close the settings window |
| `/pathpack buffs`, `/pp buffs` | Open or close the group buff menu |
| `/pathpack status` | Show every module and feature (enabled or disabled) with debug details |
| `/pathpack reload`, `/rl` | Reload the UI |
| `/pathpack debug` | Turn debug messages on or off (on by default in 0.x) |
| `/pathpack help` | List the commands |

`/pp` and `/rl` are only registered if no other addon already uses them. `/pathpack` always works.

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
    name = "My Feature",              -- checkbox label
    description = "What it does.",    -- checkbox tooltip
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

How features are run:

- After login, `OnEnable` is called for every enabled feature of every module available to the
  current character. Features of a module whose `class` doesn't match are never enabled.
- Toggling a checkbox calls `OnEnable` / `OnDisable` straight away. `OnDisable` must undo
  everything the feature changed.
- State is saved in `PathPackCharDB.modules[moduleId][featureId]`. Missing keys fall back to
  `defaultEnabled`. Settings for packs that aren't loaded are kept.
- Errors inside `OnEnable` / `OnDisable` go to the normal Lua error handler and don't affect other features.

Other helpers on `PathPack`: `IsFeatureEnabled`, `SetFeatureEnabled`, `IsFeatureActive`,
`IsModuleAvailable`, `OpenSettings`, `Print(msg, moduleId)`, `Debug(msg, moduleId)`,
`IsSecret(value)` (secret-value check, safe on clients without the API), and
`SafeRegisterEvent(frame, event [, unit])` (won't error on event names this client lacks),
`SafeCall(fn, ...)` and `Protect(fn)` (run handlers so errors go to the default error handler
without breaking the caller; since 0.3.1).

`PathPack.API_VERSION` is 2 since 0.3.0 (adds `RegisterBuffs` and `Panel`). Packs check
`API_VERSION >= N` for the features they use.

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
safe fallback. The Time To Level window, the buff menu and the timer window all use it.

## Theme tokens

UI code never hardcodes colors or fonts. It asks `PathPack.Theme` for a named token:

```lua
local Theme = PathPack.Theme
frame.bg:SetColorTexture(Theme:Get("panel.background"))  -- r, g, b, a
text:SetFont(Theme:Get("font.primary"))                   -- file, size, flags
```

| Token | Kind | Default |
| --- | --- | --- |
| `panel.background` | color | black at 50% opacity |
| `panel.border` | color | dark gray (0.2, 0.2, 0.2, 0.9) |
| `text.primary` | color | white |
| `text.secondary` | color | light gray (0.75) |
| `font.primary` | font | the default game font (`GameFontHighlight`) |
| `buff.good` | color | green: buff timer with more than 25% left |
| `buff.warn` | color | yellow: 5% to 25% left |
| `buff.critical` | color | red: less than 5% left |
| `buff.missing` | color | gray: doesn't have the buff |
| `buff.unknown` | color | neutral blue-gray: state hidden (secret aura data) |
| `buff.estimated` | color | light gray: "estimated" timer marker (dimmed text and a corner dot) while counting down from a snapshot in combat |

A future theme overrides token values without touching feature code:

```lua
PathPack.Theme:Apply({
    ["panel.background"] = { 0.05, 0.05, 0.1, 0.8 },
    ["text.primary"]     = { 1, 0.95, 0.8, 1 },
    ["font.primary"]     = { "Fonts\\ARIALN.TTF", 13, "OUTLINE" },
})
PathPack.Theme:Set("panel.border", 0.4, 0.3, 0.1, 1)  -- one token
PathPack.Theme:Reset()                                 -- back to the defaults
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

General features live in `PathPack/Features/`, one file per feature, listed in `PathPack.toc` after
the Core files. They register with the core's own module:
`PathPack:RegisterFeature("General", { ... })`. Window positions are stored in
`PathPackCharDB.frames[featureId]` (`timeToLevel`, `groupBuffsMenu`, `groupBuffsTimers`).
