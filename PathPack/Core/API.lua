-- PathPack core: public API table, shared helpers and the internal event dispatcher.
-- Everything class packs are allowed to use lives on the global `PathPack` table.
-- Internal state lives on the addon's private namespace (`ns`), shared by the core files only.
local ADDON_NAME, ns = ...

local PathPack = {}
_G.PathPack = PathPack

-- Bump only on breaking changes to the public API. Class packs check `PathPack.API_VERSION >= N`.
-- 2 (0.3.0): RegisterBuffs (group buff engine) and PathPack.Panel.
PathPack.API_VERSION = 2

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

-- Sinks set by the unified debug log (Core/DebugLog.lua, loaded right after this file, every build):
--   ns.logSink(line, source)     every line PathPack prints to chat
--   ns.errorSink(message, stack) every error caught by ns.SafeCall
ns.logSink = nil
ns.errorSink = nil

local function sourceFor(moduleId)
	if ns.DebugLog then return ns.DebugLog.SourceFor(moduleId) end
	return "PathPack"
end

local function output(line, source)
	if ns.logSink then pcall(ns.logSink, line, source) end
	if ns.chatReady then
		print(line)
	else
		pendingLines[#pendingLines + 1] = line
	end
end

-- Raw chat line (no prefix) through the same path as Print: used by /pathpack status and help.
ns.Output = output

-- Debug and diagnosis lines go to the debug log only, never to chat; chat gets at most one pointer
-- per session ("debug log updated — /pathpack debug").
local function logDebug(msg, moduleId, tag)
	if not ns.DebugLog then return end
	ns.DebugLog.Add(sourceFor(moduleId), (tag or "") .. tostring(msg))
	ns.DebugLog.Announce()
end

-- ns:Diagnose(key, msg [, moduleId]): a one-time-per-session diagnosis line in the debug log.
local diagnosed = {}
function ns:Diagnose(key, msg, moduleId)
	if diagnosed[key] then return end
	diagnosed[key] = true
	logDebug(msg, moduleId, "diagnosis: ")
end

-- PathPack:Print(msg [, moduleId]) prints "PathPack: msg" or "PathPack (Priest): msg" to chat
-- (and the debug log).
function PathPack:Print(msg, moduleId)
	local prefix = PREFIX
	if moduleId then prefix = prefix .. " |cffaaaaaa(" .. tostring(moduleId) .. ")|r" end
	output(prefix .. ": " .. tostring(msg), sourceFor(moduleId))
end

-- PathPack:Debug(msg [, moduleId]) writes a debug line to the debug log (/pathpack debug). Source:
-- "PathPack" for the core and the General module, "PathPack - <moduleId>" otherwise.
function PathPack:Debug(msg, moduleId)
	logDebug(msg, moduleId)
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
-- Error handler for SafeCall: hands the error to the dev log (if loaded), then forwards it to the
-- current default error handler from inside the xpcall handler, so the stack is still the error's
-- stack and normal error popups / BugSack keep working. The global handler is never replaced.
local function onError(err)
	if ns.errorSink then
		local stack = debugstack and debugstack(2) or nil
		pcall(ns.errorSink, err, stack)
	end
	return geterrorhandler()(err)
end

-- Runs fn(...) and routes any error to the default error handler without breaking the caller.
function ns.SafeCall(fn, ...)
	if type(fn) ~= "function" then return true end
	local n, args = select("#", ...), { ... }
	return xpcall(function() return fn(unpack(args, 1, n)) end, onError)
end

-- ns.Protect(fn) -> a function that runs fn through ns.SafeCall (for SetScript and timers).
function ns.Protect(fn)
	return function(...) ns.SafeCall(fn, ...) end
end

-- Public for class packs (additive, API 2): the core's own protected call and wrapper.
PathPack.SafeCall = ns.SafeCall
PathPack.Protect = ns.Protect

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

-- Extra /pathpack status sections for core subsystems that aren't features (e.g. the buff engine).
-- fn() returns an array of lines.
ns.statusSections = {}

function ns:AddStatusSection(title, fn)
	table.insert(ns.statusSections, { title = title, fn = fn })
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
