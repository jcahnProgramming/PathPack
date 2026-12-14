# PathPack tests

Offline checks for the addons, run with Node. Nothing here ships: the release zips are built per
addon folder (`scripts/package-addons.sh`), and `tests/` is outside every addon folder. Each addon's
`.pkgmeta` also ignores `tests` in case a folder of that name ever appears inside an addon.

## Setup (once)

```sh
cd tests
npm install        # fengari (a Lua VM in JS) and luaparse; node_modules/ is git-ignored
```

## Run

```sh
npm test                    # static checks + every scenario; exit code 1 if anything failed
node tools/run-all.js -v    # same, printing every scenario's output
npm run static              # static checks only
node tools/run.js mocks/pom.lua scenarios/pom_click.lua                 # one scenario
node tools/run.js mocks/pom.lua scenarios/pom_lazy.lua LOCKCHILDREN=1   # NAME=value sets a Lua global
node tools/globals.js ../PathPack-Priest/Features/PrayerOfMending.lua   # global reads and writes
```

## What's here

- `tools/static.js`: every addon `.lua` file (third-party `Libs/` excluded) parses as Lua 5.1, has at
  most 200 top-level locals and at most 60 upvalues per function (both hard Lua 5.1 limits: the file
  doesn't load in game past them), and has LF line endings.
- `tools/run.js`: runs a scenario in fengari after a mock. Addon files are loaded with `LOAD_FILE(path,
  ns [, addonName])`, which first rewrites them (`tools/instrument.js`): every `==` and `~=` goes
  through `__EQ` / `__NE`, and every `if` / `while` / `repeat` condition, `and` / `or` operand and `not`
  through `__T` (`tools/guards.lua`). Those error on a mocked secret value, as the client does on WoW
  Forever. The mocked secret itself errors on arithmetic, ordering, concatenation, indexing and length,
  so a scenario fails as soon as addon code inspects a secret instead of only displaying it.
  `REPO` is the repo root (forward slashes).
- `mocks/pom.lua`: the client for the Prayer of Mending tracker: a frame tree with combat lockdown
  rules (protected frames, `ADDON_ACTION_BLOCKED`), AuraContainer slots that lock when
  `initializeFrame` returns (optionally created lazily), secure action buttons with per-button
  `type<n>` / `spell<n>` attributes and the template's click-direction filter
  (`ActionButtonUseKeyDown`, `RegisterForClicks`, `useOnKeyDown`), mouse routing by frame level,
  timers and tickers, slash commands, tooltips and a PathPack core stub.
- `mocks/generic.lua`: a smaller client for the Gear and Soulstone Watch secret-guard scenarios.
- `mocks/guard.lua`: `generic.lua` plus what the self-damage guards need: Blizzard action buttons and
  LibActionButton registries, StatusBars the mocked client evaluates (`T.isGray(button)`), health as
  secrets carrying a hidden value only the client reads, tooltips, a spellbook, and the
  `C_CurveUtil` / `UnitHealthPercent` curve API (`T.removeCurveApi()` for older clients).
- `scenarios/`: one file per area; each prints its steps and ends with `N passed, M failed`.
  - `pom_click.lua`: PoM click casting: bindings, z-order, both click directions, combat, refresh,
    `/pp pomclick debug`, settings rows, status.
  - `pom_migrate.lua`: 0.8.0 Click to Renew settings moving to the 0.8.1 bindings.
  - `pom_lazy.lua`: slot buttons the client creates late, in combat (`LOCKCHILDREN=1`: a locked slot
    also refuses new children).
  - `gear_secrets.lua`, `soulstone_secrets.lua`: secret stats and secret `UNIT_AURA` payloads.
  - `dsg_guard.lua`: Dark Sacrifice Guard on the shared engine (gray-out, status and debug text).
    `DSG_OLD=<file>` runs a standalone pre-0.9.0 `DarkSacrificeGuard.lua` instead, to diff the
    `TRANSCRIPT` lines.
  - `swd_guard.lua`: Shadow Word: Death Guard: tooltip parsing (percent, damage-based with crit),
    the curve path with secret health, ranks, gating, re-parse throttling, the no-curve fallback, and
    button sources shared with Dark Sacrifice Guard.

## Writing a scenario

Load the mock's `T` (`local T = _G.T`), set up units, known spells and options, `LOAD_FILE` the addon
file with a fake `ns`, drive it with `T.enable()`, `T.fire(event, ...)`, `T.advance(seconds)` and (for
the PoM mock) `T.click(button)`, `T.setHolder(unit)`, `T.slash(msg)`, then `T.check(cond, message)`.
End with `print(("\n%d passed, %d failed"):format(T.passes, T.failures))` and add the run to
`RUNS` in `tools/run-all.js`.

Mocks are only as good as what they assume about the client. When the game disagrees, believe the
game, then fix the mock.
