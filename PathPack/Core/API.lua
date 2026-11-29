-- PathPack core: public API table, shared helpers and the internal event dispatcher.
-- Everything class packs are allowed to use lives on the global `PathPack` table.
-- Internal state lives on the addon's private namespace (`ns`), shared by the core files only.
local ADDON_NAME, ns = ...

local PathPack = {}
_G.PathPack = PathPack

-- Bump only on breaking changes to the public API. Class packs check `PathPack.API_VERSION >= N`.
PathPack.API_VERSION = 1

local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
PathPack.VERSION = (getMetadata and getMetadata(ADDON_NAME, "Version")) or "dev"

ns.PathPack = PathPack
ns.ADDON_NAME = ADDON_NAME

---------------------------------------------------------------------------
-- Chat output
---------------------------------------------------------------------------
local PREFIX = "|cff4fa3ffPathPack|r"

-- Lines printed before the chat frame is ready (during login) can be lost, so they are queued
-- and flushed shortly after PLAYER_ENTERING_WORLD. See the handler at the end of this file.
ns.chatReady = (IsLoggedIn and IsLoggedIn()) and true or false
local pendingLines = {}

local function output(line)
	if ns.chatReady then
		print(line)
	else
		pendingLines[#pendingLines + 1] = line
	end
end

-- PathPack:Print(msg [, moduleId]) prints "PathPack: msg" or "PathPack (Priest): msg".
function PathPack:Print(msg, moduleId)
	local prefix = PREFIX
	if moduleId then prefix = prefix .. " |cffaaaaaa(" .. tostring(moduleId) .. ")|r" end
	output(prefix .. ": " .. tostring(msg))
end

-- PathPack:Debug(msg [, moduleId]) prints a grey debug line. Toggle with /pathpack debug.
-- On by default in 0.x versions.
function PathPack:Debug(msg, moduleId)
	if not ns:IsDebugEnabled() then return end
	local prefix = "|cff888888[PathPack debug" .. (moduleId and (" " .. tostring(moduleId)) or "") .. "]|r"
	output(prefix .. " " .. tostring(msg))
end

---------------------------------------------------------------------------
-- Secret values (Midnight-era API). Guarded so clients without it still work.
---------------------------------------------------------------------------
-- Returns true when `value` is a secret value that addon code must not inspect or compare.
function PathPack.IsSecret(value)
	if issecretvalue and issecretvalue(value) then return true end
	if canaccessvalue and not canaccessvalue(value) then return true end
	return false
end

---------------------------------------------------------------------------
-- Safe event registration. Modern clients error on unknown event names, and event names
-- differ between client generations, so registration is wrapped in pcall.
---------------------------------------------------------------------------
-- Returns true if the event was registered.
function PathPack.SafeRegisterEvent(frame, event, unit)
	local ok
	if unit then
		ok = pcall(frame.RegisterUnitEvent, frame, event, unit)
	else
		ok = pcall(frame.RegisterEvent, frame, event)
	end
	return ok
end

---------------------------------------------------------------------------
-- Internal helpers
---------------------------------------------------------------------------
-- Runs fn(...) and routes any error to the default error handler without breaking the caller.
function ns.SafeCall(fn, ...)
	if type(fn) ~= "function" then return true end
	local n, args = select("#", ...), { ... }
	return xpcall(function() return fn(unpack(args, 1, n)) end, geterrorhandler())
end

-- Tiny event dispatcher for the core files: ns:On(event, handler).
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

-- UI change listeners (settings window refreshes when registry/state changes).
local changeListeners = {}

function ns:OnChanged(fn)
	table.insert(changeListeners, fn)
end

function ns:NotifyChanged()
	for i = 1, #changeListeners do
		ns.SafeCall(changeListeners[i])
	end
end

-- Chat is ready a moment after the first PLAYER_ENTERING_WORLD; flush queued lines then.
local CHAT_READY_DELAY = 1

local function flushPending()
	ns.chatReady = true
	local lines = pendingLines
	pendingLines = {}
	for i = 1, #lines do print(lines[i]) end
end

ns:On("PLAYER_ENTERING_WORLD", function()
	if ns.chatReady then return end
	if C_Timer and C_Timer.After then
		C_Timer.After(CHAT_READY_DELAY, flushPending)
	else
		flushPending()
	end
end)
