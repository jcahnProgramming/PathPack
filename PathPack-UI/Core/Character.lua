-- PathPack - UI: who is this character? Name, ruleset, and the key per-character data is stored
-- under.
--
-- WoW Forever has no realms. It has rulesets (PvE, PvP, RP, RP-PvP, Hardcore) and surnames:
-- UnitNameUnmodified("player") returns the first name and the surname, and GetRealmName() is empty.
--
-- Character key: per-character captures are stored under the exact key AceDB-3.0 uses for
-- profileKeys on this client, so the 0.3.0 apply engine can point profileKeys at a profile with
-- the same key. The key is read from a live AceDB database (db.keys.char, read with rawget, so
-- AceDB's metatable never runs). Only when no AceDB database is loaded is it rebuilt with AceDB's
-- own code (AceDB-3.0 MINOR 40, the newest copy installed):
--   RegionalUniqueNamesEnabled() -> name .. " " .. surname         ("Path Vexley")
--   otherwise                    -> name .. " - " .. GetRealmName()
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

-- "Path Vexley" on Forever, "Path" elsewhere.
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

-- Character.Display(fullName, ruleset) -> "Path Vexley · PvE ruleset", or just the name.
function Character.Display(fullName, ruleset)
	fullName = fullName or "unknown character"
	return ruleset and (fullName .. " · " .. ruleset .. " ruleset") or fullName
end

-- The same for the character you're on.
function Character.CurrentDisplay()
	return Character.Display(Character.FullName(), Character.Ruleset())
end

-- The char key of a live AceDB database, or nil.
local function liveAceDBKey()
	local AceDB = LibStub and LibStub("AceDB-3.0", true)
	local registry = AceDB and rawget(AceDB, "db_registry")
	if type(registry) ~= "table" then return nil end
	for db in pairs(registry) do
		if type(db) == "table" then
			local keys = rawget(db, "keys")
			local key = type(keys) == "table" and rawget(keys, "char")
			if type(key) == "string" and key ~= "" then return key end
		end
	end
	return nil
end

-- AceDB-3.0 MINOR 40's charKey, built the same way it does.
local function builtAceDBKey()
	if Character.HasSurnames() then
		local ok, name, surname = call(UnitNameUnmodified, "player")
		if ok and type(name) == "string" then
			return surname and (name .. " " .. tostring(surname)) or name
		end
	end
	local ok, name = call(UnitNameUnmodified, "player")
	if not (ok and type(name) == "string") then ok, name = call(UnitName, "player") end
	local okRealm, realm = call(GetRealmName)
	return tostring(ok and name or "Unknown") .. " - " .. tostring(okRealm and realm or "")
end

-- Character.Key() -> key, source ("acedb" | "built").
function Character.Key()
	local live = liveAceDBKey()
	if live then return live, "acedb" end
	return builtAceDBKey(), "built"
end

-- The key PathPack - UI 0.2.0 used: UnitName .. "-" .. (GetRealmName() or "Unknown").
function Character.LegacyKey()
	local ok, name = call(UnitName, "player")
	name = ok and nonEmpty(name) or "Unknown"
	return name .. "-" .. (Character.Realm() or "Unknown")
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
	local live, built = liveAceDBKey(), builtAceDBKey()
	lines[#lines + 1] = ("AceDB char key: live %s, rebuilt %q%s"):format(live and ("%q"):format(live) or "(no AceDB db loaded)",
		built, live and (live == built and " (match)" or " |cffe05a5a(MISMATCH)|r") or "")
	local key, source = Character.Key()
	lines[#lines + 1] = ("PathPack - UI: key %q (from %s), legacy 0.2.0 key %q, display %q"):format(key, source,
		Character.LegacyKey(), Character.CurrentDisplay())
	return lines
end
