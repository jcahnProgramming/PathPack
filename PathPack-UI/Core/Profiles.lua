-- PathPack - UI: profiles. Save the current UI as a named profile, re-capture, rename, delete.
-- The data model is documented in Core/DB.lua (PathPackUI_DB.profiles).
--
--   ns.Profiles.Save(name)            new profile from the ticked addons; false, msg when refused
--   ns.Profiles.Recapture(id)         overwrite a profile's snapshot (keeps id, name, createdAt)
--   ns.Profiles.Rename(id, name)      keeps the id (and so the preview file name)
--   ns.Profiles.Delete(id)
--   ns.Profiles.List()                profiles, most recently updated first
--   ns.Profiles.OnChanged(fn)         fn(reason) on capture progress ("progress") and on any change
--
-- Saving runs the capture engine (Core/Capture.lua) over several frames; the profile is written
-- only when every table has been copied, so a cancelled or failed capture changes nothing.
-- Saving is refused in combat. Per-character SavedVariables are captured for the current
-- character only, under the storage key Core/Character.lua builds the way AceDB-3.0 MINOR 40 does
-- ("Name Surname" on Forever). Each captured AceDB database's own keys are recorded per global in
-- addons[addon].aceKeys, with sharedCharKey set when one can't tell same-named characters apart.
local _, ns = ...
if not ns.ok then return end

local Profiles = {}
ns.Profiles = Profiles

local NAME_MAX = 40
Profiles.NAME_MAX = NAME_MAX
-- A profile this large is still saved, with a warning: every SavedVariables file is read on each
-- login and /reload, and PathPackUI_DB holds every profile.
Profiles.LARGE_BYTES = 5 * 1024 * 1024
Profiles.LARGE_ADDON_BYTES = 2 * 1024 * 1024

local listeners = {}
local lastMessage -- { text, kind = "ok" | "error" | "warn" }
local activeTarget -- { mode = "new" | "recapture", id, name }

local function notify(reason)
	for i = 1, #listeners do ns.SafeCall(listeners[i], reason) end
end

function Profiles.OnChanged(fn)
	if type(fn) == "function" then listeners[#listeners + 1] = fn end
end

local function setMessage(text, kind)
	lastMessage = text and { text = text, kind = kind or "ok", at = time() } or nil
end

-- Profiles.GetMessage() -> { text, kind } of the last save / error, or nil.
function Profiles.GetMessage()
	return lastMessage
end

function Profiles.ClearMessage()
	lastMessage = nil
end

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------
function Profiles.FormatBytes(bytes)
	bytes = tonumber(bytes) or 0
	if bytes >= 1024 * 1024 then return ("%.1f MB"):format(bytes / (1024 * 1024)) end
	if bytes >= 1024 then return ("%.0f KB"):format(bytes / 1024) end
	return ("%d B"):format(bytes)
end

function Profiles.FormatDate(t)
	if type(t) ~= "number" or t <= 0 then return "unknown date" end
	return date("%Y-%m-%d %H:%M", t)
end

-- Profiles.FormatVersion(v) -> "v1.2.3" (a leading v/V in the addon's own Version is dropped
-- first, so "v4.11" doesn't become "vv4.11"), or nil.
function Profiles.FormatVersion(v)
	if v == nil then return nil end
	v = strtrim(tostring(v)):gsub("^[vV]%s*", "")
	if v == "" then return nil end
	return "v" .. v
end
ns.FormatVersion = Profiles.FormatVersion

---------------------------------------------------------------------------
-- Character
---------------------------------------------------------------------------
-- The key per-character captures are stored under: AceDB-3.0's profileKeys key on this client
-- (Core/Character.lua).
function Profiles.CharacterKey()
	return (ns.Character.Key())
end

-- Spec name, or nil: the specialization on clients that have one, otherwise the talent tree with
-- the most points.
local function currentSpec()
	if GetSpecialization and GetSpecializationInfo then
		local ok, index = pcall(GetSpecialization)
		if ok and type(index) == "number" then
			local ok2, _, name = pcall(GetSpecializationInfo, index)
			if ok2 and type(name) == "string" then return name end
		end
	end
	if GetNumTalentTabs and GetTalentTabInfo then
		local okN, tabs = pcall(GetNumTalentTabs)
		local bestName, bestPoints = nil, 0
		for i = 1, (okN and tonumber(tabs) or 0) do
			local r = { pcall(GetTalentTabInfo, i) }
			if r[1] then
				local name, points
				if type(r[2]) == "string" then
					name, points = r[2], r[4] -- name, icon, pointsSpent, fileName
				else
					name, points = r[3], r[6] -- id, name, description, icon, pointsSpent, ...
				end
				if type(name) == "string" and type(points) == "number" and points > bestPoints then
					bestName, bestPoints = name, points
				end
			end
		end
		return bestName
	end
	return nil
end

local function classInfo()
	if not UnitClass then return nil, nil end
	local className, classToken = UnitClass("player")
	return classToken, className
end

-- source = { character (first name), surname, fullName, ruleset, realm (only where the client has
-- realms), charKey, class, className, spec }
local function sourceInfo()
	local name, surname = ns.Character.Names()
	local classToken, className = classInfo()
	return {
		character = name,
		surname = surname,
		fullName = ns.Character.FullName(),
		ruleset = ns.Character.Ruleset(),
		realm = ns.Character.Realm(),
		charKey = Profiles.CharacterKey(),
		class = classToken,
		className = className,
		spec = currentSpec(),
	}
end

-- Profiles.SourceDisplay(profile) -> "Name Surname · PvE ruleset (Shadow Priest)".
function Profiles.SourceDisplay(p)
	local s = p.source or {}
	local who = ns.Character.Display(s.fullName or s.character, s.ruleset)
	local what = s.spec and s.className and (s.spec .. " " .. s.className) or s.className
	return what and (who .. " (" .. what .. ")") or who
end

---------------------------------------------------------------------------
-- Earlier character keys
---------------------------------------------------------------------------
-- Per-character captures were stored under keys that don't tell same-named characters apart:
--   0.2.0: "Name-Unknown" (UnitName .. "-" .. (GetRealmName() or "Unknown"))
--   0.2.1: "Name - "      (a live AceDB database's key, which could be the old AceDB format)
-- A profile's per-character captures always come from its source character, so they move to this
-- character's storage key when the character you're on is that source:
--   - the profile's source.surname is this character's surname (0.2.1 recorded it), or, when there
--     is none, the same first name and class (the 0.2.0 rule; ambiguous only between same-named
--     characters of the same class);
--   - and the profile still has an earlier key (source.charKey missing or one of the keys above).
-- Runs on load and on every login, so each character claims its own profiles as it logs in.
-- Returns the number of profiles changed.
function Profiles.MigrateLegacyCharKeys(db)
	db = db or ns:GetDB()
	if not (db and type(db.profiles) == "table") then return 0 end
	local key = Profiles.CharacterKey()
	local legacy = ns.Character.LegacyKeys()
	local legacySet = {}
	for _, k in ipairs(legacy) do legacySet[k] = true end
	local name, surname = ns.Character.Names()
	local classToken, className = classInfo()
	local changed = 0
	for _, p in pairs(db.profiles) do
		local s = type(p.source) == "table" and p.source or {}
		local isSource
		if s.surname ~= nil then
			isSource = s.character == name and s.surname == surname
		else
			isSource = s.character == name and (s.class == nil or s.class == classToken)
		end
		local hasLegacy = s.charKey == nil or legacySet[s.charKey]
		if isSource and hasLegacy then
			local moved = false
			for _, a in pairs(type(p.addons) == "table" and p.addons or {}) do
				for _, field in ipairs({ "perChar", "perCharBytes" }) do
					local t = a[field]
					if type(t) == "table" then
						for _, old in ipairs(legacy) do
							if t[old] ~= nil then
								if t[key] == nil then t[key] = t[old] end
								t[old] = nil
								moved = true
							end
						end
					end
				end
			end
			if s.realm == "Unknown" then s.realm = nil end
			s.surname = s.surname or surname
			s.fullName = s.fullName or ns.Character.FullName()
			s.ruleset = s.ruleset or ns.Character.Ruleset()
			s.charKey = key
			s.class = s.class or classToken
			s.className = s.className or className
			p.source = s
			changed = changed + 1
			if moved then
				ns.Debug(("Moved per-character captures of \"%s\" to %q."):format(tostring(p.name), key))
			end
		end
	end
	return changed
end

---------------------------------------------------------------------------
-- Queries
---------------------------------------------------------------------------
local function profiles()
	local db = ns:GetDB()
	return db and db.profiles or nil
end

function Profiles.Get(id)
	local all = profiles()
	return all and all[id] or nil
end

function Profiles.List()
	local out = {}
	for _, p in pairs(profiles() or {}) do out[#out + 1] = p end
	table.sort(out, function(a, b)
		local ua, ub = a.updatedAt or 0, b.updatedAt or 0
		if ua ~= ub then return ua > ub end
		return tostring(a.name):lower() < tostring(b.name):lower()
	end)
	return out
end

function Profiles.CountAddons(profile)
	local n = 0
	for _ in pairs(profile.addons or {}) do n = n + 1 end
	return n
end

function Profiles.TotalBytes()
	local total = 0
	for _, p in pairs(profiles() or {}) do total = total + (tonumber(p.totalBytes) or 0) end
	return total
end

local function findByName(name, exceptId)
	local lower = name:lower()
	for id, p in pairs(profiles() or {}) do
		if id ~= exceptId and type(p.name) == "string" and p.name:lower() == lower then return p end
	end
	return nil
end

-- Profiles.CheckName(name [, exceptId]) -> cleaned name, or nil and a message.
function Profiles.CheckName(name, exceptId)
	name = strtrim(tostring(name or "")):gsub("%s+", " ")
	if name == "" then return nil, "Type a name for the profile first." end
	if #name > NAME_MAX then return nil, ("Profile names can be at most %d characters."):format(NAME_MAX) end
	if name:find("|", 1, true) then return nil, "Profile names can't contain \"|\"." end
	local existing = findByName(name, exceptId)
	if existing then
		return nil, ("A profile named \"%s\" already exists. Use Re-capture on it to overwrite it."):format(existing.name)
	end
	return name
end

-- A stable lowercase slug, unique among profiles (also the preview file name).
local function makeId(name)
	local base = name:lower():gsub("[^%w]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
	if base == "" then base = "profile" end
	base = base:sub(1, 32)
	local all = profiles() or {}
	local id, n = base, 1
	while all[id] do
		n = n + 1
		id = base .. "-" .. n
	end
	return id
end

---------------------------------------------------------------------------
-- Capture
---------------------------------------------------------------------------
function Profiles.IsBusy()
	return ns.Capture.IsRunning()
end

-- { mode, id, name } of the capture in progress, or nil.
function Profiles.GetActiveTarget()
	return activeTarget
end

-- Builds the addons table of a profile from the discovery entries and the capture results.
local function assemble(entries, tasks, results, charKey)
	local addons, total, skipped = {}, 0, 0
	for i, task in ipairs(tasks) do
		local r = results[i]
		local e = task.entry
		local a = addons[e.name]
		if not a then
			a = {
				version = e.version,
				isAceDB = e.isAceDB and true or false,
				aceDB = {},
				sv = {},
				perChar = {},
				bytes = 0,
				svBytes = {},
				perCharBytes = {},
				skipped = 0,
			}
			for g in pairs(e.aceDB) do a.aceDB[g] = true end
			addons[e.name] = a
		end
		if task.aceKeys and r and r.copy then
			a.aceKeys = a.aceKeys or {}
			a.aceKeys[task.global] = task.aceKeys
			if task.aceKeys.sharedCharKey then a.sharedCharKey = true end
		end
		if r and r.copy then
			if task.perChar then
				a.perChar[charKey] = a.perChar[charKey] or {}
				a.perCharBytes[charKey] = a.perCharBytes[charKey] or {}
				a.perChar[charKey][task.global] = r.copy
				a.perCharBytes[charKey][task.global] = r.bytes
			else
				a.sv[task.global] = r.copy
				a.svBytes[task.global] = r.bytes
			end
			a.bytes = a.bytes + r.bytes
			a.skipped = a.skipped + (r.skipped or 0)
			total = total + r.bytes
			skipped = skipped + (r.skipped or 0)
		end
	end
	-- An addon whose globals all vanished during the capture is dropped.
	for name, a in pairs(addons) do
		if next(a.sv) == nil and next(a.perChar) == nil then addons[name] = nil end
	end
	return addons, total, skipped
end

local function warnIfLarge(profile)
	if (profile.totalBytes or 0) < Profiles.LARGE_BYTES then return nil end
	return ("\"%s\" is large (%s). Big SavedVariables slow down every login and /reload; consider unticking the biggest addons."):format(
		profile.name, Profiles.FormatBytes(profile.totalBytes))
end

local function startCapture(target)
	if InCombatLockdown and InCombatLockdown() then
		return false, "Can't save during combat. Try again when combat ends."
	end
	if not ns:GetDB() then return false, "SavedVariables aren't loaded yet." end
	if ns.Capture.IsRunning() then return false, "A capture is already running." end
	local discovery = ns.Discovery.Get()
	if not discovery then return false, "Addons are still loading. Try again in a moment." end

	local entries = ns.Discovery.GetChosen()
	if #entries == 0 then return false, "No addons are ticked. Tick at least one addon to capture." end

	-- Each AceDB database's own keys, read now: 0.3.0 applies per database with that database's key.
	local aceDBs = ns.Character.AceDBDatabases()
	local function aceKeys(e, g)
		if not e.aceDB[g] then return nil end
		local db = aceDBs[_G[g]]
		return db and ns.Character.DescribeAceDB(db) or nil
	end
	local tasks = {}
	for _, e in ipairs(entries) do
		for _, g in ipairs(e.sv) do tasks[#tasks + 1] = { entry = e, global = g, label = e.title, aceKeys = aceKeys(e, g) } end
		for _, g in ipairs(e.perChar) do
			tasks[#tasks + 1] = { entry = e, global = g, label = e.title, perChar = true, aceKeys = aceKeys(e, g) }
		end
	end

	local charKey = Profiles.CharacterKey()
	activeTarget = target
	setMessage(nil)

	local ok, err = ns.Capture.Run(tasks, function()
		notify("progress")
	end, function(results, runErr)
		activeTarget = nil
		if not results then
			if runErr == "cancelled" then
				setMessage("Capture cancelled. Nothing was saved.", "warn")
			else
				setMessage("Capture failed: " .. tostring(runErr) .. ". Nothing was saved.", "error")
				ns.Print("Capture failed: " .. tostring(runErr))
			end
			notify("done")
			return
		end
		local all = profiles()
		if not all then
			setMessage("SavedVariables aren't available. Nothing was saved.", "error")
			notify("done")
			return
		end

		local addons, total, skipped = assemble(entries, tasks, results, charKey)
		local now = time()
		local profile
		if target.mode == "recapture" then
			profile = all[target.id]
			if not profile then
				setMessage(("\"%s\" was deleted during the capture. Nothing was saved."):format(target.name), "warn")
				notify("done")
				return
			end
		else
			local name = target.name
			-- Another profile may have taken the name while this one was capturing.
			local n = 1
			while findByName(name) do
				n = n + 1
				name = ("%s (%d)"):format(target.name, n)
			end
			local id = makeId(name)
			profile = { id = id, name = name, createdAt = now, previewCapturedAt = nil }
			all[id] = profile
		end
		profile.updatedAt = now
		profile.source = sourceInfo()
		profile.addons = addons
		profile.totalBytes = total
		local db = ns:GetDB()
		if db then
			for addonName, a in pairs(addons) do db.snapshot.lastBytes[addonName] = a.bytes end
		end

		local count = Profiles.CountAddons(profile)
		local verb = target.mode == "recapture" and "Re-captured" or "Saved"
		local text = ("%s \"%s\": %d addon%s, %s."):format(verb, profile.name, count, count == 1 and "" or "s",
			Profiles.FormatBytes(total))
		if skipped > 0 then
			text = text .. (" %d value%s left out (functions, frames, loops)."):format(skipped, skipped == 1 and "" or "s")
		end
		local warning = warnIfLarge(profile)
		setMessage(warning and (text .. " " .. warning) or text, warning and "warn" or "ok")
		ns.Print(text)
		if warning then ns.Print("|cffe05a5aWarning:|r " .. warning) end
		notify("done")
	end)
	if not ok then
		activeTarget = nil
		return false, err
	end
	notify("start")
	return true
end

-- Profiles.Save(name) -> true, or false and a message.
function Profiles.Save(name)
	local clean, err = Profiles.CheckName(name)
	if not clean then return false, err end
	return startCapture({ mode = "new", name = clean })
end

-- Profiles.Recapture(id) -> true, or false and a message.
function Profiles.Recapture(id)
	local p = Profiles.Get(id)
	if not p then return false, "That profile doesn't exist any more." end
	return startCapture({ mode = "recapture", id = id, name = p.name })
end

function Profiles.Cancel()
	ns.Capture.Cancel()
end

---------------------------------------------------------------------------
-- Rename / delete
---------------------------------------------------------------------------
function Profiles.Rename(id, name)
	local p = Profiles.Get(id)
	if not p then return false, "That profile doesn't exist any more." end
	local clean, err = Profiles.CheckName(name, id)
	if not clean then return false, err end
	if clean == p.name then return true end
	local old = p.name
	p.name = clean
	setMessage(("Renamed \"%s\" to \"%s\"."):format(old, clean), "ok")
	notify("rename")
	return true
end

function Profiles.Delete(id)
	local all = profiles()
	local p = all and all[id]
	if not p then return false end
	if activeTarget and activeTarget.mode == "recapture" and activeTarget.id == id then ns.Capture.Cancel() end
	all[id] = nil
	setMessage(("Deleted \"%s\"."):format(p.name), "ok")
	notify("delete")
	return true
end

-- Characters that log in later claim their own 0.2.0 profiles (see MigrateLegacyCharKeys).
ns:On("PLAYER_LOGIN", function()
	if Profiles.MigrateLegacyCharKeys() > 0 then notify("rekey") end
end)
