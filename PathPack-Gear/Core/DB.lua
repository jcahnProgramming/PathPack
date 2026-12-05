-- PathPack - Gear: saved state.
--
-- PathPackGearDB (account-wide):
--   { schemaVersion = 1 }            -- nothing account-wide yet; reserved for the 0.4.0
--                                    -- per-stat weight editor (custom presets)
--
-- PathPackGearCharDB (per character):
--   {
--     schemaVersion = 1,
--     preset = { class = "PRIEST", id = "Holy · Raid – Renew" } | nil,  -- nil = the class's first
--     showTooltip = true,            -- the "PathPack-Gear: +12.4% (...)" line
--     showWhy = true,                -- the gray "why" line under it
--   }
--
-- Migrations: MIGRATIONS[n](db) upgrades schema n - 1 to n (none yet). A table saved by a newer
-- version is left alone and logged once.
local _, ns = ...

local SCHEMA_VERSION = 1
local CHAR_SCHEMA_VERSION = 1
ns.SCHEMA_VERSION = SCHEMA_VERSION
ns.CHAR_SCHEMA_VERSION = CHAR_SCHEMA_VERSION

local MIGRATIONS = {}
local CHAR_MIGRATIONS = {}

local CHAR_DEFAULTS = {
	showTooltip = true,
	showWhy = true,
}

local db, charDB

local function migrate(t, target, steps, label)
	if type(t.schemaVersion) ~= "number" then t.schemaVersion = target end
	if t.schemaVersion > target then
		ns.Log(("%s was saved by a newer PathPack - Gear (schema %d, this version %d); left as is."):format(label, t.schemaVersion, target))
		return
	end
	for v = t.schemaVersion + 1, target do
		if steps[v] then steps[v](t) end
		t.schemaVersion = v
	end
end

local function load()
	if type(PathPackGearDB) ~= "table" then PathPackGearDB = {} end
	if type(PathPackGearCharDB) ~= "table" then PathPackGearCharDB = {} end
	db, charDB = PathPackGearDB, PathPackGearCharDB
	migrate(db, SCHEMA_VERSION, MIGRATIONS, "PathPackGearDB")
	migrate(charDB, CHAR_SCHEMA_VERSION, CHAR_MIGRATIONS, "PathPackGearCharDB")
	for k, v in pairs(CHAR_DEFAULTS) do
		if charDB[k] == nil then charDB[k] = v end
	end
end

ns:On("ADDON_LOADED", function(_, name)
	if name ~= ns.ADDON_NAME then return end
	load()
	ns.loaded = true
	ns:NotifyChanged("settings")
end)

function ns:GetDB() return db end
function ns:GetCharDB() return charDB end

-- ns.GetSetting(key): per-character setting, defaults before SavedVariables load.
function ns.GetSetting(key)
	if charDB and charDB[key] ~= nil then return charDB[key] end
	return CHAR_DEFAULTS[key]
end

function ns.SetSetting(key, value)
	if not charDB then return end
	charDB[key] = value
	ns:NotifyChanged("settings")
end
