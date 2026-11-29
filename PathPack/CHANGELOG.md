# Changelog: PathPack

All notable changes to PathPack (core) are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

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
