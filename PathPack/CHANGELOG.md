# Changelog: PathPack

All notable changes to PathPack (core) are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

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
