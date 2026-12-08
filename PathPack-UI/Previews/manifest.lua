-- PathPack - UI: preview picture manifest.
--
-- Lists which profiles have a preview picture in this folder (Previews/<profileId>.tga).
-- Rewritten by the preview-sync script in Tools/ (0.7.0); don't edit it by hand. The client only
-- reads new files at startup, so a new preview shows after a client restart.
--
--   ns.previewManifest = { ["<profileId>"] = true, ... }
local _, ns = ...

ns.previewManifest = {
}
