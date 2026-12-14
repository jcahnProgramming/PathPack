# PathPack: rules for every session

PathPack is a family of WoW Forever addons in one repo: `PathPack` (core), `PathPack-Priest`, `PathPack-Gear`,
`PathPack-UI`. Source files are LF (keep them LF; Python on Windows writes CRLF unless `newline=''`).

## Secret values on WoW Forever (Midnight-era API)

Many values the client hands to addon code are **secret** (in combat, during encounters, and some always):
aura data, `UNIT_AURA` payloads, unit names, stats, spell IDs in events. Touching one the wrong way is a Lua
error ("attempt to compare ... a secret value").

- **Never** compare (including `== nil` / `~= nil`), negate (`not x`), truthiness-test (`if x`, `x and y`,
  `x or y`), branch on, do math with, index, iterate, concatenate or `string.format` a value that might be
  secret. Check `issecretvalue(v)` / `issecrettable(t)` (or `PathPack.IsSecret`) **first**.
- `type(secret)` returns the underlying type (e.g. `"number"`), so type checks do **not** catch secrets.
- **Show** secrets by passing them straight into display widgets, which the client is allowed to draw:
  `FontString:SetText`, `Cooldown:SetCooldownFromDurationObject` (with a duration object from
  `C_UnitAuras.GetAuraDuration`), StatusBar values, `C_UnitAuras.GetAuraApplicationDisplayCount` -> `SetText`,
  and client-drawn frames such as `AuraContainer` slots (`button:SetIcon`, `SetDurationCooldown`,
  `SetDurationBar`, `SetApplicationCount`). **Displaying is allowed; deciding is not.**
- Get **decisions** from APIs that return plain answers (e.g.
  `C_UnitAuras.IsAuraFilteredOutByInstanceID(unit, auraInstanceID, "HELPFUL|PLAYER")` for "is this aura
  mine"), never by reading secret fields like `sourceUnit`. Check that the answer itself is plain before
  using it.
- Before declaring anything impossible on Forever, read how ElvUI does it in the installed AddOns
  (`C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\ElvUI_Libraries\Game\Shared\oUF`, esp.
  `auraskip.lua` and `elements/auras.lua`). ElvUI shows the player's own HoTs with live timers on raid frames
  in combat on this client, so aura display in combat IS possible. Note: on Forever `oUF.isModern` is true, so
  oUF's `ShouldSkipAuraUpdate` returns early and its `auras` element isn't registered; the raid-frame HoT
  indicators there are `AuraContainer` frames (`ElvUI\Game\Shared\Modules\Auras\Containers.lua`,
  `UnitFrames\Elements\AuraWatch.lua`). Check which branch actually runs on Forever before copying an idea.
- **Tests**: mocked secrets must fail on comparisons and truthiness tests too. The harness in `tests/`
  does this (luaparse instrumentation routes `==`, `~=` and every `if` / `while` / `and` / `or` / `not`
  through a check that errors on a secret operand; fengari runs it). Reuse it; a plain metatable mock
  can't catch `secret == nil` or `if secret`.

## WoW Forever specifics

- WoW Forever has no realms: UI text says **"ruleset"**, never "realm".
- Addon UI font is **Expressway** (via `PathPack.Theme:ApplyFont`). Glyphs in any text drawn with it
  (settings window, PathPack windows, What's New, the debug log, which also shows `/pathpack status` lines):
  - **Safe** (used in-game): plain ASCII except `~`, plus `·` `—` `–` `›`.
  - **Missing, never use:** `→` (renders as a box); `~` (renders like a minus: "~12" read as "-12", so
    estimates say "est." instead).
  - **Unverified, avoid; use the ASCII in brackets:** `←` `‹` (<), `…` (...), `•` `●` (*), `×` (x), `÷` (/),
    `−` (-), `≥` (>=), `≤` (<=), `±` (+/-), `°` (deg), `Σ` (sum), `▯`, curly quotes `“ ” ‘ ’` (" ').
  - Game-font text (GameTooltip lines, chat) isn't affected. What's New maps changelog glyphs through
    `GLYPHS` in `PathPack/Features/WhatsNew.lua`; keep that table in step with this list.
- Every FontString needs a font **before** its first `SetText` (else "FontString:SetText(): Font not set",
  and in a client-called callback everything after it is lost). Set it with `Theme:ApplyFont` right
  after `CreateFontString`.

## Versioning and changelogs

- Patch `x.y.Z` for fixes, minor `x.Y.0` for features. Every bump gets a `CHANGELOG.md` entry in the existing
  format (`## [x.y.z]`, optional intro line, `### Added / Changed / Fixed / Removed`, `-` bullets, nested
  bullets indented by two spaces), and the `## Version:` line in the addon's `.toc` changes with it.
- Each addon's `CHANGELOG.md` is the single source of truth for the in-game **What's New** window. After
  **every** CHANGELOG edit, re-run the changelog data script so each addon's `Changelog.lua` matches:
  `powershell -ExecutionPolicy Bypass -File scripts\build-changelogs.ps1` (or `bash scripts/build-changelogs.sh`).
  Never edit `Changelog.lua` by hand.
- Don't commit or push; the user handles git.

## Tests

- `tests/` holds the offline checks (see `tests/README.md`): `cd tests && npm install` once, then
  `npm test` runs the static checks (Lua 5.1 parse, <= 200 top-level locals, <= 60 upvalues, LF) and
  every scenario against the mocked client. Run it after changing addon Lua; add or extend a scenario
  under `tests/scenarios/` for new behaviour, and register it in `tests/tools/run-all.js`.
- `tests/` is not part of any addon and never ships: each addon's `.pkgmeta` ignores `tests`, and a
  release workflow must package each addon folder on its own (as `scripts/package-addons.sh` does).
