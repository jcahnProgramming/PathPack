# PathPack

PathPack is the shared core for a family of small quality-of-life addons for WoW Forever.
On its own it does almost nothing. It provides the settings window, saved settings and the feature
switches that the class packs use.

Install PathPack plus the class packs you want, for example **PathPack - Priest**.

## Opening the settings

- Type `/pathpack` (or `/pp`) to open the PathPack window.
- Or open **Options > AddOns > PathPack** and click **Open PathPack settings**.

The window has one section per installed pack, with a checkbox for each feature. Hover a checkbox
for a description. Changes apply immediately and are saved per character. Packs for other classes
appear greyed out as "Not available on this character".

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
