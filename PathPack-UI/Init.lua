-- PathPack - UI: checks for a compatible PathPack core, creates the public PathPackUI table and
-- registers the "UI" module. Every other file checks `ns.ok` and does nothing if the core is
-- missing or too old.
--
-- Public API (global `PathPackUI`, for PathPack and the other PathPack addons):
--   PathPackUI.VERSION                       this addon's version from the .toc
--   PathPackUI:Register(addonName, svNames [, perCharSVNames])  Core/Registry.lua
--
-- Load order (note for the 0.3.0 apply engine): `## RequiredDeps: PathPack` makes this addon load
-- right after PathPack, and the client loads the rest roughly alphabetically. So every addon that
-- sorts before "PathPack" (Bartender4, Details, ElvUI, ...) has already fired ADDON_LOADED and read
-- its SavedVariables before PathPack - UI runs. Patching a non-AceDB addon's SV global on its
-- ADDON_LOADED therefore needs an early loader (for example a tiny dependency-free addon that
-- sorts first, like "!PathPackUI-Loader"); see README.md, "Load order".
local ADDON_NAME, ns = ...

local REQUIRED_API = 2

ns.MODULE_ID = "UI"
ns.ADDON_NAME = ADDON_NAME
ns.ok = false

local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata

local PathPackUI = {}
_G.PathPackUI = PathPackUI
PathPackUI.VERSION = (getMetadata and getMetadata(ADDON_NAME, "Version")) or "dev"
ns.PathPackUI = PathPackUI

local core = _G.PathPack
if type(core) ~= "table" or type(core.API_VERSION) ~= "number" or type(core.RegisterModule) ~= "function" then
	print("|cff4fa3ffPathPack - UI|r: PathPack is not loaded. Install and enable the PathPack addon; UI profiles are off until then.")
	return
end
if core.API_VERSION < REQUIRED_API then
	local msg = ("your PathPack is too old (API %d, need %d). Please update PathPack; UI profiles are off until then."):format(core.API_VERSION, REQUIRED_API)
	if type(core.Print) == "function" then
		core:Print(msg, ns.MODULE_ID)
	else
		print("|cff4fa3ffPathPack - UI|r: " .. msg)
	end
	return
end

ns.PathPack = core
core:RegisterModule(ns.MODULE_ID, { name = "UI Profiles" })
ns.ok = true

-- What's New notes (Changelog.lua is generated from CHANGELOG.md; PathPack 0.7.0+).
if type(core.RegisterChangelog) == "function" and type(ns.CHANGELOG) == "table" then
	pcall(core.RegisterChangelog, core, ADDON_NAME, ns.CHANGELOG, { title = "PathPack - UI" })
end

---------------------------------------------------------------------------
-- Helpers shared by this addon's files
---------------------------------------------------------------------------
ns.SafeCall = core.SafeCall or function(fn, ...) return pcall(fn, ...) end
ns.Protect = core.Protect or function(fn) return fn end

function ns.Print(msg)
	core:Print(msg, ns.MODULE_ID)
end

-- Diagnostics: with a PathPack that has the unified debug log they go there (source
-- "PathPack - UI"), never to chat; an older PathPack prints them as its debug lines.
function ns.Debug(msg)
	core:Debug(msg, ns.MODULE_ID)
end

ns.LOG_SOURCE = "PathPack - UI"

-- True when the PathPack core has the unified debug log (PathPack:DebugLog / OpenDebugLog).
function ns.HasDebugLog()
	return type(core.DebugLog) == "function" and type(core.OpenDebugLog) == "function"
end

-- Tiny event dispatcher for this addon's files: ns:On(event, handler(event, ...)).
local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns:On(event, handler)
	if not handlers[event] then
		handlers[event] = {}
		eventFrame:RegisterEvent(event)
	end
	table.insert(handlers[event], handler)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
	local list = handlers[event]
	if not list then return end
	for i = 1, #list do
		ns.SafeCall(list[i], event, ...)
	end
end)
