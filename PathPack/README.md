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

## Slash commands

| Command | What it does |
| --- | --- |
| `/pathpack`, `/pp` | Open or close the settings window |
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
`SafeRegisterEvent(frame, event [, unit])` (won't error on event names this client lacks).

Bump `PathPack.API_VERSION` only for breaking API changes. Packs check `API_VERSION >= N`.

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

## General features in this addon

General features live in `PathPack/Features/`, one file per feature, listed in `PathPack.toc` after
the Core files. They register with the core's own module:
`PathPack:RegisterFeature("General", { ... })`. Window positions are stored in
`PathPackCharDB.frames[featureId]`.
