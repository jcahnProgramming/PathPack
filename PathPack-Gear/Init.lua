-- PathPack - Gear: shared namespace, output, the PathPack hand-off and the event dispatcher.
--
-- PathPack is an optional dependency (## OptionalDeps: PathPack):
--   - with PathPack (API 2+): registers the "Gear" module, adds a settings page to the PathPack
--     window (UI/SettingsPage.lua) and writes every diagnostic to PathPack's unified debug log
--     under the source "PathPack - Gear" (never to chat);
--   - without it: everything still works. Settings live in a plain Blizzard options panel, and
--     diagnostics go to a small in-memory buffer that /ppgear debug prints to chat on request.
--
-- Public API (global `PathPackGear`, additive, for other PathPack addons):
--   PathPackGear.VERSION                 this addon's version from the .toc
--   PathPackGear:Evaluate(itemLink)      the tooltip result for an item (Core/Score.lua), or nil
local ADDON_NAME, ns = ...

local REQUIRED_API = 2

ns.ADDON_NAME = ADDON_NAME
ns.MODULE_ID = "Gear"
ns.LOG_SOURCE = "PathPack - Gear"
ns.CHAT_PREFIX = "|cff4fa3ffPathPack - Gear|r"
ns.TOOLTIP_PREFIX = "|cff4fa3ffPathPack-Gear:|r "

local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata

local PathPackGear = {}
_G.PathPackGear = PathPackGear
PathPackGear.VERSION = (getMetadata and getMetadata(ADDON_NAME, "Version")) or "dev"
ns.PathPackGear = PathPackGear
ns.VERSION = PathPackGear.VERSION

---------------------------------------------------------------------------
-- PathPack core (optional)
---------------------------------------------------------------------------
local core = _G.PathPack
ns.hasCore = type(core) == "table" and type(core.API_VERSION) == "number" and core.API_VERSION >= REQUIRED_API
	and type(core.RegisterModule) == "function"
ns.coreNote = nil -- why the core isn't used, for /ppgear status
if ns.hasCore then
	ns.PathPack = core
	pcall(core.RegisterModule, core, ns.MODULE_ID, { name = "Gear" })
	-- What's New notes (Changelog.lua is generated from CHANGELOG.md; PathPack 0.7.0+).
	if type(core.RegisterChangelog) == "function" and type(ns.CHANGELOG) == "table" then
		pcall(core.RegisterChangelog, core, ADDON_NAME, ns.CHANGELOG, { title = "PathPack - Gear" })
	end
elseif type(core) == "table" then
	ns.coreNote = ("PathPack is too old (API %s, need %d): using the built-in fallback"):format(tostring(core.API_VERSION), REQUIRED_API)
else
	ns.coreNote = "PathPack not installed: using the built-in fallback"
end

-- True when the PathPack core has the unified debug log (PathPack:DebugLog / OpenDebugLog).
function ns.HasDebugLog()
	return ns.hasCore and type(core.DebugLog) == "function" and type(core.OpenDebugLog) == "function"
end

---------------------------------------------------------------------------
-- Protected calls
---------------------------------------------------------------------------
if ns.hasCore and type(core.SafeCall) == "function" then
	ns.SafeCall = core.SafeCall
	ns.Protect = core.Protect
else
	local function onError(err) return geterrorhandler()(err) end
	function ns.SafeCall(fn, ...)
		if type(fn) ~= "function" then return true end
		local n, args = select("#", ...), { ... }
		return xpcall(function() return fn(unpack(args, 1, n)) end, onError)
	end
	function ns.Protect(fn)
		return function(...) ns.SafeCall(fn, ...) end
	end
end

---------------------------------------------------------------------------
-- Output
---------------------------------------------------------------------------
-- ns.Print(msg): a user-facing chat line. With PathPack it goes through PathPack:Print (chat plus
-- the debug log, "PathPack (Gear): ..."), otherwise straight to chat.
function ns.Print(msg)
	if ns.hasCore and type(core.Print) == "function" then
		core:Print(msg, ns.MODULE_ID)
	else
		print(ns.CHAT_PREFIX .. ": " .. tostring(msg))
	end
end

-- ns.Line(text): an indented chat line (status, help, lists).
function ns.Line(text)
	print("  " .. tostring(text))
end

-- Fallback diagnostics buffer (no PathPack debug log). Memory only, newest FALLBACK_MAX lines.
local FALLBACK_MAX = 300
ns.fallbackLog = {}

-- ns.Log(text): a diagnostic line. Never printed to chat.
function ns.Log(text)
	text = tostring(text)
	if ns.HasDebugLog() then
		core:DebugLog(ns.LOG_SOURCE, text)
		return
	end
	local log = ns.fallbackLog
	for part in (text .. "\n"):gmatch("(.-)\r?\n") do
		log[#log + 1] = date("%H:%M:%S") .. " " .. part
	end
	while #log > FALLBACK_MAX do table.remove(log, 1) end
end

-- ns.LogOnce(key, text): a diagnostic line logged at most once per session for `key`.
local loggedOnce = {}
function ns.LogOnce(key, text)
	if loggedOnce[key] then return end
	loggedOnce[key] = true
	ns.Log(text)
end

-- ns.OpenLog(): opens the debug log filtered to this addon. Returns false without PathPack.
function ns.OpenLog()
	if not ns.HasDebugLog() then return false end
	core:OpenDebugLog(ns.LOG_SOURCE)
	return true
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
-- ns:On(event, handler(event, ...)). Registration is wrapped in pcall: modern clients error on
-- event names they don't have, and event names differ between client generations.
local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns:On(event, handler)
	if not handlers[event] then
		if not pcall(eventFrame.RegisterEvent, eventFrame, event) then
			ns.LogOnce("event:" .. event, ("event %s doesn't exist on this client; not listening for it"):format(event))
			return false
		end
		handlers[event] = {}
	end
	table.insert(handlers[event], handler)
	return true
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
	local list = handlers[event]
	if not list then return end
	for i = 1, #list do
		ns.SafeCall(list[i], event, ...)
	end
end)

-- Change listeners: ns:OnChanged(fn(reason)), ns:NotifyChanged(reason). Reasons: "preset",
-- "settings", "gear" (equipment, level, talents, skills). The score cache and the settings page
-- listen.
local changeListeners = {}

function ns:OnChanged(fn)
	changeListeners[#changeListeners + 1] = fn
end

function ns:NotifyChanged(reason)
	for i = 1, #changeListeners do
		ns.SafeCall(changeListeners[i], reason)
	end
end

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
function ns.FormatVersion(v)
	if v == nil then return "dev" end
	v = strtrim(tostring(v)):gsub("^[vV]%s*", "")
	if v == "" then return "dev" end
	return "v" .. v
end

-- "12", "12.5", "-3" (no trailing ".0").
function ns.FormatNumber(n)
	if n == math.floor(n) then return ("%d"):format(n) end
	return (("%.1f"):format(n))
end

function ns.PlayerClass()
	local _, classFile = UnitClass("player")
	return classFile
end
