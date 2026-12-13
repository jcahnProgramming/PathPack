-- PathPack - Priest: checks for a compatible PathPack core and registers the Priest module.
-- Feature files check `ns.ok` and do nothing if the core is missing or too old.
local ADDON_NAME, ns = ...

local REQUIRED_API = 1

ns.MODULE_ID = "Priest"
ns.ok = false

local core = _G.PathPack
if type(core) ~= "table" or type(core.API_VERSION) ~= "number" or type(core.RegisterModule) ~= "function" then
	print("|cff4fa3ffPathPack - Priest|r: PathPack is not loaded. Install and enable the PathPack addon; Priest features are off until then.")
	return
end
if core.API_VERSION < REQUIRED_API then
	local msg = ("your PathPack is too old (API %d, need %d). Please update PathPack; Priest features are off until then."):format(core.API_VERSION, REQUIRED_API)
	if type(core.Print) == "function" then
		core:Print(msg, ns.MODULE_ID) -- through the core's output (and its dev log, if present)
	else
		print("|cff4fa3ffPathPack - Priest|r: " .. msg)
	end
	return
end

ns.PathPack = core
core:RegisterModule(ns.MODULE_ID, { name = "Priest", class = "PRIEST" })
ns.ok = true

-- What's New notes (Changelog.lua is generated from CHANGELOG.md; PathPack 0.7.0+). Shown only on priests.
if type(core.RegisterChangelog) == "function" and type(ns.CHANGELOG) == "table" then
	pcall(core.RegisterChangelog, core, ADDON_NAME, ns.CHANGELOG, { title = "PathPack - Priest", moduleId = ns.MODULE_ID })
end
