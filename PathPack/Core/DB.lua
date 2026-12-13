-- PathPack core: saved state.
--
-- PathPackCharDB (per character):
--   {
--     modules = { [moduleId] = { [featureId] = true|false } },
--     options = { [moduleId] = { [featureId] = { [key] = value } } },  -- feature options (0.4.0)
--     frames  = { [key] = { point, relativePoint, x, y, locked, tooltips } },  -- Panel windows
--     window  = { ... },   -- settings window position before 0.4.0 (migrated to frames.settings)
--     debug   = true|false|nil,                    -- obsolete (debug chat toggle before the unified
--                                                  -- debug log); ignored, left as saved
--     played  = { total, wall, synced },           -- played-time clock at the last save (0.5.0)
--     ttlRate = { ... },                           -- Time To Level rate state (0.5.0, TimeToLevel.lua)
--     ttlHistory = { version, records = { ... } }, -- leveling history (0.5.0, TTLHistory.lua);
--                                                  -- version 2 (0.6.0) adds record.time
--     soulstone = { expiresWall, appliedWall, caster, casterClass, spellId, savedWall } | nil,
--                                                  -- the Soulstone on you, so a /reload keeps its
--                                                  -- timer (0.6.0, Features/SoulstoneWatch.lua)
--     whatsNew = { seen = { [addonName] = "x.y.z" } }, -- last version of each PathPack addon whose
--                                                  -- What's New notes were seen (0.7.0, Features/WhatsNew.lua)
--   }
--
-- PathPackDB (account-wide, 0.4.0):
--   {
--     theme   = "dark" | "alliance" | "horde" | "light" | "class",
--     minimap = { hide, lock, minimapPos, showInCompartment },  -- LibDBIcon's db table
--     modules = { [moduleId] = { [featureId] = true|false } },  -- features with storage = "account"
--     ttlHistory = { exclude = { [kind] = true }, deadMinutes = 1..15 | nil },  -- TTL History window
--                      filter chips and the dead-time threshold (0.6.0; nil = 3 min)
--     settingsOpacity = 0..100 | nil,   -- settings window absolute background opacity in percent
--                                       -- (100 = fully solid; nil = 100)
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
	if type(PathPackCharDB.options) ~= "table" then PathPackCharDB.options = {} end
	if type(PathPackCharDB.window) ~= "table" then PathPackCharDB.window = {} end
	if type(PathPackCharDB.frames) ~= "table" then PathPackCharDB.frames = {} end
	return PathPackCharDB
end

local function ensureAccountDB()
	if type(PathPackDB) ~= "table" then PathPackDB = {} end
	if type(PathPackDB.theme) ~= "string" then PathPackDB.theme = "dark" end
	if type(PathPackDB.minimap) ~= "table" then PathPackDB.minimap = {} end
	if type(PathPackDB.modules) ~= "table" then PathPackDB.modules = {} end
	-- TTL History filter (0.6.0): drop malformed values; the getters clamp the rest.
	local filter = PathPackDB.ttlHistory
	if filter ~= nil and type(filter) ~= "table" then
		PathPackDB.ttlHistory = nil
	elseif type(filter) == "table" then
		if filter.exclude ~= nil and type(filter.exclude) ~= "table" then filter.exclude = nil end
		if filter.deadMinutes ~= nil and type(filter.deadMinutes) ~= "number" then filter.deadMinutes = nil end
	end
	local opacity = PathPackDB.settingsOpacity
	if opacity ~= nil and type(opacity) ~= "number" then
		PathPackDB.settingsOpacity = nil
	elseif type(opacity) == "number" and (opacity < 0 or opacity > 100) then
		PathPackDB.settingsOpacity = math.max(0, math.min(100, opacity)) -- in-range values are kept as is
	end
	return PathPackDB
end

-- The settings window became a Panel in 0.4.0: its old position moves to frames.settings once.
local function migrate(db)
	local old = db.window
	if old and old.point and type(db.frames.settings) ~= "table" then
		db.frames.settings = { point = old.point, relativePoint = old.relativePoint, x = old.x, y = old.y }
	end
end

ns:On("ADDON_LOADED", function(_, name)
	if name ~= ADDON_NAME then return end
	migrate(ensureDB())
	ensureAccountDB()
	ns.dbLoaded = true
end)

local function moduleTable(storage)
	if storage == "account" then return ensureAccountDB().modules end
	return ensureDB().modules
end

-- Returns the saved boolean for a feature, or nil when nothing valid is saved.
-- storage: nil (per character) or "account".
function ns:GetSaved(moduleId, featureId, storage)
	if not ns.dbLoaded then return nil end
	local moduleState = moduleTable(storage)[moduleId]
	if type(moduleState) ~= "table" then return nil end
	local value = moduleState[featureId]
	if type(value) == "boolean" then return value end
	return nil
end

function ns:SetSaved(moduleId, featureId, enabled, storage)
	if not ns.dbLoaded then return end
	local modules = moduleTable(storage)
	if type(modules[moduleId]) ~= "table" then modules[moduleId] = {} end
	modules[moduleId][featureId] = enabled and true or false
end

-- Feature options (per character). Returns nil when nothing is saved.
function ns:GetOption(moduleId, featureId, key)
	if not ns.dbLoaded then return nil end
	local m = ensureDB().options[moduleId]
	local f = type(m) == "table" and m[featureId]
	if type(f) ~= "table" then return nil end
	return f[key]
end

function ns:SetOption(moduleId, featureId, key, value)
	if not ns.dbLoaded then return end
	local options = ensureDB().options
	if type(options[moduleId]) ~= "table" then options[moduleId] = {} end
	if type(options[moduleId][featureId]) ~= "table" then options[moduleId][featureId] = {} end
	options[moduleId][featureId][key] = value
end

-- Account-wide table (PathPackDB), or nil before SavedVariables are loaded.
function ns:GetAccountDB()
	if not ns.dbLoaded then return nil end
	return ensureAccountDB()
end

-- State table for a Panel window (e.g. "timeToLevel"), created on first use.
-- Returns nil before SavedVariables are loaded.
function ns:GetFrameState(key)
	if not ns.dbLoaded then return nil end
	local frames = ensureDB().frames
	if type(frames[key]) ~= "table" then frames[key] = {} end
	return frames[key]
end
