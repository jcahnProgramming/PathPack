-- PathPack - UI: saved state, schema versions and migrations.
--
-- PathPackUI_DB (account-wide). Everything profile-related is account-wide, so any character can
-- use any profile. Only the data model is defined in 0.1.0; every table ships empty.
--   {
--     schemaVersion = 1,
--
--     -- profiles: [profileId] = profile. profileId is a stable lowercase slug (also the preview
--     -- file name, Previews/<profileId>.tga). Filled by the snapshot engine (0.2.0):
--     --   { name, createdAt, updatedAt,
--     --     addons     = { [addonName] = { version, strategy = "acedb" | "replace",
--     --                                    sv = { [svName] = deep copy of the SV table } } },
--     --     blizzard   = { editMode = { ... }, cvars = { [name] = value }, bindings = { ... } },  -- 0.4.0
--     --     addonList  = { [addonName] = true | false },   -- enabled / disabled (0.4.0)
--     --     weakAuras  = false,                            -- WeakAuras data is opt-in (size)
--     --     screenshotAt = time() of the preview capture, or nil (0.6.0) }
--     profiles = {},
--
--     -- backups: array, newest last. An automatic snapshot taken before every apply, so the
--     -- last swap can be undone (0.3.0): { takenAt, character, reason, profile = <profile> }
--     backups = {},
--
--     -- cvarOwners: [cvarName] = addonName (or "Blizzard"). The player's chosen owner for a CVar
--     -- that more than one addon sets; PathPack - UI re-asserts the owner's value after load (0.5.0).
--     cvarOwners = {},
--
--     -- characterAssignments: ["Name-Realm"] = profileId. Which profile each character uses
--     -- (0.7.0).
--     characterAssignments = {},
--
--     -- registeredAddons: [addonName] = { svNames = { ... }, lastSeenVersion }. Registrations
--     -- persisted between sessions (0.2.0). In 0.1.0 registrations live only in memory
--     -- (ns.registrations, Core/Registry.lua) and this table stays empty.
--     registeredAddons = {},
--
--     -- pendingApply: a staged swap waiting for the next load (0.3.0). Empty = nothing staged.
--     --   { profileId, stagedAt, character = "Name-Realm" | "*",
--     --     targets = { [addonName] = "acedb" | "replace" } }
--     pendingApply = {},
--   }
--
-- PathPackUI_CharDB (per character):
--   {
--     schemaVersion = 1,
--     -- Later: this character's own captures of its per-character SVs (other characters' are
--     -- unreachable in-game, so they're captured as each character logs in), and the last
--     -- profile applied here.
--   }
--
-- Migrations: MIGRATIONS[n](db) upgrades a table from schema n - 1 to n. On load, every step from
-- the saved schemaVersion + 1 up to SCHEMA_VERSION runs in order, then schemaVersion is updated.
-- A brand-new table starts at SCHEMA_VERSION. A table saved by a newer version (downgrade) is left
-- alone and reported once.
local _, ns = ...
if not ns.ok then return end

local SCHEMA_VERSION = 1
local CHAR_SCHEMA_VERSION = 1

ns.SCHEMA_VERSION = SCHEMA_VERSION
ns.CHAR_SCHEMA_VERSION = CHAR_SCHEMA_VERSION
ns.dbLoaded = false

local DATA_TABLES = { "profiles", "backups", "cvarOwners", "characterAssignments", "registeredAddons", "pendingApply" }

-- Account-wide migrations: [toVersion] = function(db). None yet; 1 is the first schema.
local MIGRATIONS = {
	-- [2] = function(db) end,
}

-- Per-character migrations: [toVersion] = function(charDB). None yet.
local CHAR_MIGRATIONS = {
	-- [2] = function(charDB) end,
}

-- Runs the migration steps for one table. Returns the version it ends at.
local function migrate(db, target, steps, label)
	local from = db.schemaVersion
	if type(from) ~= "number" then
		db.schemaVersion = target -- new table (or one saved before schemaVersion existed)
		return target
	end
	if from > target then
		ns.Print(("%s was saved by a newer PathPack - UI (schema %d, this version knows %d). It's kept as is; update PathPack - UI."):format(label, from, target))
		return from
	end
	for version = from + 1, target do
		local step = steps[version]
		if step then
			local ok = ns.SafeCall(step, db)
			if not ok then
				ns.Print(("%s migration to schema %d failed; stopped at schema %d."):format(label, version, db.schemaVersion))
				return db.schemaVersion
			end
		end
		db.schemaVersion = version
		ns.Debug(("%s migrated to schema %d."):format(label, version))
	end
	return db.schemaVersion
end

local function ensureAccountDB()
	if type(PathPackUI_DB) ~= "table" then PathPackUI_DB = {} end
	for _, key in ipairs(DATA_TABLES) do
		if type(PathPackUI_DB[key]) ~= "table" then PathPackUI_DB[key] = {} end
	end
	return PathPackUI_DB
end

local function ensureCharDB()
	if type(PathPackUI_CharDB) ~= "table" then PathPackUI_CharDB = {} end
	return PathPackUI_CharDB
end

ns:On("ADDON_LOADED", function(_, name)
	if name ~= ns.ADDON_NAME then return end
	migrate(ensureAccountDB(), SCHEMA_VERSION, MIGRATIONS, "PathPackUI_DB")
	migrate(ensureCharDB(), CHAR_SCHEMA_VERSION, CHAR_MIGRATIONS, "PathPackUI_CharDB")
	ns.dbLoaded = true
end)

-- Account-wide table, or nil before SavedVariables are loaded.
function ns:GetDB()
	if not ns.dbLoaded then return nil end
	return ensureAccountDB()
end

-- Per-character table, or nil before SavedVariables are loaded.
function ns:GetCharDB()
	if not ns.dbLoaded then return nil end
	return ensureCharDB()
end

-- Number of saved profiles (0 in 0.1.0).
function ns:CountProfiles()
	local db = ns:GetDB()
	local n = 0
	if db then
		for _ in pairs(db.profiles) do n = n + 1 end
	end
	return n
end
