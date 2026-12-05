# Changelog: PathPack - UI

All notable changes to PathPack - UI are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

## [0.1.0]

Skeleton release. Nothing is saved or applied yet.

### Added
- Addon `PathPack - UI` (`## RequiredDeps: PathPack`), registered with PathPack as the "UI" module.
- SavedVariables: `PathPackUI_DB` (account-wide) and `PathPackUI_CharDB` (per character), each with a `schemaVersion` (1). A migration runner runs on load. It has no steps yet, and it leaves a table saved by a newer version untouched.
- Data model stubs in `PathPackUI_DB`, all empty and documented in `Core/DB.lua`: `profiles`, `backups`, `cvarOwners`, `characterAssignments`, `registeredAddons`, `pendingApply`.
- `PathPackUI:Register(addonName, svNames)`: records which SavedVariables belong to an addon. Registrations are kept in memory only. It validates its input and raises an error at the caller's line for an empty addon name, a bad or duplicate SavedVariables name, or an empty or non-list `svNames`. Registering the same addon again replaces its entry. Also `PathPackUI:GetRegistration(addonName)` and `PathPackUI:GetRegisteredCount()`.
- **UI Profiles** page in the PathPack settings window (Interface → UI Profiles), with the empty state "No profiles yet — saving arrives in 0.2.0". It's built with PathPack's settings widget kit, so it uses the theme colors and the Expressway font. Needs PathPack with `RegisterSettingsPage`.
- `/ppui` opens the UI Profiles page. `/ppui status` prints the version, both schema versions, the registered addon count and names, and the profile count.
- `Previews/manifest.lua` (an empty list of profile ids that have a preview), loaded from the .toc.
- `Tools/` with a README describing the planned preview-sync script. `.pkgmeta` leaves `Tools/` and `Dev/` out of release packages.
