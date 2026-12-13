-- PathPack - UI: who is this character? Name, ruleset, and the key per-character data is stored
-- under.
--
-- WoW Forever has no realms. It has rulesets (PvE, PvP, RP, RP-PvP, Hardcore) and surnames:
-- UnitNameUnmodified("player") returns the first name and the surname, and GetRealmName() is empty.
--
-- Storage key (0.2.2): per-character captures are stored under the key AceDB-3.0 MINOR 40 (the
-- newest copy installed) builds, made with the same calls:
--   RegionalUniqueNamesEnabled() -> name .. " " .. surname         ("Name Surname")
--   otherwise                    -> name .. " - " .. GetRealmName()
-- It is never read from a live database. AceDB databases don't all share one key: a newer AceDB
-- that loads later swaps in its methods but keeps each existing database's keys, so databases
-- created by an older embedded copy (AtlasLoot's MINOR 28 loads first) keep "Name - ", the same
-- for every character with that first name. Each captured database's own keys are recorded per database
-- (Character.DescribeAceDB); ones that can't tell same-named characters apart are "shared".
--
-- Ruleset: built from C_GameRules like AceDB's realm key on Forever ("Hardcore", "RP-PvP", "RP",
-- "PvP", "PvE"). Shown as "<name> · <ruleset> ruleset"; nil when the client has no rulesets.
local _, ns = ...
if not ns.ok then return end

local Character = {}
ns.Character = Character

local function call(fn, ...)
	if type(fn) ~= "function" then return false end
	return pcall(fn, ...)
end

local function nonEmpty(s)
	return type(s) == "string" and s ~= "" and s or nil
end

-- First name, surname (nil when the client has none).
function Character.Names()
	local ok, name, second = call(UnitNameUnmodified, "player")
	if not (ok and type(name) == "string") then
		ok, name, second = call(UnitName, "player")
	end
	name = ok and nonEmpty(name) or "Unknown"
	local surname
	if Character.HasSurnames() then surname = nonEmpty(second) end
	return name, surname
end

function Character.HasSurnames()
	local ok, enabled = call(RegionalUniqueNamesEnabled)
	return ok and enabled and true or false
end

-- "Name Surname" on Forever, "Name" elsewhere.
function Character.FullName()
	local name, surname = Character.Names()
	return surname and (name .. " " .. surname) or name
end

function Character.Realm()
	local ok, realm = call(GetRealmName)
	return ok and nonEmpty(realm) or nil
end

local function ruleActive(ruleName)
	local rules = Enum and Enum.GameRule
	local rule = rules and rules[ruleName]
	if rule == nil or not (C_GameRules and C_GameRules.IsGameRuleActive) then return nil end
	local ok, active = pcall(C_GameRules.IsGameRuleActive, rule)
	if not ok then return nil end
	return active and true or false
end

-- "PvE", "PvP", "RP", "RP-PvP", "Hardcore", or nil when the client has no rulesets.
function Character.Ruleset()
	local hc, rp, pvp = ruleActive("HardcoreRuleset"), ruleActive("RPRuleset"), ruleActive("PvPRuleset")
	if hc == nil and rp == nil and pvp == nil then return nil end
	if hc then return "Hardcore" end
	if rp and pvp then return "RP-PvP" end
	if rp then return "RP" end
	if pvp then return "PvP" end
	return "PvE"
end

-- Character.Display(fullName, ruleset) -> "Name Surname · PvE ruleset", or just the name.
function Character.Display(fullName, ruleset)
	fullName = fullName or "unknown character"
	return ruleset and (fullName .. " · " .. ruleset .. " ruleset") or fullName
end

-- The same for the character you're on.
function Character.CurrentDisplay()
	return Character.Display(Character.FullName(), Character.Ruleset())
end

---------------------------------------------------------------------------
-- Storage key
---------------------------------------------------------------------------
-- AceDB-3.0 MINOR 40's charKey, built the way it builds it: "Name Surname" when the client has
-- surnames, otherwise "Name - Realm"; just the name when neither a surname nor a realm exists.
local function builtKey()
	local okU, name, second = call(UnitNameUnmodified, "player")
	if not (okU and type(name) == "string") then
		okU, name, second = call(UnitName, "player")
	end
	name = okU and nonEmpty(name) or "Unknown"
	if Character.HasSurnames() then
		local surname = nonEmpty(second)
		return surname and (name .. " " .. surname) or name
	end
	local realm = Character.Realm()
	return realm and (name .. " - " .. realm) or name
end

-- Character.Key() -> PathPack - UI's storage key for per-character captures, "built".
-- Always built (never read from a live AceDB database): databases created by an older embedded
-- AceDB keep that version's key format for the whole session, and on Forever that older format
-- ("Name - ") is the same for every character with the same first name. Each captured AceDB
-- database's own keys are recorded separately (Character.DescribeAceDB).
function Character.Key()
	return builtKey(), "built"
end

-- Keys earlier versions stored per-character captures under, for migration:
--   0.2.0: UnitName .. "-" .. (GetRealmName() or "Unknown")  -> "Name-Unknown"
--   0.2.1: a live AceDB database's key, which could be the old format
--          UnitName .. " - " .. GetRealmName()               -> "Name - "
function Character.LegacyKeys()
	local ok, name = call(UnitName, "player")
	name = ok and nonEmpty(name) or "Unknown"
	local okR, realm = call(GetRealmName)
	realm = okR and type(realm) == "string" and realm or ""
	local keys = {
		name .. "-" .. (Character.Realm() or "Unknown"),
		name .. " - " .. realm,
	}
	local current = builtKey()
	local out = {}
	for _, k in ipairs(keys) do
		if k ~= current then out[#out + 1] = k end
	end
	return out
end

-- The 0.2.0 key (kept for the debug line).
function Character.LegacyKey()
	return Character.LegacyKeys()[1]
end

---------------------------------------------------------------------------
-- AceDB databases
---------------------------------------------------------------------------
-- Character.AceDB() -> the live AceDB-3.0 library and its MINOR, or nil.
function Character.AceDB()
	if not LibStub then return nil end
	local ok, lib, minor = pcall(LibStub, "AceDB-3.0", true)
	if not ok or type(lib) ~= "table" then return nil end
	return lib, minor
end

-- Character.AceDBDatabases() -> { [svTable] = db } for every top-level AceDB database.
-- Read with rawget only: AceDB's db metatable creates sections on access.
function Character.AceDBDatabases()
	local out = {}
	local lib = Character.AceDB()
	local registry = lib and rawget(lib, "db_registry")
	if type(registry) ~= "table" then return out end
	for db in pairs(registry) do
		if type(db) == "table" and rawget(db, "parent") == nil then
			local sv = rawget(db, "sv")
			if type(sv) == "table" then out[sv] = db end
		end
	end
	return out
end

-- True when a database's char key is shared by same-first-name characters: the client has surnames
-- and the key doesn't contain this character's surname (e.g. "Name - " from an older AceDB).
function Character.IsSharedKey(charKey)
	if type(charKey) ~= "string" then return false end
	local _, surname = Character.Names()
	if not surname then return false end
	return charKey:find(surname, 1, true) == nil
end

-- Character.DescribeAceDB(db) -> { char, realm, profile, profileKeyFound, profileKeyValue,
-- sharedCharKey } for one database, read now. profile is the active profile's name;
-- profileKeyFound says whether sv.profileKeys has an entry for the database's char key.
function Character.DescribeAceDB(db)
	local keys = type(db) == "table" and rawget(db, "keys")
	keys = type(keys) == "table" and keys or {}
	local sv = type(db) == "table" and rawget(db, "sv")
	local char = type(rawget(keys, "char")) == "string" and rawget(keys, "char") or nil
	local profileKeys = type(sv) == "table" and rawget(sv, "profileKeys")
	local value = (char and type(profileKeys) == "table") and rawget(profileKeys, char) or nil
	return {
		char = char,
		realm = type(rawget(keys, "realm")) == "string" and rawget(keys, "realm") or nil,
		profile = type(rawget(keys, "profile")) == "string" and rawget(keys, "profile") or nil,
		profileKeyFound = value ~= nil,
		profileKeyValue = type(value) == "string" and value or nil,
		sharedCharKey = Character.IsSharedKey(char),
	}
end

-- Character.AceDBKeyHint(charKey) -> which AceDB generation built the key, or nil.
-- Databases don't record their AceDB version; on clients with surnames, MINOR 39+ builds
-- "Name Surname" and older versions build "Name - Realm".
function Character.AceDBKeyHint(charKey)
	if not Character.HasSurnames() or type(charKey) ~= "string" then return nil end
	if charKey == builtKey() then return "AceDB MINOR 39+ format" end
	return "older AceDB format (before MINOR 39)"
end

-- Lines for /ppui debug: every name / realm / ruleset API this client has, raw.
function Character.DebugLines()
	local lines = {}
	local function show(label, fn, ...)
		if type(fn) ~= "function" then
			lines[#lines + 1] = label .. ": (not in this client)"
			return
		end
		local r = { pcall(fn, ...) }
		if not r[1] then
			lines[#lines + 1] = label .. ": error " .. tostring(r[2])
			return
		end
		local parts = {}
		for i = 2, math.max(2, #r) do
			local v = r[i]
			parts[#parts + 1] = type(v) == "string" and ("%q"):format(v) or tostring(v)
		end
		lines[#lines + 1] = label .. ": " .. table.concat(parts, ", ")
	end
	show("GetRealmName()", GetRealmName)
	show("GetNormalizedRealmName()", GetNormalizedRealmName)
	show("UnitName(\"player\")", UnitName, "player")
	show("UnitNameUnmodified(\"player\")", UnitNameUnmodified, "player")
	show("UnitFullName(\"player\")", UnitFullName, "player")
	show("RegionalUniqueNamesEnabled()", RegionalUniqueNamesEnabled)
	show("GetCurrentRegionName()", GetCurrentRegionName)
	local rules = Enum and Enum.GameRule
	for _, name in ipairs({ "HardcoreRuleset", "PvPRuleset", "RPRuleset" }) do
		local rule = rules and rules[name]
		if rule == nil or not (C_GameRules and C_GameRules.IsGameRuleActive) then
			lines[#lines + 1] = ("C_GameRules.IsGameRuleActive(Enum.GameRule.%s): (not in this client)"):format(name)
		else
			show(("C_GameRules.IsGameRuleActive(Enum.GameRule.%s = %s)"):format(name, tostring(rule)), C_GameRules.IsGameRuleActive, rule)
		end
	end
	show("C_GameRules.IsHardcoreActive()", C_GameRules and C_GameRules.IsHardcoreActive)
	local sep = Constants and Constants.CharacterNameSeparatorConsts
	lines[#lines + 1] = "Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR: "
		.. (sep and ("%q"):format(tostring(sep.CHARACTERNAME_SURNAME_SEPARATOR)) or "(not in this client)")
	lines[#lines + 1] = ("WOW_PROJECT_ID: %s (WOW_PROJECT_CAMELOT: %s)"):format(tostring(WOW_PROJECT_ID), tostring(WOW_PROJECT_CAMELOT))
	local lib, minor = Character.AceDB()
	lines[#lines + 1] = lib and ("AceDB-3.0 library: MINOR %s (the newest embedded copy; databases keep the key format of the copy that created them)"):format(tostring(minor))
		or "AceDB-3.0 library: not loaded"
	local list = ns.Discovery and ns.Discovery.AceDBList and ns.Discovery.AceDBList() or {}
	for _, item in ipairs(list) do
		local info = Character.DescribeAceDB(item.db)
		local hint = Character.AceDBKeyHint(info.char)
		lines[#lines + 1] = ("AceDB %s · %s · char %s%s · profileKeys %s · %s"):format(
			item.addon or "(unknown addon)", item.global or "(global not found)",
			info.char and ("%q"):format(info.char) or "?", hint and (" (" .. hint .. ")") or "",
			info.profileKeyFound and ("-> %q"):format(tostring(info.profileKeyValue)) or "no entry",
			info.sharedCharKey and "|cffe05a5aSHARED|r" or "OK")
	end
	if lib and #list == 0 then lines[#lines + 1] = "AceDB: no databases registered" end
	local key, source = Character.Key()
	lines[#lines + 1] = ("PathPack - UI: storage key %q (source: %s), earlier keys migrated from: %s, display %q"):format(key, source,
		table.concat((function()
			local quoted = {}
			for i, k in ipairs(Character.LegacyKeys()) do quoted[i] = ("%q"):format(k) end
			return quoted
		end)(), ", "), Character.CurrentDisplay())
	return lines
end
