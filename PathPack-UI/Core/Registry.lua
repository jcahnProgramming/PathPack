-- PathPack - UI: addon registration API.
--
-- PathPackUI:Register(addonName, svNames) tells PathPack - UI which SavedVariables belong to an
-- addon, so the snapshot engine (0.2.0) can include them in profiles. PathPack and the other
-- PathPack addons call it themselves; other addons are tracked from their .toc later.
--
--   PathPackUI:Register("PathPack", { "PathPackDB", "PathPackCharDB" })
--   PathPackUI:Register("MyAddon", "MyAddonDB")     -- a single name is fine too
--
-- addonName: the addon's folder name (as in its .toc file name), non-empty string.
-- svNames:   one SavedVariables global name, or a list of them. Each must be a valid Lua
--            identifier, and a list can't be empty or repeat a name.
-- Returns the stored registration { addonName, svNames = { ... }, registeredAt }. Invalid input
-- raises an error at the caller's line. Registering the same addon again replaces its entry.
--
-- 0.1.0 keeps registrations in memory only (ns.registrations); nothing is snapshotted yet.
-- An addon that registers itself should list `## OptionalDeps: PathPack-UI` and check that
-- PathPackUI exists before calling.
local _, ns = ...
if not ns.ok then return end

local PathPackUI = ns.PathPackUI

ns.registrations = {}      -- [addonName] = registration
ns.registrationOrder = {}  -- addon names in first-registration order

local function isIdentifier(s)
	return type(s) == "string" and s:match("^[%a_][%w_]*$") ~= nil
end

-- Returns the names as a fresh list, or nil and an error message.
local function normalizeSVNames(svNames)
	if type(svNames) == "string" then svNames = { svNames } end
	if type(svNames) ~= "table" then
		return nil, "svNames must be a SavedVariables name or a list of them"
	end
	local list, seen = {}, {}
	for i, name in ipairs(svNames) do
		if not isIdentifier(name) then
			return nil, ("svNames[%d] (%s) is not a valid SavedVariables name"):format(i, tostring(name))
		end
		if seen[name] then
			return nil, ("svNames lists %q twice"):format(name)
		end
		seen[name] = true
		list[#list + 1] = name
	end
	for key in pairs(svNames) do
		if type(key) ~= "number" or key < 1 or key > #list or key % 1 ~= 0 then
			return nil, "svNames must be a list (array), not a table with other keys"
		end
	end
	if #list == 0 then return nil, "svNames can't be empty" end
	return list
end

local USAGE = "PathPackUI:Register(addonName, svNames): "

function PathPackUI:Register(addonName, svNames)
	if type(addonName) ~= "string" or addonName:match("^%s*$") then
		error(USAGE .. "addonName must be a non-empty string", 2)
	end
	local list, err = normalizeSVNames(svNames)
	if not list then error(USAGE .. err, 2) end
	local replaced = ns.registrations[addonName] ~= nil
	if not replaced then
		ns.registrationOrder[#ns.registrationOrder + 1] = addonName
	end
	local registration = {
		addonName = addonName,
		svNames = list,
		registeredAt = time and time() or 0,
	}
	ns.registrations[addonName] = registration
	ns.Debug(("%s %s (%s)."):format(replaced and "Re-registered" or "Registered", addonName, table.concat(list, ", ")))
	return registration
end

-- PathPackUI:GetRegistration(addonName) -> a copy of the registration, or nil.
function PathPackUI:GetRegistration(addonName)
	local r = ns.registrations[addonName]
	if not r then return nil end
	local copy = { addonName = r.addonName, registeredAt = r.registeredAt, svNames = {} }
	for i, name in ipairs(r.svNames) do copy.svNames[i] = name end
	return copy
end

-- PathPackUI:GetRegisteredCount() -> number of registered addons.
function PathPackUI:GetRegisteredCount()
	return #ns.registrationOrder
end
