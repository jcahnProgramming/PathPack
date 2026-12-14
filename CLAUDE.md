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
- Every addon has two identical .toc files: `<Addon>_Forever.toc` (WoW Forever loads it first; WowUp's
  Hub reads the suffix) and the plain `<Addon>.toc` fallback. Edit both the same way (or edit one and copy
  it over the other). `tests` (npm test) and `scripts/package-release.ps1` fail if they differ.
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
- `tests/` is not part of any addon and never ships: each addon's `.pkgmeta` ignores `tests`, and the
  release build (`scripts/package-release.ps1`) packages each addon folder on its own and fails if `tests`
  would be in the zip.

## Releasing

Players install one GitHub release zip with all four addons (WowUp: Install from URL with the repo link).
`.github/workflows/release.yml` builds and publishes it when a tag `v*` is pushed. The build is
`scripts/package-release.ps1`, the same script that builds it locally.

1. Bump each changed addon's `## Version:` and add its `CHANGELOG.md` entry (see Versioning above), then run
   `powershell -ExecutionPolicy Bypass -File scripts\build-changelogs.ps1`.
2. Commit and push. Optional before tagging: `powershell -ExecutionPolicy Bypass -File
   scripts\package-release.ps1` and inspect `.release\` (it packages the committed `HEAD`, not edits), or
   do a dry run (below).
3. Tag `v<PathPack core version>` (the `## Version:` in `PathPack/PathPack_Forever.toc`) and push the tag, e.g.
   `git tag v0.7.1` then `git push origin v0.7.1`. The workflow builds, checks and publishes
   "PathPack v0.7.1".
- **Every release needs a new tag that matches the core version.** A release with only sub-addon changes
  still bumps the core's patch version, with a one-line core CHANGELOG entry such as
  "Bundles PathPack-Priest 0.8.2.", so the tag stays unique and matches (the workflow warns on a mismatch).
- A tag that already has a release fails the job. Never reuse or move a tag.
- Dry run: Actions tab > Release > Run workflow. It builds and checks the zip and uploads it as a workflow
  artifact, without publishing anything.
- Never ship `tests/`, `scripts/`, `.github/`, `.previews/`, `CLAUDE.md` or an addon's `.pkgmeta` ignore
  paths. The build checks this and fails if any of them would be in the zip.
- The release has `PathPack-<tag>-forever.zip` and `release.json` (flavor `forever`, interface 16001). WowUp
  maps its WoW Forever client to the `forever` flavor; without `release.json` it only takes a zip whose
  name ends in `-forever.zip` or `-camelot.zip`. Keep both.
