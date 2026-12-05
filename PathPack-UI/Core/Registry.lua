-- PathPack - UI: addon registration API.
--
-- PathPackUI:Register(addonName, svNames [, perCharSVNames]) tells PathPack - UI which
-- SavedVariables belong to an addon, so the snapshot engine includes them in profiles even when
-- the client can't report them (see Core/Discovery.lua). PathPack and the other PathPack addons
-- call it themselves.
--
--   PathPackUI:Register("PathPack", "PathPackDB", "PathPackCharDB")
--   PathPackUI:Register("MyAddon", { "MyAddonDB", "MyAddonMinimapDB" })
--
-- addonName:      the addon's folder name (as in its .toc file name), non-empty string.
-- svNames:        one account-wide SavedVariables global name, or a list of them. Each must be a
--                 valid Lua identifier, and a list can't be empty or repeat a name.
-- perCharSVNames: optional (0.2.0): the same for SavedVariablesPerCharacter. Without it every
--                 name counts as account-wide unless the .toc or Data/KnownAddons.lua says otherwise.
-- Returns the stored registration { addonName, svNames, perCharSVNames, registeredAt }. Invalid
-- input raises an error at the caller's line. Registering the same addon again replaces its entry.
--
-- Registrations are kept in memory (ns.registrations) and, from 0.2.0, in
-- PathPackUI_DB.registeredAddons, so an addon that registered once is still known in a session where
-- it registers late. An addon that registers itself should list `## OptionalDeps: PathPack-UI` and
-- check that PathPackUI exists before calling.
local _, ns = ...
if not ns.ok then return end

local PathPackUI = ns.PathPackUI

ns.registrations = {}      -- [addonName] = registration
ns.registrationOrder = {}  -- addon names in first-registration order

local function isIdentifier(s)
	return type(s) == "string" and s:match("^[%a_][%w_]*$") ~= nil
end

-- Returns the names as a fresh list, or nil and an error message.
local function normalizeSVNames(svNames, label)
	if type(svNames) == "string" then svNames = { svNames } end
	if type(svNames) ~= "table" then
		return nil, label .. " must be a SavedVariables name or a list of them"
	end
	local list, seen = {}, {}
	for i, name in ipairs(svNames) do
		if not isIdentifier(name) then
			return nil, ("%s[%d] (%s) is not a valid SavedVariables name"):format(label, i, tostring(name))
		end
		if seen[name] then
			return nil, ("%s lists %q twice"):format(label, name)
		end
		seen[name] = true
		list[#list + 1] = name
	end
	for key in pairs(svNames) do
		if type(key) ~= "number" or key < 1 or key > #list or key % 1 ~= 0 then
			return nil, label .. " must be a list (array), not a table with other keys"
		end
	end
	if #list == 0 then return nil, label .. " can't be empty" end
	return list
end

local USAGE = "PathPackUI:Register(addonName, svNames [, perCharSVNames]): "

local function copyList(list)
	if not list then return nil end
	local out = {}
	for i, name in ipairs(list) do out[i] = name end
	return out
end

local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata

-- Writes one registration into PathPackUI_DB.registeredAddons (once SavedVariables are loaded).
local function persist(r)
	local db = ns:GetDB()
	if not db then return end
	local version
	if getMetadata then
		local ok, v = pcall(getMetadata, r.addonName, "Version")
		if ok and type(v) == "string" then version = v end
	end
	db.registeredAddons[r.addonName] = {
		svNames = copyList(r.svNames),
		perCharSVNames = copyList(r.perCharSVNames),
		lastSeenVersion = version,
	}
end

function PathPackUI:Register(addonName, svNames, perCharSVNames)
	if type(addonName) ~= "string" or addonName:match("^%s*$") then
		error(USAGE .. "addonName must be a non-empty string", 2)
	end
	local list, err = normalizeSVNames(svNames, "svNames")
	if not list then error(USAGE .. err, 2) end
	local perChar
	if perCharSVNames ~= nil then
		perChar, err = normalizeSVNames(perCharSVNames, "perCharSVNames")
		if not perChar then error(USAGE .. err, 2) end
		for _, name in ipairs(perChar) do
			for _, other in ipairs(list) do
				if other == name then error(USAGE .. ("%q is in both svNames and perCharSVNames"):format(name), 2) end
			end
		end
	end
	local replaced = ns.registrations[addonName] ~= nil
	if not replaced then
		ns.registrationOrder[#ns.registrationOrder + 1] = addonName
	end
	local registration = {
		addonName = addonName,
		svNames = list,
		perCharSVNames = perChar,
		registeredAt = time and time() or 0,
	}
	ns.registrations[addonName] = registration
	persist(registration)
	if ns.InvalidateDiscovery then ns.InvalidateDiscovery() end
	ns.Debug(("%s %s (%s%s)."):format(replaced and "Re-registered" or "Registered", addonName, table.concat(list, ", "),
		perChar and ("; per character: " .. table.concat(perChar, ", ")) or ""))
	return registration
end

-- PathPackUI:GetRegistration(addonName) -> a copy of the registration, or nil.
function PathPackUI:GetRegistration(addonName)
	local r = ns.registrations[addonName]
	if not r then return nil end
	return {
		addonName = r.addonName,
		registeredAt = r.registeredAt,
		svNames = copyList(r.svNames),
		perCharSVNames = copyList(r.perCharSVNames),
	}
end

-- Registrations made before SavedVariables loaded are written once they are.
ns:On("ADDON_LOADED", function(_, name)
	if name ~= ns.ADDON_NAME then return end
	for _, addonName in ipairs(ns.registrationOrder) do persist(ns.registrations[addonName]) end
end)

-- PathPackUI:GetRegisteredCount() -> number of registered addons.
function PathPackUI:GetRegisteredCount()
	return #ns.registrationOrder
end
