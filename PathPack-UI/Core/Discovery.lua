-- PathPack - UI: discovery. Builds the list of capturable addons and their SavedVariables globals.
--
-- Sources, strongest first (a global claimed by two sources keeps the stronger one's addon and
-- account / per-character classification):
--   1. The .toc fields SavedVariables / SavedVariablesPerCharacter read at runtime with
--      C_AddOns.GetAddOnMetadata, when the client exposes them. Probed once on PathPack - UI's own
--      .toc (it must return "PathPackUI_DB"); /ppui status shows the result.
--   2. PathPackUI:Register calls (this session's and the ones remembered in PathPackUI_DB).
--   3. The shipped table Data/KnownAddons.lua.
--   4. AceDB-3.0's registry: every top-level AceDB database's raw SavedVariables table, matched to
--      its global name. Unknown ones are attributed to the loaded addon whose folder name starts
--      the global name (BigWigs3DB -> BigWigs), or listed under the global's own name.
--   5. Globals the player added with "+ Add global" (PathPackUI_DB.snapshot.extraGlobals).
--
-- Only addons that are loaded and have at least one global that exists and is a table are listed.
-- PathPack - UI's own SavedVariables are never captured (profiles would contain themselves).
--
-- Each entry: { name, title, version, isAceDB, aceDB = { [global] = true }, defaultOff, kind,
--   sv = { account-wide globals }, perChar = { per-character globals }, custom = { [global] = true },
--   pseudo = true when no loaded addon owns it (listed under the global's name),
--   sources = { metadata, registry, known, acedb, custom = true } }
local _, ns = ...
if not ns.ok then return end

local AddOns = C_AddOns or {}
local getMetadata = AddOns.GetAddOnMetadata or GetAddOnMetadata
local getNumAddOns = AddOns.GetNumAddOns or GetNumAddOns
local getAddOnInfo = AddOns.GetAddOnInfo or GetAddOnInfo
local isAddOnLoaded = AddOns.IsAddOnLoaded or IsAddOnLoaded

local SELF_GLOBALS = { PathPackUI_DB = true, PathPackUI_CharDB = true }
local DEFAULT_OFF = { WeakAuras = true }

-- Source ranks: a higher rank decides the owner and the account / per-character classification.
local RANK_METADATA = 5
local RANK_REGISTRY_FULL = 4 -- registration that lists perCharSVNames (or none needed)
local RANK_KNOWN = 3
local RANK_REGISTRY = 2      -- registration without perCharSVNames: classification is a guess
local RANK_ACEDB = 1
local RANK_CUSTOM = 0

local Discovery = {}
ns.Discovery = Discovery

local cache        -- last result, cleared by Invalidate
local loggedIn = IsLoggedIn and IsLoggedIn() or false

---------------------------------------------------------------------------
-- Runtime .toc metadata probe
---------------------------------------------------------------------------
local metadataMode, metadataDetail -- "runtime" | "fallback", text

local function probeMetadata()
	if metadataMode then return metadataMode == "runtime" end
	if not getMetadata then
		metadataMode, metadataDetail = "fallback", "no GetAddOnMetadata in this client"
		return false
	end
	local ok, value = pcall(getMetadata, ns.ADDON_NAME, "SavedVariables")
	local okChar, charValue = pcall(getMetadata, ns.ADDON_NAME, "SavedVariablesPerCharacter")
	if ok and type(value) == "string" and value:find("PathPackUI_DB", 1, true) then
		metadataMode = "runtime"
		metadataDetail = (okChar and type(charValue) == "string" and charValue:find("PathPackUI_CharDB", 1, true))
			and "GetAddOnMetadata returns SavedVariables and SavedVariablesPerCharacter"
			or "GetAddOnMetadata returns SavedVariables (per-character field: not returned)"
	else
		metadataMode = "fallback"
		if not ok then
			metadataDetail = "GetAddOnMetadata(\"SavedVariables\") raised an error: " .. tostring(value)
		else
			metadataDetail = "GetAddOnMetadata(\"SavedVariables\") returned " .. (value == nil and "nil" or ("%q"):format(tostring(value)))
		end
	end
	ns.Debug(("SavedVariables discovery: %s (%s)."):format(metadataMode, metadataDetail))
	return metadataMode == "runtime"
end

-- Discovery.GetMetadataMode() -> "runtime" | "fallback" | nil (not probed yet), detail text.
function Discovery.GetMetadataMode()
	return metadataMode, metadataDetail
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function parseNames(text)
	local list = {}
	if type(text) ~= "string" then return list end
	for name in text:gmatch("[%a_][%w_]*") do list[#list + 1] = name end
	return list
end

local function metadata(addon, field)
	if not getMetadata then return nil end
	local ok, value = pcall(getMetadata, addon, field)
	if ok and type(value) == "string" and value ~= "" then return value end
	return nil
end

local function stripCodes(text)
	return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function isLoaded(addon)
	if not isAddOnLoaded then return false end
	local ok, loaded = pcall(isAddOnLoaded, addon)
	return ok and loaded and true or false
end

-- name -> { title } for every addon the client knows; plus the list of loaded names.
local function scanAddOns()
	local info, loadedNames = {}, {}
	local okN, n = pcall(getNumAddOns or function() return 0 end)
	n = okN and tonumber(n) or 0
	for i = 1, n do
		local ok, name, title = pcall(getAddOnInfo, i)
		if ok and type(name) == "string" then
			info[name] = { title = (type(title) == "string" and title ~= "") and stripCodes(title) or name }
			if isLoaded(name) then loadedNames[#loadedNames + 1] = name end
		end
	end
	return info, loadedNames
end

local function normalized(s)
	return (s:lower():gsub("[^%w]", ""))
end

-- The loaded addon whose folder name (letters and digits only) starts the global's name, longest
-- match first. nil when none does.
local function guessOwner(global, loadedNames)
	local g = normalized(global)
	local best, bestLen = nil, 0
	for _, name in ipairs(loadedNames) do
		local n = normalized(name)
		if #n >= 3 and #n > bestLen and g:sub(1, #n) == n then best, bestLen = name, #n end
	end
	return best
end

-- Raw SavedVariables tables of every top-level AceDB-3.0 database: { [svTable] = true }.
-- Read with rawget only: AceDB's db metatable creates sections on access.
local function aceDBTables()
	local set = {}
	local AceDB = LibStub and LibStub("AceDB-3.0", true)
	local registry = AceDB and rawget(AceDB, "db_registry")
	if type(registry) ~= "table" then return set, false end
	for db in pairs(registry) do
		if type(db) == "table" and rawget(db, "parent") == nil then
			local sv = rawget(db, "sv")
			if type(sv) == "table" then set[sv] = true end
		end
	end
	return set, true
end

-- "data" for content databases (Data/KnownAddons.lua kind), else nil.
function Discovery.Kind(addon)
	local known = ns.KnownAddons and ns.KnownAddons[addon]
	return known and known.kind or nil
end

-- Unticked until the player ticks it: WeakAuras (size) and data addons.
function Discovery.IsDefaultOff(addon)
	local known = ns.KnownAddons and ns.KnownAddons[addon]
	return DEFAULT_OFF[addon] or (known and (known.defaultOff or known.kind == "data")) or false
end

---------------------------------------------------------------------------
-- Build
---------------------------------------------------------------------------
local function build()
	local useMetadata = probeMetadata()
	local addonInfo, loadedNames = scanAddOns()
	local db = ns:GetDB()

	-- claims[global] = { addon, perChar, rank, source, pseudo }
	local claims = {}
	local function claim(addon, global, perChar, rank, source, pseudo)
		if type(global) ~= "string" or SELF_GLOBALS[global] then return end
		local current = claims[global]
		if current and current.rank >= rank then
			if current.addon == addon then current.sources[source] = true end
			return
		end
		claims[global] = { addon = addon, perChar = perChar and true or false, rank = rank, pseudo = pseudo,
			sources = { [source] = true } }
	end

	-- 1. Runtime .toc metadata
	if useMetadata then
		for _, addon in ipairs(loadedNames) do
			for _, g in ipairs(parseNames(metadata(addon, "SavedVariables"))) do claim(addon, g, false, RANK_METADATA, "metadata") end
			for _, g in ipairs(parseNames(metadata(addon, "SavedVariablesPerCharacter"))) do claim(addon, g, true, RANK_METADATA, "metadata") end
		end
	end

	-- 2. Registrations: this session's, then remembered ones not re-registered yet.
	local function claimRegistration(addon, r)
		if type(r) ~= "table" then return end
		local rank = r.perCharSVNames and RANK_REGISTRY_FULL or RANK_REGISTRY
		for _, g in ipairs(type(r.svNames) == "table" and r.svNames or {}) do claim(addon, g, false, rank, "registry") end
		for _, g in ipairs(type(r.perCharSVNames) == "table" and r.perCharSVNames or {}) do claim(addon, g, true, rank, "registry") end
	end
	for _, addon in ipairs(ns.registrationOrder or {}) do claimRegistration(addon, ns.registrations[addon]) end
	if db then
		for addon, r in pairs(db.registeredAddons) do
			if not (ns.registrations and ns.registrations[addon]) then claimRegistration(addon, r) end
		end
	end

	-- 3. Known addons table
	for addon, known in pairs(ns.KnownAddons or {}) do
		for _, g in ipairs(known.sv or {}) do claim(addon, g, false, RANK_KNOWN, "known") end
		for _, g in ipairs(known.perChar or {}) do claim(addon, g, true, RANK_KNOWN, "known") end
	end

	-- 4. AceDB registry: flag known globals, find names for the rest.
	local aceSet, aceAvailable = aceDBTables()
	local aceGlobals = {} -- [global] = true
	local unresolved = {}
	for sv in pairs(aceSet) do unresolved[sv] = true end
	for g in pairs(claims) do
		local value = _G[g]
		if type(value) == "table" and aceSet[value] then
			aceGlobals[g] = true
			unresolved[value] = nil
		end
	end
	if next(unresolved) then
		-- One pass over _G for the databases no other source named.
		for k, v in pairs(_G) do
			if type(v) == "table" and unresolved[v] and type(k) == "string" and k:match("^[%a_][%w_]*$") and not SELF_GLOBALS[k] then
				unresolved[v] = nil
				aceGlobals[k] = true
				local owner = guessOwner(k, loadedNames)
				claim(owner or k, k, false, RANK_ACEDB, "acedb", owner == nil)
			end
		end
	end

	-- 5. Globals the player added
	if db then
		for g in pairs(db.snapshot.extraGlobals) do
			if type(g) == "string" then
				local owner = guessOwner(g, loadedNames)
				claim(owner or g, g, false, RANK_CUSTOM, "custom", owner == nil)
			end
		end
	end

	-- Group into entries; keep only loaded addons (or ownerless globals) with real table globals.
	local byName, list = {}, {}
	local skipped = { notLoaded = 0, notTable = 0 }
	for g, c in pairs(claims) do
		local loaded = c.pseudo or isLoaded(c.addon)
		if not loaded then
			skipped.notLoaded = skipped.notLoaded + 1
		elseif type(_G[g]) ~= "table" then
			skipped.notTable = skipped.notTable + 1
		else
			local e = byName[c.addon]
			if not e then
				local info = addonInfo[c.addon]
				e = {
					name = c.addon,
					title = info and info.title or c.addon,
					version = (not c.pseudo) and metadata(c.addon, "Version") or nil,
					pseudo = c.pseudo or nil,
					defaultOff = Discovery.IsDefaultOff(c.addon),
					kind = Discovery.Kind(c.addon),
					isAceDB = false,
					aceDB = {},
					sv = {},
					perChar = {},
					custom = {},
					sources = {},
				}
				byName[c.addon] = e
				list[#list + 1] = e
			end
			if c.perChar then e.perChar[#e.perChar + 1] = g else e.sv[#e.sv + 1] = g end
			if aceGlobals[g] then
				e.aceDB[g] = true
				e.isAceDB = true
			end
			if c.sources.custom then e.custom[g] = true end
			for source in pairs(c.sources) do e.sources[source] = true end
		end
	end
	for _, e in ipairs(list) do
		table.sort(e.sv)
		table.sort(e.perChar)
	end
	table.sort(list, function(a, b)
		local ta, tb = a.title:lower(), b.title:lower()
		if ta ~= tb then return ta < tb end
		return a.name < b.name
	end)

	return {
		list = list,
		byName = byName,
		metadataMode = metadataMode,
		aceDBAvailable = aceAvailable,
		skipped = skipped,
		builtAt = GetTime and GetTime() or 0,
	}
end

-- Discovery.Get() -> the discovery result (cached until something changes), or nil before login,
-- when not every addon has loaded yet.
function Discovery.Get()
	if not loggedIn then return nil end
	if not cache then
		local ok, result = ns.SafeCall(build)
		if not ok then return nil end
		cache = result
	end
	return cache
end

function Discovery.Invalidate()
	cache = nil
end
ns.InvalidateDiscovery = Discovery.Invalidate

-- Discovery.Count() -> number of detected addons (0 before login).
function Discovery.Count()
	local d = Discovery.Get()
	return d and #d.list or 0
end

---------------------------------------------------------------------------
-- Checklist choices (remembered account-wide)
---------------------------------------------------------------------------
function Discovery.IsChosen(entry)
	local db = ns:GetDB()
	local choice = db and db.snapshot.choices[entry.name]
	if type(choice) == "boolean" then return choice end
	return not entry.defaultOff
end

-- Every choice the player makes is stored (from 0.2.1), so a later change of an addon's default
-- never overrides it. Addons the player hasn't touched follow their default.
function Discovery.SetChosen(addon, on)
	local db = ns:GetDB()
	if not db then return end
	db.snapshot.choices[addon] = on and true or false
end

-- Discovery.GetChosen() -> list of chosen entries.
function Discovery.GetChosen()
	local d = Discovery.Get()
	local out = {}
	if not d then return out end
	for _, e in ipairs(d.list) do
		if Discovery.IsChosen(e) then out[#out + 1] = e end
	end
	return out
end

---------------------------------------------------------------------------
-- "+ Add global"
---------------------------------------------------------------------------
-- Discovery.AddGlobal(name) -> true, or false and a message.
function Discovery.AddGlobal(name)
	local db = ns:GetDB()
	if not db then return false, "SavedVariables aren't loaded yet." end
	name = strtrim(tostring(name or ""))
	if name == "" then return false, "Type the name of a global table first." end
	if not name:match("^[%a_][%w_]*$") then return false, ("%q isn't a valid global name."):format(name) end
	if SELF_GLOBALS[name] then return false, "PathPack - UI's own SavedVariables can't be captured." end
	if type(_G[name]) ~= "table" then return false, ("There's no global table named %s right now."):format(name) end
	local d = Discovery.Get()
	if d then
		for _, e in ipairs(d.list) do
			for _, list in ipairs({ e.sv, e.perChar }) do
				for _, g in ipairs(list) do
					if g == name then return false, ("%s is already captured with %s."):format(name, e.title) end
				end
			end
		end
	end
	db.snapshot.extraGlobals[name] = true
	Discovery.Invalidate()
	return true
end

function Discovery.RemoveGlobal(name)
	local db = ns:GetDB()
	if not db then return end
	db.snapshot.extraGlobals[name] = nil
	Discovery.Invalidate()
end

---------------------------------------------------------------------------
-- Cache invalidation
---------------------------------------------------------------------------
ns:On("PLAYER_LOGIN", function()
	loggedIn = true
	Discovery.Invalidate()
end)

-- A load-on-demand addon loading later can add globals.
ns:On("ADDON_LOADED", function()
	if loggedIn then Discovery.Invalidate() end
end)

---------------------------------------------------------------------------
-- AceDB databases with their owners (0.2.2, /ppui debug)
---------------------------------------------------------------------------
-- Discovery.AceDBList() -> { { db, sv, global, addon }, ... } for every top-level AceDB database,
-- sorted by addon then global. addon / global are nil when no source names them.
function Discovery.AceDBList()
	local dbs = ns.Character.AceDBDatabases()
	local found = {}
	local d = Discovery.Get()
	if d then
		for _, e in ipairs(d.list) do
			for _, list in ipairs({ e.sv, e.perChar }) do
				for _, g in ipairs(list) do
					local t = _G[g]
					if type(t) == "table" and dbs[t] and not found[t] then found[t] = { global = g, addon = e.name } end
				end
			end
		end
	end
	local missing = false
	for sv in pairs(dbs) do
		if not found[sv] then missing = true break end
	end
	if missing then
		for k, v in pairs(_G) do
			if type(v) == "table" and dbs[v] and not found[v] and type(k) == "string" then found[v] = { global = k } end
		end
	end
	local out = {}
	for sv, db in pairs(dbs) do
		local f = found[sv] or {}
		out[#out + 1] = { db = db, sv = sv, global = f.global, addon = f.addon }
	end
	table.sort(out, function(a, b)
		local aa, ab = (a.addon or "~"):lower(), (b.addon or "~"):lower()
		if aa ~= ab then return aa < ab end
		return (a.global or "~") < (b.global or "~")
	end)
	return out
end
