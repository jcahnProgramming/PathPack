-- PathPack - UI: saved state, schema versions and migrations.
--
-- PathPackUI_DB (account-wide). Everything profile-related is account-wide, so any character can
-- use any profile.
--   {
--     schemaVersion = 4,
--
--     -- profiles: [profileId] = profile. profileId is a stable lowercase slug made from the name
--     -- when the profile is first saved (also the preview file name, Previews/<profileId>.tga); a
--     -- rename keeps it. Written by the snapshot engine (0.2.0, Core/Profiles.lua):
--     --   { id, name, createdAt, updatedAt,              -- time() values
--     --     source = { character, surname, fullName, ruleset, realm, charKey,  -- who captured it
--     --                class, className, spec },  -- (0.2.1: surname..charKey; realm only where
--     --                                           -- the client has realms, never on Forever)
--     --     addons = { [addonName] = {
--     --         version,                                  -- the addon's .toc Version, or nil
--     --         isAceDB,                                  -- any of its globals is an AceDB-3.0 db
--     --         aceDB = { [svName] = true },              -- which ones (the 0.3.0 AceDB route)
--     --         sv      = { [svName] = deep copy },       -- account-wide SavedVariables
--     --         perChar = { [charKey] = { [svName] = deep copy } },  -- per-character SVs, only
--     --                 -- for the capturing character. charKey is PathPack - UI's storage key,
--     --                 -- built like AceDB-3.0 MINOR 40's ("Name Surname" on Forever; Core/Character.lua)
--     --         aceKeys = { [svName] = { char, realm, profile, profileKeyFound, profileKeyValue,
--     --                                  sharedCharKey } },  -- each AceDB database's own keys at
--     --                 -- capture (0.2.2); 0.3.0 applies per database with that database's key
--     --         sharedCharKey = true when any of them can't tell same-named characters apart,
--     --         bytes,                                    -- approximate serialized size
--     --         svBytes = { [svName] = bytes }, perCharBytes = { [charKey] = { [svName] = bytes } },
--     --         skipped = number of values left out (functions, userdata, frames, cycles) } },
--     --     totalBytes,
--     --     previewCapturedAt = nil,                     -- reserved for 0.7.0 previews
--     --     blizzard  = { ... }, addonList = { ... },     -- 0.5.0
--     --   }
--     profiles = {},
--
--     -- snapshot: Save settings remembered between saves (0.2.0).
--     --   { choices = { [addonName] = true | false },  -- checklist; missing = default (on, except
--     --                                                -- WeakAuras and kind = "data" addons)
--     --     extraGlobals = { [globalName] = true },     -- added with "+ Add global"
--     --     lastBytes = { [addonName] = bytes },        -- size at its last capture (0.2.1)
--     --     checklistCollapsed = true | nil }
--     snapshot = {},
--
--     -- backups: array, newest last. An automatic snapshot taken before every apply, so the
--     -- last swap can be undone (0.3.0): { takenAt, character, reason, profile = <profile> }
--     backups = {},
--
--     -- cvarOwners: [cvarName] = addonName (or "Blizzard"). The player's chosen owner for a CVar
--     -- that more than one addon sets; PathPack - UI re-asserts the owner's value after load (0.6.0).
--     cvarOwners = {},
--
--     -- characterAssignments: ["Name-Realm"] = profileId. Which profile each character uses
--     -- (0.8.0).
--     characterAssignments = {},
--
--     -- registeredAddons: [addonName] = { svNames = { ... }, perCharSVNames = { ... } | nil,
--     -- lastSeenVersion }. PathPackUI:Register calls, kept between sessions (0.2.0).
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
--     -- Later: the last profile applied here.
--   }
--
-- Migrations: MIGRATIONS[n](db) upgrades a table from schema n - 1 to n. On load, every step from
-- the saved schemaVersion + 1 up to SCHEMA_VERSION runs in order, then schemaVersion is updated.
-- A brand-new table starts at SCHEMA_VERSION. A table saved by a newer version (downgrade) is left
-- alone and reported once.
local _, ns = ...
if not ns.ok then return end

local SCHEMA_VERSION = 4
local CHAR_SCHEMA_VERSION = 1

ns.SCHEMA_VERSION = SCHEMA_VERSION
ns.CHAR_SCHEMA_VERSION = CHAR_SCHEMA_VERSION
ns.dbLoaded = false

local DATA_TABLES = { "profiles", "snapshot", "backups", "cvarOwners", "characterAssignments", "registeredAddons", "pendingApply" }

local function isTable(v) return type(v) == "table" end

-- Account-wide migrations: [toVersion] = function(db).
local MIGRATIONS = {
	-- 2 (0.2.0): the snapshot engine's profile shape. 0.1.0 never wrote a profile, but its
	-- documented draft used `strategy = "acedb" | "replace"` per addon and `screenshotAt`, so any
	-- hand-made or test profile in that shape is converted; anything that isn't a table is dropped.
	-- Adds `snapshot` (Save settings) and gives every registration a svNames list.
	[2] = function(db)
		if not isTable(db.snapshot) then db.snapshot = {} end
		if not isTable(db.snapshot.choices) then db.snapshot.choices = {} end
		if not isTable(db.snapshot.extraGlobals) then db.snapshot.extraGlobals = {} end

		for id, profile in pairs(db.profiles) do
			if not isTable(profile) then
				db.profiles[id] = nil
			else
				profile.id = profile.id or id
				profile.name = type(profile.name) == "string" and profile.name or tostring(id)
				profile.createdAt = tonumber(profile.createdAt) or 0
				profile.updatedAt = tonumber(profile.updatedAt) or profile.createdAt
				if profile.previewCapturedAt == nil then profile.previewCapturedAt = profile.screenshotAt end
				profile.screenshotAt = nil
				if not isTable(profile.source) then profile.source = {} end
				if not isTable(profile.addons) then profile.addons = {} end
				local total = 0
				for addonName, entry in pairs(profile.addons) do
					if not isTable(entry) then
						profile.addons[addonName] = nil
					else
						if entry.isAceDB == nil then entry.isAceDB = entry.strategy == "acedb" end
						entry.strategy = nil
						if not isTable(entry.sv) then entry.sv = {} end
						if not isTable(entry.perChar) then entry.perChar = {} end
						entry.bytes = tonumber(entry.bytes) or 0
						total = total + entry.bytes
					end
				end
				profile.totalBytes = tonumber(profile.totalBytes) or total
			end
		end

		for name, r in pairs(db.registeredAddons) do
			if not isTable(r) then
				db.registeredAddons[name] = nil
			elseif not isTable(r.svNames) then
				r.svNames = {}
			end
		end
	end,

	-- 3 (0.2.1): character keys and last captured sizes.
	--  - Per-character captures move from 0.2.0's "Name-Realm" key ("Name-Unknown" on Forever) to
	--    AceDB's key ("Name Surname") for the character you're on; other characters' profiles are
	--    moved when those characters log in (Profiles.MigrateLegacyCharKeys, Core/Profiles.lua).
	--  - source.realm "Unknown" (0.2.0's placeholder on clients without realms) is removed.
	--  - snapshot.lastBytes is filled from each addon's most recent capture.
	[3] = function(db)
		if not isTable(db.snapshot) then db.snapshot = {} end
		if not isTable(db.snapshot.lastBytes) then db.snapshot.lastBytes = {} end
		local newest = {}
		for _, profile in pairs(db.profiles) do
			if isTable(profile) then
				if isTable(profile.source) and profile.source.realm == "Unknown" then profile.source.realm = nil end
				for addonName, entry in pairs(isTable(profile.addons) and profile.addons or {}) do
					local at = tonumber(profile.updatedAt) or 0
					if isTable(entry) and tonumber(entry.bytes) and (newest[addonName] == nil or at > newest[addonName]) then
						newest[addonName] = at
						db.snapshot.lastBytes[addonName] = entry.bytes
					end
				end
			end
		end
		if ns.Profiles and ns.Profiles.MigrateLegacyCharKeys then ns.Profiles.MigrateLegacyCharKeys(db) end
	end,

	-- 4 (0.2.2): 0.2.1 could store per-character captures under an old-format AceDB key ("Name - ",
	-- the same for every character with that first name). They move to the storage key ("Name Surname") for the
	-- character you're on; other characters' profiles move when they log in
	-- (Profiles.MigrateLegacyCharKeys). Profiles saved before 0.2.2 have no aceKeys; Re-capture adds them.
	[4] = function(db)
		if ns.Profiles and ns.Profiles.MigrateLegacyCharKeys then ns.Profiles.MigrateLegacyCharKeys(db) end
	end,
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
	local snapshot = PathPackUI_DB.snapshot
	if type(snapshot.choices) ~= "table" then snapshot.choices = {} end
	if type(snapshot.extraGlobals) ~= "table" then snapshot.extraGlobals = {} end
	if type(snapshot.lastBytes) ~= "table" then snapshot.lastBytes = {} end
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

-- Number of saved profiles.
function ns:CountProfiles()
	local db = ns:GetDB()
	local n = 0
	if db then
		for _ in pairs(db.profiles) do n = n + 1 end
	end
	return n
end
