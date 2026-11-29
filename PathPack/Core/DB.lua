-- PathPack core: per-character saved state.
--
-- PathPackCharDB layout:
--   {
--     modules = { [moduleId] = { [featureId] = true|false } },
--     window  = { point, relativePoint, x, y },   -- settings window position
--     frames  = { [key] = { point, relativePoint, x, y } },  -- positions of feature windows
--     debug   = true|false|nil,                    -- nil means default (on in 0.x)
--   }
--
-- Missing keys fall back to the feature's defaultEnabled. State for modules that aren't
-- loaded right now is never touched, so disabling a class pack doesn't lose its settings.
local ADDON_NAME, ns = ...
local PathPack = ns.PathPack

ns.dbLoaded = false

local function ensureDB()
	if type(PathPackCharDB) ~= "table" then PathPackCharDB = {} end
	if type(PathPackCharDB.modules) ~= "table" then PathPackCharDB.modules = {} end
	if type(PathPackCharDB.window) ~= "table" then PathPackCharDB.window = {} end
	if type(PathPackCharDB.frames) ~= "table" then PathPackCharDB.frames = {} end
	return PathPackCharDB
end

ns:On("ADDON_LOADED", function(_, name)
	if name ~= ADDON_NAME then return end
	ensureDB()
	ns.dbLoaded = true
end)

-- Returns the saved boolean for a feature, or nil when nothing valid is saved.
function ns:GetSaved(moduleId, featureId)
	if not ns.dbLoaded then return nil end
	local moduleState = PathPackCharDB.modules[moduleId]
	if type(moduleState) ~= "table" then return nil end
	local value = moduleState[featureId]
	if type(value) == "boolean" then return value end
	return nil
end

function ns:SetSaved(moduleId, featureId, enabled)
	if not ns.dbLoaded then return end
	local modules = ensureDB().modules
	if type(modules[moduleId]) ~= "table" then modules[moduleId] = {} end
	modules[moduleId][featureId] = enabled and true or false
end

function ns:GetWindowState()
	if not ns.dbLoaded then return nil end
	return ensureDB().window
end

-- Position table for a feature window (e.g. "timeToLevel"), created on first use.
-- Returns nil before SavedVariables are loaded.
function ns:GetFrameState(key)
	if not ns.dbLoaded then return nil end
	local frames = ensureDB().frames
	if type(frames[key]) ~= "table" then frames[key] = {} end
	return frames[key]
end

-- Debug defaults to on for pre-release (0.x) and dev builds, off from 1.0 on.
function ns:IsDebugDefault()
	local version = tostring(PathPack.VERSION or "")
	return version == "dev" or version:match("^0%.") ~= nil
end

-- An explicit /pathpack debug choice is saved and wins over the default.
function ns:IsDebugEnabled()
	if ns.dbLoaded and type(PathPackCharDB.debug) == "boolean" then
		return PathPackCharDB.debug
	end
	return ns:IsDebugDefault()
end

function ns:SetDebugEnabled(enabled)
	if not ns.dbLoaded then return end
	PathPackCharDB.debug = enabled and true or false
end
