# Tools (dev only, not packaged)

This folder is excluded from release packages (`.pkgmeta`). It holds no scripts yet.

## Planned: preview-sync script (0.7.0)

A PowerShell script that turns in-game screenshots into profile preview pictures:

1. When you save a profile, PathPack - UI hides its own frames, sets the `screenshotFormat` CVar to
   `tga` for a moment, calls `Screenshot()`, restores the CVar and the frames, and stores the capture
   time on the profile (`previewCapturedAt`).
2. The script reads the saved profiles' capture times. For each profile it finds the matching file in
   the WoW Forever `Screenshots` folder and copies it to `Previews/<profileId>.tga`.
3. It rewrites `Previews/manifest.lua` so the manifest lists every profile that has a preview
   (`ns.previewManifest = { ["<profileId>"] = true, ... }`).

The game only reads new addon files at startup, so previews show up after a client restart. Until
then the UI shows "Preview pending — restart client."
