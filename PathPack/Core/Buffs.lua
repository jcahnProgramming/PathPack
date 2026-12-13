-- PathPack core: group buff engine (class-agnostic).
--
-- Class packs only describe their buffs:
--   PathPack:RegisterBuffs("Priest", {
--       { id = "fortitude", displayName = "Power Word: Fortitude",
--         single = { 1243, 1244, ... },          -- every rank of the single-target spell, low to high
--         group = { 21562, 21564 },              -- optional group version (stored, not cast yet)
--         auraNames = { "Power Word: Fortitude", "Prayer of Fortitude" },
--         selfOnly = false,
--         class = "PRIEST",                      -- optional class token
--         condition = function(def) return true end, -- optional
--         rankLevels = { [1243] = 1, ... },      -- optional verified required levels per rank
--         display = "time",                      -- optional: "time" (default) or "charges"
--       },
--   })
-- The engine decides which definitions are active (at least one rank of `single` is known),
-- builds the roster (Self, Party, Raid groups), scans helpful auras on UNIT_AURA and keeps a
-- present / missing / unknown state per unit and definition. Consumers (the buff menu and the
-- timer window) call Buffs:Acquire(owner) while they need data and listen with Buffs:OnChanged.
--
-- Secret values
--   Every aura field is checked with PathPack.IsSecret. Secret fields are counted per situation
--   (in/out of combat, instance/open world) and shown in /pathpack status.
--   * Aura identity (name and spellId both secret): the aura can't be matched. A definition that
--     wasn't matched on such a unit is "unknown", never "missing". (0.3.3: no lookup by spell
--     name: GetAuraDataBySpellName found nothing on Forever even with the buffs up.)
--   * Timing (duration/expirationTime secret): the entry keeps the client's duration object from
--     C_UnitAuras.GetAuraDuration, and the timer window renders it through widgets and curves.
--     Out of combat only (0.4.0): GetAuraDuration is never called from PLAYER_REGEN_DISABLED until
--     PLAYER_REGEN_ENABLED (or during lockdown); on Forever it errors there ("Auras cannot be
--     accessed when secret while tainted").
--
-- Per-buff switches (0.4.0): every registered definition is also a feature of its module
-- (id "buff_" .. def.id, category "class", default on), shown in the settings tree under the class.
-- A definition whose switch is off is inactive: no menu icon, no timer column.
local _, ns = ...
local PathPack = ns.PathPack
local IsSecret = PathPack.IsSecret

local Buffs = {}
ns.Buffs = Buffs

local MAX_AURAS = 40
local SCAN_DELAY = 0.1      -- seconds; UNIT_AURA bursts are coalesced
local ROSTER_DELAY = 0.1
local TICK_INTERVAL = 1     -- seconds; online/dead flags
local RANK_LEVEL_GAP = 10   -- classic rule: target level >= rank required level - 10

local AURA_FIELDS = { "name", "spellId", "icon", "duration", "expirationTime", "sourceUnit", "auraInstanceID", "timeMod" }

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local registered = {}      -- array of normalized definitions, registration order
local registeredKeys = {}  -- [moduleId .. ":" .. id] = def
local active = {}          -- array of active definitions (resolved)
local defsResolved = false

local owners = {}          -- [owner] = true
local running = false
local listeners = {}

local sections = {}        -- array of { key, title, units = { unit, ... } }
local members = {}         -- [unit] = { unit, name, class, online, dead, level, section }
local memberOrder = {}     -- array of units, display order
local rosterMode = "solo"
local rosterVersion = 0
local counts = { self = 1, party = 0, raid = 0, raidGroups = {} }

local auraState = {}       -- [unit] = { [def.key] = entry }
local dirtyUnits = {}
local scanPending, rosterPending = false, false

local secretStats = {}     -- [field] = { [situation] = count }
local checkStats = {}      -- [situation] = auras checked
local auraApiName = "none"
local reportedSecret = {}

local eventFrame = CreateFrame("Frame")
local ticker
local combatFlag = false   -- PLAYER_REGEN_DISABLED .. PLAYER_REGEN_ENABLED (lockdown starts a moment later)
local dropSnapshotsOutsideRoster -- defined with the snapshot code below
local rosterUnitsFor -- defined with the events below

---------------------------------------------------------------------------
-- Aura guard (0.4.1): the ONE place PathPack calls any aura API.
--
-- On Forever, tainted addon code can't touch auras in combat: every aura API errors with
-- "Auras cannot be accessed when secret while tainted by 'PathPack'". Buffs:CanReadAuras() is
-- false from PLAYER_REGEN_DISABLED until PLAYER_REGEN_ENABLED, during InCombatLockdown(), and for
-- READ_RETRY seconds after any aura API error. Buffs.AuraCall(apiName, ...) checks it before
-- every call, so a blocked call is never attempted. No other code calls an aura API directly or
-- evaluates an aura duration object without checking CanReadAuras first.
---------------------------------------------------------------------------
local READ_RETRY = 10      -- seconds: out of lockdown, retry aura reads this long after an error
local readErrorAt          -- GetTime() of the last aura API error; cleared when combat ends

-- Aura APIs by name. Looked up at call time (guarded: clients differ).
local AURA_APIS = {
	GetAuraDataByIndex = function() return C_UnitAuras and C_UnitAuras.GetAuraDataByIndex end,
	GetBuffDataByIndex = function() return C_UnitAuras and C_UnitAuras.GetBuffDataByIndex end,
	UnitAura = function() return UnitAura end,
	GetAuraDuration = function() return C_UnitAuras and C_UnitAuras.GetAuraDuration end,
	GetAuraApplicationDisplayCount = function() return C_UnitAuras and C_UnitAuras.GetAuraApplicationDisplayCount end,
	GetAuraDataBySpellName = function() return C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName end, -- existence check only (not used)
}
local guardStats = {}      -- [apiName] = { calls, blocked, errors }

local function canReadAuras()
	if combatFlag then return false end
	if InCombatLockdown and InCombatLockdown() then return false end
	return not (readErrorAt ~= nil and (GetTime() - readErrorAt) < READ_RETRY)
end

function Buffs:CanReadAuras()
	return canReadAuras()
end

-- The guard's combat flag is kept by the core at all times (0.6.0), not only while the Group Buffs
-- engine runs: Soulstone Watch reads auras through this guard even when Group Buffs is off. The
-- engine's own handlers below still set it too (same values).
ns:On("PLAYER_REGEN_DISABLED", function() combatFlag = true end)
ns:On("PLAYER_REGEN_ENABLED", function()
	combatFlag = false
	readErrorAt = nil
end)
if InCombatLockdown and InCombatLockdown() then combatFlag = true end -- loaded by a /reload in combat

-- Buffs.HasAuraApi(apiName): the client has it (no call is made).
function Buffs.HasAuraApi(apiName)
	local get = AURA_APIS[apiName]
	return get ~= nil and type(get()) == "function"
end

local function guardStat(apiName)
	local s = guardStats[apiName]
	if not s then
		s = { calls = 0, blocked = 0, errors = 0 }
		guardStats[apiName] = s
	end
	return s
end

local function packResults(ok, ...)
	return ok, select("#", ...), { ... }
end

-- Buffs.AuraCall(apiName, ...) -> true, results... | false, reason ("blocked", "missing" or the error).
-- An error starts the READ_RETRY cooldown, so nothing touches auras again for a while.
function Buffs.AuraCall(apiName, ...)
	local s = guardStat(apiName)
	if not canReadAuras() then
		s.blocked = s.blocked + 1
		return false, "blocked"
	end
	local get = AURA_APIS[apiName]
	local fn = get and get()
	if type(fn) ~= "function" then return false, "missing" end
	s.calls = s.calls + 1
	local ok, n, results = packResults(pcall(fn, ...))
	if not ok then
		s.errors = s.errors + 1
		readErrorAt = GetTime()
		s.lastError = tostring(results[1])
		ns:Diagnose("auraError:" .. apiName, ("Aura guard: %s failed (%s); no aura API calls for %ds or until combat ends."):format(
			apiName, s.lastError, READ_RETRY), "General")
		return false, s.lastError
	end
	return true, unpack(results, 1, n)
end
local auraCall = Buffs.AuraCall

-- Status text for the guard.
function Buffs:GetGuardText()
	local parts = {}
	for apiName, s in pairs(guardStats) do
		parts[#parts + 1] = ("%s %d calls / %d blocked / %d errors"):format(apiName, s.calls, s.blocked, s.errors)
	end
	table.sort(parts)
	return ("aura reads %s now; %s"):format(canReadAuras() and "allowed" or "BLOCKED",
		#parts > 0 and table.concat(parts, "; ") or "no aura API used yet")
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function notify(reason)
	for i = 1, #listeners do ns.SafeCall(listeners[i], reason) end
end

-- Calls fn(...) and returns its first result only if the call worked and the value isn't secret.
local function safeValue(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, value = pcall(fn, ...)
	if not ok or IsSecret(value) then return nil end
	return value
end

local function getSpellName(spellID)
	if C_Spell and C_Spell.GetSpellName then
		local name = safeValue(C_Spell.GetSpellName, spellID)
		if type(name) == "string" then return name end
	end
	if GetSpellInfo then
		local name = safeValue(GetSpellInfo, spellID)
		if type(name) == "string" then return name end
	end
	return nil
end

local function getSpellTexture(spellID)
	if C_Spell and C_Spell.GetSpellTexture then
		local texture = safeValue(C_Spell.GetSpellTexture, spellID)
		if texture then return texture end
	end
	if GetSpellTexture then return safeValue(GetSpellTexture, spellID) end
	return nil
end

local function spellIDFromName(name)
	if C_Spell and C_Spell.GetSpellInfo then
		local info = safeValue(C_Spell.GetSpellInfo, name)
		if type(info) == "table" and type(info.spellID) == "number" and not IsSecret(info.spellID) then return info.spellID end
	elseif GetSpellInfo then
		local ok, _, _, _, _, _, _, id = pcall(GetSpellInfo, name)
		if ok and type(id) == "number" and not IsSecret(id) then return id end
	end
	return nil
end

-- "Is the spell known" APIs, tried in order until one says yes (same approach as Dark
-- Sacrifice Guard: clients answer differently for some spells and for lower ranks).
local KNOWN_APIS = {
	{ "IsPlayerSpell", function() return IsPlayerSpell end },
	{ "IsSpellKnownOrOverridesKnown", function() return IsSpellKnownOrOverridesKnown end },
	{ "IsSpellKnown", function() return IsSpellKnown end },
	{ "C_SpellBook.IsSpellKnown", function() return C_SpellBook and C_SpellBook.IsSpellKnown end },
	{ "C_SpellBook.IsSpellKnownOrInSpellBook", function() return C_SpellBook and C_SpellBook.IsSpellKnownOrInSpellBook end },
	{ "C_SpellBook.IsSpellInSpellBook", function() return C_SpellBook and C_SpellBook.IsSpellInSpellBook end },
}

-- Returns known, apiName.
local function checkKnown(spellID)
	for _, api in ipairs(KNOWN_APIS) do
		local fn = api[2]()
		if type(fn) == "function" then
			local ok, result = pcall(fn, spellID)
			if ok and not IsSecret(result) and result then return true, api[1] end
		end
	end
	return false, nil
end

-- Required level of a rank from the client, or nil. Returns level, apiName.
local LEVEL_APIS = {
	{ "C_Spell.GetSpellLevelLearned", function() return C_Spell and C_Spell.GetSpellLevelLearned end },
	{ "GetSpellLevelLearned", function() return GetSpellLevelLearned end },
}

local function apiSpellLevel(spellID)
	for _, api in ipairs(LEVEL_APIS) do
		local level = safeValue(api[2](), spellID)
		if type(level) == "number" and level > 0 then return level, api[1] end
	end
	return nil
end

local function inCombat()
	if InCombatLockdown and InCombatLockdown() then return true end
	return safeValue(UnitAffectingCombat, "player") == true
end

local function inInstance()
	local inside = safeValue(IsInInstance)
	return inside and true or false
end

function Buffs:GetSituation()
	return (inCombat() and "in combat" or "out of combat") .. ", " .. (inInstance() and "in instance" or "open world")
end

local function classColor(classFile)
	if type(classFile) ~= "string" then return nil end
	local color = (CUSTOM_CLASS_COLORS and CUSTOM_CLASS_COLORS[classFile]) or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile])
	if not color and C_ClassColor and C_ClassColor.GetClassColor then color = safeValue(C_ClassColor.GetClassColor, classFile) end
	if color then return color.r, color.g, color.b end
	return nil
end
Buffs.ClassColor = classColor

---------------------------------------------------------------------------
-- Registration (public: PathPack:RegisterBuffs)
---------------------------------------------------------------------------
local function validateSpellList(list, field, defId)
	if type(list) ~= "table" then
		error(("PathPack:RegisterBuffs: definition %q: %s must be a list of spell IDs or names"):format(defId, field), 3)
	end
	for _, entry in ipairs(list) do
		if type(entry) ~= "number" and type(entry) ~= "string" then
			error(("PathPack:RegisterBuffs: definition %q: %s entries must be spell IDs or names"):format(defId, field), 3)
		end
	end
end

-- PathPack:RegisterBuffs(moduleId, { def, def, ... }). See the header comment.
function PathPack:RegisterBuffs(moduleId, list)
	local module = ns.modules[moduleId]
	if not module then
		error(("PathPack:RegisterBuffs: module %q is not registered; call PathPack:RegisterModule first"):format(tostring(moduleId)), 2)
	end
	if type(list) ~= "table" then
		error("PathPack:RegisterBuffs(moduleId, definitions): definitions must be a list", 2)
	end
	for _, def in ipairs(list) do
		if type(def) ~= "table" or type(def.id) ~= "string" or def.id == "" then
			error("PathPack:RegisterBuffs: every definition needs a non-empty string id", 2)
		end
		local key = moduleId .. ":" .. def.id
		if registeredKeys[key] then
			error(("PathPack:RegisterBuffs: buff %q is already registered in module %q"):format(def.id, moduleId), 2)
		end
		validateSpellList(def.single, "single", def.id)
		if #def.single == 0 then
			error(("PathPack:RegisterBuffs: definition %q: single must list at least one spell"):format(def.id), 2)
		end
		if def.group ~= nil then validateSpellList(def.group, "group", def.id) end
		if def.auraIDs ~= nil then validateSpellList(def.auraIDs, "auraIDs", def.id) end
		if def.auraNames ~= nil and type(def.auraNames) ~= "table" then
			error(("PathPack:RegisterBuffs: definition %q: auraNames must be a list of strings"):format(def.id), 2)
		end
		if def.class ~= nil and type(def.class) ~= "string" then
			error(("PathPack:RegisterBuffs: definition %q: class must be a class token string or nil"):format(def.id), 2)
		end
		if def.condition ~= nil and type(def.condition) ~= "function" then
			error(("PathPack:RegisterBuffs: definition %q: condition must be a function or nil"):format(def.id), 2)
		end
		if def.display ~= nil and def.display ~= "time" and def.display ~= "charges" then
			error(("PathPack:RegisterBuffs: definition %q: display must be \"time\", \"charges\" or nil"):format(def.id), 2)
		end
		if def.rankLevels ~= nil and type(def.rankLevels) ~= "table" then
			error(("PathPack:RegisterBuffs: definition %q: rankLevels must be a table or nil"):format(def.id), 2)
		end

		local normalized = {
			key = key,
			id = def.id,
			moduleId = moduleId,
			featureId = "buff_" .. def.id,
			displayName = type(def.displayName) == "string" and def.displayName or def.id,
			shortName = type(def.shortName) == "string" and def.shortName or nil,
			single = def.single,
			group = def.group or {},
			auraNames = def.auraNames or {},
			auraIDs = def.auraIDs or {},
			selfOnly = def.selfOnly == true,
			display = def.display or "time",
			class = def.class and def.class:upper() or nil,
			condition = def.condition,
			rankLevels = def.rankLevels,
			rankLevelsSource = def.rankLevelsSource,
			source = def,
			-- resolved at runtime:
			active = false,
			reason = "not checked yet",
			ranks = {},
			knownRanks = {},
			groupRanks = {},
			matchIDs = {},
			matchNames = {},
		}
		registeredKeys[key] = normalized
		registered[#registered + 1] = normalized
		Buffs:RegisterSwitch(normalized, module)
	end
	defsResolved = false
	if running then Buffs:RefreshDefinitions() end
	ns:NotifyChanged()
	return #list
end

---------------------------------------------------------------------------
-- Per-buff switches: one feature per definition (category "class", group = module name)
---------------------------------------------------------------------------
local function onSwitchChanged()
	defsResolved = false
	if running then Buffs:RefreshDefinitions() end
end

function Buffs:RegisterSwitch(def, module)
	if module.features[def.featureId] then return end
	PathPack:RegisterFeature(def.moduleId, {
		id = def.featureId,
		name = def.displayName,
		navName = def.shortName,
		description = ("Include %s in the Group Buffs menu and timer grid."):format(def.displayName),
		defaultEnabled = true,
		category = "class",
		group = module.name,
		OnEnable = onSwitchChanged,
		OnDisable = onSwitchChanged,
		GetStatus = function()
			return { "Buff engine: " .. tostring(def.reason) }
		end,
	})
end

---------------------------------------------------------------------------
-- Definition resolution
---------------------------------------------------------------------------
local function resolveList(list)
	local out = {}
	for _, entry in ipairs(list) do
		local id = type(entry) == "number" and entry or spellIDFromName(entry)
		local rank = { entry = entry, id = id, name = id and getSpellName(id) or (type(entry) == "string" and entry or nil) }
		if id then rank.known, rank.knownVia = checkKnown(id) end
		out[#out + 1] = rank
	end
	return out
end

local function chooseRankMethod(def)
	local known = def.knownRanks
	def.rankMethod, def.rankNote = "off", nil
	for _, rank in ipairs(known) do rank.level = nil end
	if #known <= 1 then
		def.rankMethod = "single"
		def.rankNote = "one rank known"
		return
	end

	local apiLevels, apiName, apiOK = {}, nil, true
	local previous = 0
	for i, rank in ipairs(known) do
		local level, name = apiSpellLevel(rank.id)
		if not level or level < previous then apiOK = false break end
		apiLevels[i], apiName, previous = level, name, level
	end

	local table_ = def.rankLevels
	local tableOK = type(table_) == "table"
	if tableOK then
		for _, rank in ipairs(known) do
			if type(table_[rank.id]) ~= "number" then tableOK = false break end
		end
	end

	if apiOK and tableOK then
		local agree = true
		for i, rank in ipairs(known) do
			if apiLevels[i] ~= table_[rank.id] then agree = false break end
		end
		for i, rank in ipairs(known) do rank.level = agree and apiLevels[i] or table_[rank.id] end
		def.rankMethod = "table"
		def.rankNote = agree and (apiName .. " matches the verified table")
			or ("verified table (" .. apiName .. " disagreed, ignored)")
	elseif apiOK then
		for i, rank in ipairs(known) do rank.level = apiLevels[i] end
		def.rankMethod = "api"
		def.rankNote = apiName
	elseif tableOK then
		for _, rank in ipairs(known) do rank.level = table_[rank.id] end
		def.rankMethod = "table"
		def.rankNote = "verified table" .. (def.rankLevelsSource and (" (" .. def.rankLevelsSource .. ")") or "")
	else
		def.rankMethod = "off"
		def.rankNote = "no reliable rank levels; always the highest rank"
	end
end

local function resolveDefinition(def)
	def.active, def.reason = false, nil
	wipe(def.matchIDs)
	wipe(def.matchNames)

	local module = ns.modules[def.moduleId]
	if not (module and ns:IsModuleAvailable(module)) then
		def.reason = "module not available on this character"
		return
	end
	if def.class then
		local _, token = UnitClass("player")
		if token ~= def.class then
			def.reason = "class " .. def.class .. " only"
			return
		end
	end
	if not PathPack:IsFeatureEnabled(def.moduleId, def.featureId) then
		def.reason = "turned off in /pathpack (" .. (def.shortName or def.displayName) .. ")"
		return
	end
	if def.condition then
		local ok, result = pcall(def.condition, def.source)
		if not ok then
			def.reason = "condition error: " .. tostring(result)
			return
		elseif not result then
			def.reason = "condition says no"
			return
		end
	end

	def.ranks = resolveList(def.single)
	def.groupRanks = resolveList(def.group)
	def.knownRanks = {}
	for _, rank in ipairs(def.ranks) do
		if rank.known then def.knownRanks[#def.knownRanks + 1] = rank end
	end

	-- Aura matching covers single and group versions, so a raid-wide buff from someone else counts.
	local function addMatch(list)
		for _, rank in ipairs(list) do
			if rank.id then def.matchIDs[rank.id] = true end
			if rank.name then def.matchNames[rank.name] = true end
		end
	end
	addMatch(def.ranks)
	addMatch(def.groupRanks)
	for _, entry in ipairs(def.auraIDs) do
		if type(entry) == "number" then
			def.matchIDs[entry] = true
			local name = getSpellName(entry)
			if name then def.matchNames[name] = true end
		elseif type(entry) == "string" then
			def.matchNames[entry] = true
		end
	end
	for _, name in ipairs(def.auraNames) do
		if type(name) == "string" then def.matchNames[name] = true end
	end

	if #def.knownRanks == 0 then
		def.reason = "no rank of " .. (def.ranks[1] and def.ranks[1].name or def.displayName) .. " known"
		return
	end
	def.highest = def.knownRanks[#def.knownRanks]
	def.name = getSpellName(def.highest.id) or def.displayName
	def.icon = getSpellTexture(def.highest.id) or getSpellTexture(def.ranks[1].id or 0) or 134400 -- question mark
	chooseRankMethod(def)
	def.active = true
	def.reason = "active"
end

function Buffs:RefreshDefinitions()
	local before = {}
	for _, def in ipairs(active) do before[#before + 1] = def.key .. "@" .. (def.highest and def.highest.id or 0) end
	wipe(active)
	for _, def in ipairs(registered) do
		resolveDefinition(def)
		if def.active then active[#active + 1] = def end
	end
	defsResolved = true
	local after = {}
	for _, def in ipairs(active) do after[#after + 1] = def.key .. "@" .. (def.highest and def.highest.id or 0) end
	local changed = table.concat(before, ",") ~= table.concat(after, ",")
	if changed and running then
		wipe(auraState)
		for _, unit in ipairs(memberOrder) do dirtyUnits[unit] = true end
		Buffs:ScheduleScan()
	end
	if changed then notify("defs") end
	return changed
end

function Buffs:GetActiveDefinitions()
	if not defsResolved then Buffs:RefreshDefinitions() end
	return active
end

function Buffs:GetRegisteredDefinitions()
	return registered
end

-- Short explanation of why no definition is active, or nil when some are.
function Buffs:GetInactiveReason()
	if #registered == 0 then return "no class pack has registered any buffs" end
	if #Buffs:GetActiveDefinitions() > 0 then return nil end
	local parts = {}
	for _, def in ipairs(registered) do parts[#parts + 1] = def.displayName .. ": " .. tostring(def.reason) end
	return "none of the registered buffs are usable (" .. table.concat(parts, "; ") .. ")"
end

function Buffs.AppliesTo(def, unit)
	return not def.selfOnly or unit == "player"
end

---------------------------------------------------------------------------
-- Roster
---------------------------------------------------------------------------
local function readMember(member)
	local unit = member.unit
	local name = safeValue(UnitName, unit)
	member.name = type(name) == "string" and name or member.rosterName or "?"
	local okClass, _, token = pcall(UnitClass, unit)
	local classFile = (okClass and not IsSecret(token) and token) or member.rosterClass
	member.class = type(classFile) == "string" and classFile or nil
	local online = safeValue(UnitIsConnected, unit)
	if online == nil then online = member.rosterOnline end
	local dead = safeValue(UnitIsDeadOrGhost, unit)
	if dead == nil then dead = member.rosterDead end
	local level = safeValue(UnitLevel, unit)
	local guid = safeValue(UnitGUID, unit)
	if type(guid) == "string" then member.guid = guid end
	local changed = member.online ~= (online ~= false) or member.dead ~= (dead == true) or member.level ~= level
	member.online = online ~= false
	member.dead = dead == true
	member.level = type(level) == "number" and level > 0 and level or nil
	return changed
end

local function isPlayerUnit(unit, rosterName)
	local same = safeValue(UnitIsUnit, unit, "player")
	if same ~= nil then return same and true or false end
	local myName = safeValue(UnitName, "player")
	return rosterName ~= nil and myName ~= nil and (rosterName == myName or rosterName:match("^([^%-]+)") == myName)
end

local function addSection(key, title, units)
	if #units == 0 then return end
	local section = { key = key, title = title, units = units }
	sections[#sections + 1] = section
	for _, unit in ipairs(units) do
		local member = { unit = unit, section = section }
		members[unit] = member
		memberOrder[#memberOrder + 1] = unit
	end
	return section
end

local function buildRoster()
	rosterPending = false
	wipe(sections)
	wipe(members)
	wipe(memberOrder)
	counts.self, counts.party, counts.raid = 1, 0, 0
	wipe(counts.raidGroups)

	addSection("self", "Self", { "player" })

	local inRaid = safeValue(IsInRaid)
	local inGroup = safeValue(IsInGroup)
	if inRaid then
		rosterMode = "raid"
		local groups, extra = {}, {}
		local mySubgroup
		local total = safeValue(GetNumGroupMembers) or 0
		for i = 1, total do
			local unit = "raid" .. i
			local ok, name, _, subgroup, level, _, classFile, _, online, isDead = pcall(GetRaidRosterInfo, i)
			if not ok then name, subgroup = nil, nil end
			if IsSecret(name) then name = nil end
			if IsSecret(subgroup) or type(subgroup) ~= "number" then subgroup = nil end
			if isPlayerUnit(unit, name) then
				mySubgroup = subgroup
			elseif safeValue(UnitExists, unit) ~= false then
				local key = subgroup or 0
				groups[key] = groups[key] or {}
				table.insert(groups[key], unit)
				local function plain(value)
					if IsSecret(value) then return nil end
					return value
				end
				extra[unit] = {
					rosterName = name,
					rosterClass = plain(classFile),
					rosterOnline = plain(online),
					rosterDead = plain(isDead),
				}
			end
		end
		local order = {}
		if mySubgroup then order[1] = mySubgroup end
		for g = 1, 8 do if g ~= mySubgroup then order[#order + 1] = g end end
		order[#order + 1] = 0 -- members whose subgroup couldn't be read
		for _, g in ipairs(order) do
			local units = groups[g]
			if units then
				local title = g == 0 and "Raid (group unknown)" or ("Raid Group " .. g)
				addSection("raid" .. g, title, units)
				counts.raidGroups[#counts.raidGroups + 1] = ("G%s:%d"):format(g == 0 and "?" or tostring(g), #units)
				counts.raid = counts.raid + #units
			end
		end
		for unit, info in pairs(extra) do
			local member = members[unit]
			if member then for k, v in pairs(info) do member[k] = v end end
		end
	elseif inGroup then
		rosterMode = "party"
		local units = {}
		local n = safeValue(GetNumSubgroupMembers) or 4
		for i = 1, math.min(4, n) do
			local unit = "party" .. i
			if safeValue(UnitExists, unit) ~= false then units[#units + 1] = unit end
		end
		addSection("party", "Party", units)
		counts.party = #units
	else
		rosterMode = "solo"
	end

	for _, unit in ipairs(memberOrder) do readMember(members[unit]) end

	-- Drop aura state for tokens that no longer exist; rescan everyone (tokens may have shifted).
	for unit in pairs(auraState) do
		if not members[unit] then auraState[unit] = nil end
	end
	if dropSnapshotsOutsideRoster then dropSnapshotsOutsideRoster() end
	for _, unit in ipairs(memberOrder) do dirtyUnits[unit] = true end
	rosterVersion = rosterVersion + 1
	notify("roster")
	Buffs:ScheduleScan()
end

function Buffs:ScheduleRoster()
	if rosterPending then return end
	rosterPending = true
	C_Timer.After(ROSTER_DELAY, function()
		if running then ns.SafeCall(buildRoster) else rosterPending = false end
	end)
end

function Buffs:GetSections() return sections end
function Buffs:GetMember(unit) return members[unit] end
function Buffs:GetMemberOrder() return memberOrder end
function Buffs:GetRosterVersion() return rosterVersion end
function Buffs:GetRosterMode() return rosterMode end

function Buffs.IsCastable(member)
	return member ~= nil and member.online and not member.dead
end

---------------------------------------------------------------------------
-- Aura reading
---------------------------------------------------------------------------
-- Returns a function(unit, index) -> ok, aura table (C_UnitAuras style) or nil. ok is false when
-- the aura guard blocked the call or it errored (second value: the reason). Every read goes
-- through Buffs.AuraCall.
local function getAuraReader()
	if Buffs.HasAuraApi("GetAuraDataByIndex") then
		auraApiName = "C_UnitAuras.GetAuraDataByIndex"
		return function(unit, index) return auraCall("GetAuraDataByIndex", unit, index, "HELPFUL") end
	elseif Buffs.HasAuraApi("GetBuffDataByIndex") then
		auraApiName = "C_UnitAuras.GetBuffDataByIndex"
		return function(unit, index) return auraCall("GetBuffDataByIndex", unit, index) end
	elseif Buffs.HasAuraApi("UnitAura") then
		auraApiName = "UnitAura"
		return function(unit, index)
			local ok, name, icon, applications, _, duration, expirationTime, sourceUnit, _, _, spellId = auraCall("UnitAura", unit, index, "HELPFUL")
			if not ok then return false, name end
			if not IsSecret(name) and name == nil then return true, nil end
			return true, { name = name, icon = icon, applications = applications, duration = duration,
				expirationTime = expirationTime, sourceUnit = sourceUnit, spellId = spellId }
		end
	end
	auraApiName = "none"
	return nil
end

local readAura

local function recordSecret(field, situation)
	local stats = secretStats[field]
	if not stats then
		stats = {}
		secretStats[field] = stats
	end
	stats[situation] = (stats[situation] or 0) + 1
	if not reportedSecret[field] then
		reportedSecret[field] = true
		PathPack:Debug(("Group Buffs: aura field '%s' came back secret (%s)."):format(field, situation), "General")
	end
end

local function getField(aura, field)
	local ok, value = pcall(function() return aura[field] end)
	if not ok then return nil, true end
	return value, IsSecret(value)
end

---------------------------------------------------------------------------
-- Combat timing: snapshots, presence checks, widget diagnosis (0.3.2)
--
-- Snapshots: whenever a buff's timing is readable, its expirationTime/duration (absolute
-- GetTime() timestamps), the spell that satisfied it and the aura instance ID are stored per
-- player (by GUID) and definition. When timing comes back secret, the countdown continues from
-- the snapshot (entry.timing = "estimated"). In memory only; dropped when the buff is confirmed
-- gone, when the player leaves the roster, and replaced by every readable scan.
--
-- Presence in combat: see "Aura access in combat (0.3.3)" below (UNIT_AURA payload + snapshot
-- expiry only; no aura lookups).
---------------------------------------------------------------------------
local snapshots = {}       -- [memberKey] = { [def.key] = snap }
local widgetDiag = {
	apiMissing = not Buffs.HasAuraApi("GetAuraDuration"),
	calls = 0, objects = 0, nils = 0, errors = 0, secretID = 0, lastError = nil,
}
local reasonStats = {}     -- [reason] = count, why secret-timing entries ended where they did

local function memberKey(unit)
	local member = members[unit]
	return (member and member.guid) or ("unit:" .. tostring(unit))
end

local function getSnapshot(unit, def)
	local list = snapshots[memberKey(unit)]
	return list and list[def.key]
end

local function setSnapshot(unit, def, snap)
	local key = memberKey(unit)
	local list = snapshots[key]
	if not list then
		if not snap then return end
		list = {}
		snapshots[key] = list
	end
	list[def.key] = snap
end

local function countReason(reason)
	reasonStats[reason] = (reasonStats[reason] or 0) + 1
	ns:Diagnose("timing:" .. reason, ("Group Buffs: %s (%s)."):format(reason, Buffs:GetSituation()), "General")
end

local function plainNumber(value)
	if IsSecret(value) or type(value) ~= "number" then return nil end
	return value
end

-- Duration object for an aura (client-side timing that works with secret values), or nil.
-- The instance ID may be secret: it is passed through untouched and never compared.
local function getDurationObject(unit, instanceID, instanceSecret)
	if widgetDiag.apiMissing then
		ns:Diagnose("durationApi", "Group Buffs: C_UnitAuras.GetAuraDuration doesn't exist here; secret timers use snapshots only.", "General")
		return nil
	end
	if not instanceSecret and instanceID == nil then return nil end
	-- Never while the aura guard blocks (combat, lockdown, error cooldown): it errors on Forever.
	if not canReadAuras() then
		widgetDiag.skippedInCombat = (widgetDiag.skippedInCombat or 0) + 1
		return nil
	end
	widgetDiag.calls = widgetDiag.calls + 1
	if instanceSecret then widgetDiag.secretID = widgetDiag.secretID + 1 end
	local ok, object = auraCall("GetAuraDuration", unit, instanceID)
	if not ok then
		widgetDiag.errors = widgetDiag.errors + 1
		widgetDiag.lastError = tostring(object)
		if InCombatLockdown and InCombatLockdown() then
			widgetDiag.blockedInCombat = true
			ns:Diagnose("durationBlocked", "Group Buffs: GetAuraDuration is blocked in combat (" .. widgetDiag.lastError .. "); widget path disabled in combat, timers use snapshots.", "General")
		else
			ns:Diagnose("durationError", "Group Buffs: GetAuraDuration failed: " .. widgetDiag.lastError, "General")
		end
		return nil
	end
	if object == nil then
		widgetDiag.nils = widgetDiag.nils + 1
		ns:Diagnose("durationNil", ("Group Buffs: GetAuraDuration returned nil (instance ID %s); no widget timer for that aura."):format(instanceSecret and "secret" or "readable"), "General")
		return nil
	end
	widgetDiag.objects = widgetDiag.objects + 1
	return object
end

---------------------------------------------------------------------------
-- Charges (display = "charges", e.g. Inner Fire)
--   The count comes from the aura's `applications` field (what ElvUI/oUF show as the stack count
--   on Forever), falling back to `charges`. When it's secret, the raw value and the aura instance
--   ID are kept on the entry, so the timer window can hand them to the client
--   (C_UnitAuras.GetAuraApplicationDisplayCount -> FontString:SetText, like ElvUI) without reading
--   them. Max charges = the highest count seen since the buff was last applied (a fresh cast reads
--   max; a new instance ID, a higher count or a later expiration means a new application), or the
--   aura's maxCharges when readable.
---------------------------------------------------------------------------
local CHARGE_FIELDS = { "applications", "charges" }
local chargeTrack = {}     -- [memberKey] = { [def.key] = { max, last, instanceID, expiration } }
local chargeInfo = {}      -- [def.key] = { field, secret = { [situation] = n }, current, max }

local function getChargeInfo(def)
	local info = chargeInfo[def.key]
	if not info then
		info = { secret = {} }
		chargeInfo[def.key] = info
	end
	return info
end

-- Fills entry.charges (plain) or entry.chargesSecret/chargesRaw from an aura.
local function readCharges(entry, aura, def, instanceRaw)
	local info = getChargeInfo(def)
	local secretField, secretValue
	for _, field in ipairs(CHARGE_FIELDS) do
		local value, secret = getField(aura, field)
		if secret then
			if not secretField or field == info.field then secretField, secretValue = field, value end
		elseif type(value) == "number" and value > 0 then
			entry.charges, entry.chargeField = value, field
			info.field = info.field or field
			break
		end
	end
	if not entry.charges and secretField then
		entry.chargesSecret, entry.chargesRaw, entry.chargeField = true, secretValue, info.field or secretField
		local situation = Buffs:GetSituation()
		info.secret[situation] = (info.secret[situation] or 0) + 1
	end
	local maxCharges, maxSecret = getField(aura, "maxCharges")
	if not maxSecret and type(maxCharges) == "number" and maxCharges > 0 then entry.maxChargesField = maxCharges end
	entry.instanceRaw = instanceRaw -- may be secret; only ever passed to the client
end

local function getChargeTrack(unit, def, create)
	local key = memberKey(unit)
	local list = chargeTrack[key]
	if not list then
		if not create then return nil end
		list = {}
		chargeTrack[key] = list
	end
	return list[def.key], list
end

local function dropChargeTrack(unit, def)
	local _, list = getChargeTrack(unit, def, false)
	if list then list[def.key] = nil end
end

-- Updates max/last charges from a present entry and copies them onto it.
local function trackCharges(unit, def, entry)
	if def.display ~= "charges" then return end
	local t, list = getChargeTrack(unit, def, true)
	local c = entry.charges
	if c then
		local newApplication = not t
			or (entry.instanceID and t.instanceID and entry.instanceID ~= t.instanceID)
			or c > (t.last or 0)
			or (entry.timing == "readable" and t.expiration and entry.expiration > t.expiration + 1)
		if newApplication then
			t = { max = c }
			list[def.key] = t
		else
			t.max = math.max(t.max or c, c)
		end
		if entry.maxChargesField then t.max = entry.maxChargesField end
		t.last = c
		t.instanceID = entry.instanceID or t.instanceID
		if entry.timing == "readable" then t.expiration = entry.expiration end
	end
	if t then
		entry.chargeMax, entry.lastCharges = t.max, t.last
		local info = getChargeInfo(def)
		info.current, info.max = t.last, t.max
	end
end

-- Charge details for status: field, last current/max, secret situations.
function Buffs:GetChargeInfo(def)
	return chargeInfo[def.key]
end

-- Builds an entry from an aura table. timing: "readable", "permanent", "secret" or "none".
local function makeEntry(unit, aura, source, def)
	local entry = { state = "present", source = source }
	local duration, durSecret = getField(aura, "duration")
	local expiration, expSecret = getField(aura, "expirationTime")
	local instanceID, idSecret = getField(aura, "auraInstanceID")
	local spellId, spellSecret = getField(aura, "spellId")
	local name, nameSecret = getField(aura, "name")
	entry.instanceID = (not idSecret) and plainNumber(instanceID) or nil
	entry.spellId = (not spellSecret) and plainNumber(spellId) or nil
	entry.name = (not nameSecret and type(name) == "string") and name or nil
	if def and def.display == "charges" then readCharges(entry, aura, def, instanceID) end
	if not durSecret and not expSecret and type(duration) == "number" and type(expiration) == "number" then
		if duration <= 0 or expiration <= 0 then
			entry.timing = "permanent"
		else
			entry.timing = "readable"
			entry.duration, entry.expiration = duration, expiration
		end
	else
		entry.durationObject = getDurationObject(unit, instanceID, idSecret)
		entry.timing = entry.durationObject and "secret" or "none"
	end
	return entry
end

local function better(a, b)
	-- Prefer the entry that lasts longer when both are readable.
	if not a then return b end
	if a.timing == "readable" and b.timing == "readable" then
		return (b.expiration > a.expiration) and b or a
	end
	if a.timing == "readable" or a.timing == "permanent" then return a end
	return b
end

-- Stores a snapshot from a readable entry.
local function snapshotFrom(unit, def, entry)
	if entry.timing == "readable" then
		setSnapshot(unit, def, {
			expiration = entry.expiration, duration = entry.duration, spellId = entry.spellId,
			name = entry.name, instanceID = entry.instanceID, takenAt = GetTime(),
		})
	elseif entry.timing == "permanent" then
		setSnapshot(unit, def, { permanent = true, spellId = entry.spellId, name = entry.name,
			instanceID = entry.instanceID, takenAt = GetTime() })
	end
end

local function snapshotValid(snap, now)
	if snap == nil then return false end
	if snap.permanent or snap.unknownTime then return true end
	return snap.expiration ~= nil and snap.expiration > now
end

-- Turns a present entry with secret timing into an estimated one from a valid snapshot.
local function applySnapshot(entry, snap)
	if snap.unknownTime then
		entry.timing, entry.source = "none", "unknown"
		return
	end
	if snap.permanent then
		entry.timing = "permanent"
	else
		entry.timing = "estimated"
		entry.expiration, entry.duration = snap.expiration, snap.duration
	end
	entry.estimated = true
	entry.snapshotAge = GetTime() - snap.takenAt
	entry.source = "snapshot"
end

---------------------------------------------------------------------------
-- Aura access in combat (0.3.3)
--
-- On Forever, tainted addon code can't call aura-reading APIs in combat at all: they error
-- ("GetAuraDataByIndex(): Auras cannot be accessed when secret while tainted by 'PathPack'").
-- So while access is blocked (InCombatLockdown, or for a few seconds after any aura read errored)
-- PathPack makes NO aura reads: no GetAuraDataByIndex or GetAuraDataByAuraInstanceID (and the
-- spell-name lookup isn't used at all). The state comes only from:
--   * snapshots of the last readable values, counted down locally ("estimated");
--   * the UNIT_AURA payload (updateInfo), each value checked with IsSecret before use:
--       removedAuraInstanceIDs: a plain ID equal to a snapshot's saved instance ID = that buff was
--         removed -> gray at once, snapshot dropped;
--       addedAuras: an aura whose spellId/name is plain and matches a definition = present (time
--         from the aura if plain, else "?");
--       updatedAuraInstanceIDs: a plain ID equal to a time buff's snapshot ID = refreshed, so the
--         old expiration no longer applies -> present with "?" time;
--   * a snapshot reaching 0 -> gray (expired).
-- Nothing else can make a buff "missing" in combat: a lookup that returns nil because access is
-- restricted is never read as "gone" (those lookups aren't called at all). PLAYER_REGEN_ENABLED
-- lifts the block and rescans everyone at once.
---------------------------------------------------------------------------
local combatMarks = {}     -- [memberKey] = { [def.key] = "removed" | "updated" | "added" }
local payloadStats = { events = 0, nilInfo = 0, removals = 0, adds = 0, refreshes = 0, fields = {} }
local combatCount = 0
-- Per-combat counters for status (0.4.1): the presence summary is logged once per session.
local combatStats = { snapshotOnly = 0, withRemovals = 0, current = nil }

-- The inverse of the aura guard (Buffs:CanReadAuras), kept for the scan code's readability.
local function auraAccessBlocked()
	return not canReadAuras()
end
Buffs.AuraAccessBlocked = auraAccessBlocked

-- True from PLAYER_REGEN_DISABLED until PLAYER_REGEN_ENABLED, or during lockdown. The widget path
-- (duration objects) is only used when this is false.
function Buffs.InCombat()
	return (combatFlag or (InCombatLockdown and InCombatLockdown())) and true or false
end

local function recordPayload(field, status)
	local f = payloadStats.fields[field]
	if not f then
		f = { readable = 0, secret = 0, absent = 0 }
		payloadStats.fields[field] = f
	end
	f[status] = f[status] + 1
	if field == "removedAuraInstanceIDs" and status == "readable" and combatStats.current then
		combatStats.current.removalsReadable = true
	end
	if status == "secret" then
		ns:Diagnose("payloadSecret:" .. field, ("Group Buffs: UNIT_AURA %s is secret in combat; %s"):format(field,
			field == "removedAuraInstanceIDs" and "removals can't be seen, so buffs fall back to snapshot-only (gray when the estimate reaches 0)." or "ignored until combat ends."), "General")
	end
end

local function isSecretTable(t)
	if type(issecrettable) == "function" then
		local ok, secret = pcall(issecrettable, t)
		if ok and secret == true then return true end
	end
	return false
end

-- Payload field as a plain table, or nil (absent or secret; recorded).
local function payloadList(info, field)
	local ok, list = pcall(function() return info[field] end)
	if not ok or IsSecret(list) then recordPayload(field, "secret") return nil end
	if type(list) ~= "table" then recordPayload(field, "absent") return nil end
	if isSecretTable(list) then recordPayload(field, "secret") return nil end
	recordPayload(field, "readable")
	return list
end

local function markAll(unit, id, mark)
	local list = snapshots[memberKey(unit)]
	if not list then return false end
	local hit = false
	local marks = combatMarks[memberKey(unit)] or {}
	for defKey, snap in pairs(list) do
		if snap.instanceID == id then
			if mark == "removed" or marks[defKey] ~= "removed" then marks[defKey] = mark end
			hit = true
		end
	end
	combatMarks[memberKey(unit)] = marks
	return hit
end

-- Reads the UNIT_AURA payload for a roster unit while aura access is blocked. Never calls an aura
-- API; never compares a secret.
local function processCombatPayload(unit, info)
	payloadStats.events = payloadStats.events + 1
	if IsSecret(info) or isSecretTable(info) then recordPayload("<updateInfo>", "secret") return end
	if type(info) ~= "table" then
		payloadStats.nilInfo = payloadStats.nilInfo + 1
		return
	end
	local okFull, full = pcall(function() return info.isFullUpdate end)
	if not okFull or IsSecret(full) then recordPayload("isFullUpdate", "secret")
	elseif full == nil then recordPayload("isFullUpdate", "absent")
	else recordPayload("isFullUpdate", "readable") end

	local removed = payloadList(info, "removedAuraInstanceIDs")
	if removed then
		for i = 1, #removed do
			local id = removed[i]
			if IsSecret(id) then
				recordPayload("removedAuraInstanceIDs[n]", "secret")
			elseif type(id) == "number" and markAll(unit, id, "removed") then
				payloadStats.removals = payloadStats.removals + 1
			end
		end
	end

	local updated = payloadList(info, "updatedAuraInstanceIDs")
	if updated then
		for i = 1, #updated do
			local id = updated[i]
			if IsSecret(id) then
				recordPayload("updatedAuraInstanceIDs[n]", "secret")
			elseif type(id) == "number" and markAll(unit, id, "updated") then
				payloadStats.refreshes = payloadStats.refreshes + 1
			end
		end
	end

	local added = payloadList(info, "addedAuras")
	if added then
		for i = 1, #added do
			local aura = added[i]
			if IsSecret(aura) or type(aura) ~= "table" or isSecretTable(aura) then
				recordPayload("addedAuras[n]", "secret")
			else
				local name, nameSecret = getField(aura, "name")
				local spellId, idSecret = getField(aura, "spellId")
				for _, def in ipairs(active) do
					if Buffs.AppliesTo(def, unit)
						and ((not idSecret and type(spellId) == "number" and def.matchIDs[spellId])
						or (not nameSecret and type(name) == "string" and def.matchNames[name])) then
						payloadStats.adds = payloadStats.adds + 1
						local entry = makeEntry(unit, aura, "event", def)
						if entry.timing == "readable" or entry.timing == "permanent" then
							snapshotFrom(unit, def, entry)
						else
							-- Present, time unknown; keep the plain instance ID so a removal is seen.
							setSnapshot(unit, def, { unknownTime = true, instanceID = entry.instanceID,
								spellId = entry.spellId, name = entry.name, takenAt = GetTime() })
						end
						local marks = combatMarks[memberKey(unit)] or {}
						marks[def.key] = "added"
						combatMarks[memberKey(unit)] = marks
						break
					end
				end
			end
		end
	end
end

-- Builds the state for a unit while aura access is blocked: snapshots + payload marks only.
local function scanUnitBlocked(unit)
	local now = GetTime()
	local key = memberKey(unit)
	local marks = combatMarks[key]
	local state = auraState[unit] or {}
	auraState[unit] = state
	for _, def in ipairs(active) do
		if Buffs.AppliesTo(def, unit) then
			local prev = state[def.key]
			local snap = getSnapshot(unit, def)
			local mark = marks and marks[def.key]
			local entry
			if mark == "removed" then
				setSnapshot(unit, def, nil)
				entry = { state = "missing", source = "event", why = "removed (UNIT_AURA)" }
				countReason("combat: removal seen in UNIT_AURA")
			elseif snap and mark == "updated" and def.display ~= "charges" and not snap.unknownTime then
				-- Refreshed in combat: the old expiration no longer applies.
				snap.unknownTime, snap.expiration, snap.duration, snap.permanent = true, nil, nil, nil
				entry = { state = "present", timing = "none", source = "unknown", instanceID = snap.instanceID,
					why = "refreshed in combat; time unknown" }
				countReason("combat: refreshed (UNIT_AURA), time unknown")
			elseif snap and snap.unknownTime then
				entry = { state = "present", timing = "none", source = "unknown", instanceID = snap.instanceID,
					why = "applied or refreshed in combat; time unknown" }
			elseif snapshotValid(snap, now) then
				entry = { state = "present", instanceID = snap.instanceID }
				applySnapshot(entry, snap)
				countReason("combat: snapshot")
			elseif snap then
				setSnapshot(unit, def, nil)
				entry = { state = "missing", source = "snapshot", why = "snapshot expired" }
				countReason("combat: snapshot expired")
			elseif prev then
				entry = prev -- what we knew before combat (missing stays missing, unknown stays unknown)
			else
				entry = { state = "unknown", source = "unknown", why = "aura access is blocked in combat" }
			end
			-- Client-side helpers from the saved plain instance ID (no aura read).
			if entry.state == "present" and entry.instanceID and entry.timing ~= "readable" and entry.timing ~= "permanent" then
				entry.durationObject = entry.durationObject or getDurationObject(unit, entry.instanceID, false)
				if def.display == "charges" then
					entry.chargesSecret, entry.instanceRaw = true, entry.instanceID
					entry.charges = nil
				end
			end
			if entry.state == "present" then
				trackCharges(unit, def, entry)
			elseif entry.state == "missing" then
				dropChargeTrack(unit, def)
			end
			state[def.key] = entry
			if marks then marks[def.key] = nil end
		end
	end
end

-- Which presence logic is in use, as text for status.
function Buffs:GetPresenceCheckText()
	local f = payloadStats.fields.removedAuraInstanceIDs
	local removedState
	if not f then
		removedState = "not seen in combat yet"
	elseif f.secret > 0 and f.readable == 0 then
		removedState = "SECRET in combat: snapshot-only (gray when the estimate reaches 0)"
	else
		removedState = ("readable in %d of %d combat events"):format(f.readable, f.readable + f.secret + f.absent)
	end
	return ("combat: no aura reads (blocked for addon code on Forever); a buff goes gray only when UNIT_AURA removedAuraInstanceIDs names its snapshot's instance ID (%s; %d removals matched) or its snapshot reaches 0"):format(
		removedState, payloadStats.removals)
end

-- UNIT_AURA payload readability in combat, as text for status.
function Buffs:GetPayloadText()
	local parts = {}
	for field, f in pairs(payloadStats.fields) do
		parts[#parts + 1] = ("%s readable %d / secret %d / absent %d"):format(field, f.readable, f.secret, f.absent)
	end
	table.sort(parts)
	return ("%d combat events (%d without updateInfo), %d removals, %d adds, %d refreshes matched; %s"):format(
		payloadStats.events, payloadStats.nilInfo, payloadStats.removals, payloadStats.adds, payloadStats.refreshes,
		#parts > 0 and table.concat(parts, "; ") or "no payload fields seen yet")
end

local function scanUnit(unit)
	local member = members[unit]
	if not member then return end
	if auraAccessBlocked() then
		scanUnitBlocked(unit)
		return
	end
	local situation = Buffs:GetSituation()
	local now = GetTime()
	local found = {}
	local unidentified = 0
	local exists = safeValue(UnitExists, unit)

	if exists ~= false and readAura then
		for index = 1, MAX_AURAS do
			local ok, aura = readAura(unit, index) -- through the aura guard (Buffs.AuraCall)
			if not ok then
				-- Blocked or failed (e.g. combat started between the check and the read): stop
				-- reading and keep what we know. An error already started the guard's cooldown.
				recordSecret("<read error>", situation)
				ns:Diagnose("auraReadError", "Group Buffs: reading auras failed (" .. tostring(aura) .. "); no aura reads until combat ends, timers use snapshots.", "General")
				scanUnitBlocked(unit)
				return
			end
			-- Secret check first: a secret is never compared (0.6.1).
			local secretAura = IsSecret(aura) or isSecretTable(aura)
			if not secretAura and aura == nil then break end
			checkStats[situation] = (checkStats[situation] or 0) + 1
			if secretAura or type(aura) ~= "table" then
				recordSecret("<aura table>", situation)
				unidentified = unidentified + 1
			else
				for _, field in ipairs(AURA_FIELDS) do
					local _, secret = getField(aura, field)
					if secret then recordSecret(field, situation) end
				end
				local name, nameSecret = getField(aura, "name")
				local spellId, idSecret = getField(aura, "spellId")
				local matched
				for _, def in ipairs(active) do
					if Buffs.AppliesTo(def, unit) then
						if (not idSecret and type(spellId) == "number" and def.matchIDs[spellId])
							or (not nameSecret and type(name) == "string" and def.matchNames[name]) then
							matched = def
							break
						end
					end
				end
				if matched then
					found[matched.key] = better(found[matched.key], makeEntry(unit, aura, "live", matched))
				elseif nameSecret and idSecret then
					unidentified = unidentified + 1
				end
			end
		end
	end

	local state = auraState[unit] or {}
	auraState[unit] = state
	wipe(state)
	for _, def in ipairs(active) do
		if Buffs.AppliesTo(def, unit) then
			local entry = found[def.key]
			local snap = getSnapshot(unit, def)
			if snap and not snapshotValid(snap, now) then snap = nil end

			if entry and (entry.timing == "readable" or entry.timing == "permanent") then
				-- Live data: refresh the snapshot (this also clears "estimated").
				snapshotFrom(unit, def, entry)
			elseif entry then
				-- Identified, but timing secret.
				if snap and not snap.unknownTime and (snap.instanceID == nil or entry.instanceID == nil or snap.instanceID == entry.instanceID) then
					applySnapshot(entry, snap)
					countReason("identified, timing secret: snapshot")
				else
					entry.source = entry.durationObject and "widget" or "unknown"
					countReason(entry.durationObject and "identified, timing secret, no snapshot: duration object"
						or "identified, timing secret, no snapshot, no duration object")
				end
			elseif exists == false or not readAura then
				entry = { state = "unknown", source = "unknown", why = readAura and "unit not available" or "no aura API" }
			elseif unidentified > 0 then
				-- Some auras can't be identified. No lookup can settle it (by-name doesn't work on
				-- Forever), so: the snapshot if there is one, else unknown. Never "missing".
				if snap and not snap.unknownTime then
					entry = { state = "present" }
					applySnapshot(entry, snap)
					entry.why = "identity secret; snapshot only"
					countReason("identity secret: snapshot only")
				else
					entry = { state = "unknown", source = "unknown", why = ("%d aura(s) on this unit are secret"):format(unidentified) }
					countReason("identity secret, no snapshot: unknown")
				end
			else
				setSnapshot(unit, def, nil)
				entry = { state = "missing", source = "live" }
			end
			entry.source = entry.source or "live"
			if entry.state == "present" then
				trackCharges(unit, def, entry)
			elseif entry.state == "missing" then
				dropChargeTrack(unit, def)
			end
			state[def.key] = entry
		end
	end
end

local function runScan()
	scanPending = false
	if not running then return end
	local any = false
	for unit in pairs(dirtyUnits) do
		dirtyUnits[unit] = nil
		if members[unit] then
			scanUnit(unit)
			any = true
		end
	end
	if any then notify("auras") end
end

function Buffs:ScheduleScan()
	if scanPending or not running then return end
	scanPending = true
	C_Timer.After(SCAN_DELAY, function() ns.SafeCall(runScan) end)
end

-- Rescans every roster unit right now (leaving combat: real values replace the snapshots).
function Buffs:RescanAllNow()
	if not running then return end
	for _, unit in ipairs(memberOrder) do dirtyUnits[unit] = true end
	runScan()
end

-- Entry for a unit and definition: { state = "present"|"missing"|"unknown", timing =
-- "readable"|"estimated"|"permanent"|"secret"|"none", expiration, duration, durationObject,
-- estimated, source = "live"|"snapshot"|"widget"|"unknown", why }. Not scanned yet = unknown.
local UNSCANNED = { state = "unknown", source = "unknown", why = "not scanned yet" }
function Buffs:GetEntry(unit, def)
	local state = auraState[unit]
	return (state and state[def.key]) or UNSCANNED
end

-- Remaining seconds for a readable or estimated entry, or nil.
function Buffs.Remaining(entry)
	if entry and (entry.timing == "readable" or entry.timing == "estimated") then
		return math.max(0, entry.expiration - GetTime())
	end
	return nil
end

-- Estimated entries that ran out are rescanned so the presence checks decide (tick).
local function expireEstimates()
	local now = GetTime()
	local any = false
	for unit, list in pairs(auraState) do
		for _, entry in pairs(list) do
			if entry.timing == "estimated" and entry.expiration <= now then
				dirtyUnits[unit] = true
				any = true
			end
		end
	end
	if any then Buffs:ScheduleScan() end
end

dropSnapshotsOutsideRoster = function()
	local keep = {}
	for _, unit in ipairs(memberOrder) do keep[memberKey(unit)] = true end
	for key in pairs(snapshots) do
		if not keep[key] then snapshots[key] = nil end
	end
	for key in pairs(chargeTrack) do
		if not keep[key] then chargeTrack[key] = nil end
	end
	for key in pairs(combatMarks) do
		if not keep[key] then combatMarks[key] = nil end
	end
end

local function snapshotCount()
	local n = 0
	for _, list in pairs(snapshots) do
		for _ in pairs(list) do n = n + 1 end
	end
	return n
end

-- Widget-path diagnosis text (engine side).
function Buffs:GetWidgetDiagnosis()
	local d = widgetDiag
	if d.apiMissing then return "C_UnitAuras.GetAuraDuration doesn't exist on this client" end
	if d.calls == 0 then
		return ("GetAuraDuration not needed yet out of combat (never called in combat: %d skipped)"):format(d.skippedInCombat or 0)
	end
	local text = ("GetAuraDuration: %d calls, %d objects, %d nil, %d errors, %d with a secret instance ID"):format(
		d.calls, d.objects, d.nils, d.errors, d.secretID)
	if d.lastError then text = text .. "; last error: " .. d.lastError end
	if d.blockedInCombat then text = text .. "; disabled in combat (blocked)" end
	text = text .. ("; never called in combat (%d skipped)"):format(d.skippedInCombat or 0)
	return text
end

---------------------------------------------------------------------------
-- Rank selection
---------------------------------------------------------------------------
-- Returns spellID, rank, note for casting `def` on `unit`.
function Buffs:GetCastSpell(def, unit)
	local highest = def.highest
	if not highest then return nil end
	if def.rankMethod ~= "api" and def.rankMethod ~= "table" then return highest.id, highest, def.rankNote end
	local member = members[unit]
	local level = member and member.level
	if unit == "player" or not level then
		return highest.id, highest, level and "highest" or "target level unknown; highest rank"
	end
	local known = def.knownRanks
	for i = #known, 1, -1 do
		local rank = known[i]
		if rank.level and level >= rank.level - RANK_LEVEL_GAP then
			return rank.id, rank, (i == #known) and "highest" or ("rank for level " .. level)
		end
	end
	return known[1].id, known[1], "target below every rank; lowest rank"
end

-- Rank position of a known rank, for display ("Rank 3").
function Buffs.RankNumber(def, rank)
	for i, r in ipairs(def.ranks) do
		if r == rank then return i end
	end
	return nil
end

---------------------------------------------------------------------------
-- Events and lifecycle
---------------------------------------------------------------------------
local ROSTER_EVENTS = { GROUP_ROSTER_UPDATE = true, PLAYER_ENTERING_WORLD = true, UNIT_NAME_UPDATE = true }
local SPELL_EVENTS = { SPELLS_CHANGED = true, LEARNED_SPELL_IN_TAB = true, LEARNED_SPELL_IN_SKILL_LINE = true, PLAYER_LEVEL_UP = true }

-- Roster units for an event's unit token. The same player can have several tokens (e.g. party1
-- and raid3); those are matched by GUID.
rosterUnitsFor = function(unit)
	if members[unit] then return { unit } end
	local out = {}
	if type(unit) ~= "string" or not (unit:match("^party") or unit:match("^raid") or unit == "player") then return out end
	local guid = safeValue(UnitGUID, unit)
	if not guid then return out end
	for _, other in ipairs(memberOrder) do
		if safeValue(UnitGUID, other) == guid then out[#out + 1] = other end
	end
	return out
end

local function markUnitDirty(unit)
	for _, rosterUnit in ipairs(rosterUnitsFor(unit)) do
		dirtyUnits[rosterUnit] = true
		Buffs:ScheduleScan()
	end
end

eventFrame:SetScript("OnEvent", ns.Protect(function(_, event, unit, info)
	if not running then return end
	if IsSecret(unit) then return end -- never used as a table key or compared (0.6.1)
	if event == "UNIT_AURA" then
		if auraAccessBlocked() then
			-- No aura reads now: use only what the event itself says.
			for _, rosterUnit in ipairs(rosterUnitsFor(unit)) do processCombatPayload(rosterUnit, info) end
		end
		markUnitDirty(unit)
	elseif ROSTER_EVENTS[event] then
		if event == "PLAYER_ENTERING_WORLD" then Buffs:RefreshDefinitions() end
		Buffs:ScheduleRoster()
	elseif SPELL_EVENTS[event] then
		Buffs:RefreshDefinitions()
	elseif event == "UNIT_LEVEL" then
		local member = members[unit]
		if member then
			readMember(member)
			notify("levels")
		end
	elseif event == "UNIT_CONNECTION" or event == "UNIT_FLAGS" then
		local member = members[unit]
		if member and readMember(member) then notify("flags") end
	elseif event == "PLAYER_REGEN_ENABLED" then
		-- Aura access is back: real values replace every snapshot right away.
		combatFlag = false
		readErrorAt = nil
		local current = combatStats.current
		if current then
			if current.removalsReadable then
				combatStats.withRemovals = combatStats.withRemovals + 1
			else
				combatStats.snapshotOnly = combatStats.snapshotOnly + 1
			end
			combatStats.current = nil
		end
		wipe(combatMarks)
		Buffs:RescanAllNow()
		-- Lockdown can outlast the event by a moment; make sure a real scan happens.
		C_Timer.After(0.5, function() ns.SafeCall(function() if not auraAccessBlocked() then Buffs:RescanAllNow() end end) end)
		notify("combatEnded")
	elseif event == "PLAYER_REGEN_DISABLED" then
		combatFlag = true
		combatCount = combatCount + 1
		combatStats.current = { removalsReadable = false }
		-- Once per session (0.4.1); per-combat counts are in /pathpack status.
		ns:Diagnose("presence", "Group Buffs: first combat this session: no aura reads; " .. Buffs:GetPresenceCheckText() .. ". (Logged once; /pathpack status counts every combat.)", "General")
		Buffs:RescanAllNow() -- turns live entries into snapshot estimates
		notify("combatStarted")
	end
end))

local EVENTS = {
	"UNIT_AURA", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD", "UNIT_NAME_UPDATE",
	"SPELLS_CHANGED", "LEARNED_SPELL_IN_TAB", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_LEVEL_UP",
	"UNIT_LEVEL", "UNIT_CONNECTION", "UNIT_FLAGS", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
}

local function tick()
	if not running then return end
	local changed = false
	for _, unit in ipairs(memberOrder) do
		if readMember(members[unit]) then changed = true end
	end
	if changed then notify("flags") end
	expireEstimates()
end

local function start()
	running = true
	-- The core keeps combatFlag current (0.6.0); lockdown only adds to it here.
	if InCombatLockdown and InCombatLockdown() then combatFlag = true end
	readAura = getAuraReader()
	for _, event in ipairs(EVENTS) do PathPack.SafeRegisterEvent(eventFrame, event) end
	Buffs:RefreshDefinitions()
	buildRoster()
	if ticker then ticker:Cancel() end
	ticker = C_Timer.NewTicker(TICK_INTERVAL, function() ns.SafeCall(tick) end)
end

local function stop()
	running = false
	eventFrame:UnregisterAllEvents()
	if ticker then ticker:Cancel() ticker = nil end
	wipe(auraState)
	wipe(dirtyUnits)
	wipe(snapshots) -- no scans while stopped, so snapshots would go stale
	wipe(combatMarks)
	wipe(chargeTrack)
end

-- Buffs:Acquire(owner) starts the engine (first owner); Buffs:Release(owner) stops it (last owner).
function Buffs:Acquire(owner)
	owners[owner] = true
	if not running then start() end
end

function Buffs:Release(owner)
	owners[owner] = nil
	if running and next(owners) == nil then stop() end
end

function Buffs:IsRunning() return running end

-- Buffs:OnChanged(fn) calls fn(reason): "defs", "roster", "auras", "flags", "levels",
-- "combatStarted", "combatEnded".
function Buffs:OnChanged(fn)
	if type(fn) == "function" then table.insert(listeners, fn) end
end

-- Re-resolve definitions when a spell-learning event arrives while the engine is stopped,
-- so status and the first open are accurate.
ns:On("SPELLS_CHANGED", function() if not running then defsResolved = false end end)

---------------------------------------------------------------------------
-- /pathpack status
---------------------------------------------------------------------------
local function describeRanks(def)
	local parts = {}
	for i, rank in ipairs(def.ranks) do
		parts[#parts + 1] = ("%d:%s%s%s"):format(i, tostring(rank.id or rank.entry),
			rank.known and "+" or "-", rank.level and ("@" .. rank.level) or "")
	end
	return table.concat(parts, " ")
end

function Buffs:GetStatusLines()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
	if running then Buffs:RefreshDefinitions() else defsResolved = false; Buffs:GetActiveDefinitions() end

	add("Engine: %s (%s)", running and "running" or "stopped", running and "a window needs it" or "no buff window is open")
	add("Registered definitions: %d, active: %d", #registered, #active)
	local reason = Buffs:GetInactiveReason()
	if reason then add("|cffffd100Quiet:|r %s", reason) end
	for _, def in ipairs(registered) do
		if def.active then
			add("  |cff40ff40%s|r [%s]: cast %s (ID %d, rank %d of %d known), ranks %s", def.displayName, def.moduleId,
				tostring(def.name), def.highest.id, #def.knownRanks, #def.ranks, describeRanks(def))
			add("    rank selection: %s (%s)%s", def.rankMethod, tostring(def.rankNote), def.selfOnly and "; self only" or "")
			local groupParts = {}
			for _, rank in ipairs(def.groupRanks) do
				groupParts[#groupParts + 1] = ("%s%s"):format(tostring(rank.id or rank.entry), rank.known and "+" or "-")
			end
			if #groupParts > 0 then add("    group version (not cast yet): %s", table.concat(groupParts, " ")) end
		else
			add("  |cff888888%s|r [%s]: inactive (%s)", def.displayName, def.moduleId, tostring(def.reason))
		end
	end
	add("Rank-selection rule: target level >= rank level - %d; methods: api = client GetSpellLevelLearned, table = verified table, off = highest rank", RANK_LEVEL_GAP)

	if running then
		add("Roster: %s; self %d, party %d, raid %d%s", rosterMode, counts.self, counts.party, counts.raid,
			#counts.raidGroups > 0 and (" (" .. table.concat(counts.raidGroups, " ") .. ")") or "")
		local present, missing, unknown, secretTiming = 0, 0, 0, 0
		for _, unit in ipairs(memberOrder) do
			for _, def in ipairs(active) do
				if Buffs.AppliesTo(def, unit) then
					local entry = Buffs:GetEntry(unit, def)
					if entry.state == "present" then
						present = present + 1
						if entry.timing == "secret" or entry.timing == "none" then secretTiming = secretTiming + 1 end
					elseif entry.state == "missing" then missing = missing + 1
					else unknown = unknown + 1 end
				end
			end
		end
		add("Buff states: %d present (%d with secret timing), %d missing, %d unknown", present, secretTiming, missing, unknown)
		local sources = {}
		for _, def in ipairs(active) do
			local per = {}
			for _, unit in ipairs(memberOrder) do
				if Buffs.AppliesTo(def, unit) then
					local entry = Buffs:GetEntry(unit, def)
					local source = entry.source or "live"
					if source == "snapshot" then source = "snapshot (estimated)" end
					if entry.state == "present" and entry.timing == "secret" and entry.durationObject then source = "widget" end
					per[source] = (per[source] or 0) + 1
				end
			end
			local parts = {}
			for source, n in pairs(per) do parts[#parts + 1] = source .. " " .. n end
			table.sort(parts)
			sources[#sources + 1] = def.displayName .. ": " .. table.concat(parts, ", ")
		end
		add("Buff sources: %s", #sources > 0 and table.concat(sources, "; ") or "none")
	else
		add("Roster: not built (engine stopped)")
	end

	if not running then getAuraReader() end -- fills auraApiName
	add("Aura API: %s; GetAuraDuration: %s; spell-name lookup: not used (GetAuraDataBySpellName %s; found nothing on Forever)",
		auraApiName,
		Buffs.HasAuraApi("GetAuraDuration") and "yes" or "no",
		Buffs.HasAuraApi("GetAuraDataBySpellName") and "exists" or "missing")
	add("Aura guard: %s", Buffs:GetGuardText())
	local inProgress = combatStats.current and 1 or 0
	add("Combats this session: %d seen, %d snapshot-only (removedAuraInstanceIDs never readable), %d with readable removals%s",
		combatCount, combatStats.snapshotOnly, combatStats.withRemovals, inProgress > 0 and ", 1 in progress" or "")
	local checked = {}
	for situation, n in pairs(checkStats) do checked[#checked + 1] = ("%s: %d"):format(situation, n) end
	table.sort(checked)
	add("Auras checked: %s", #checked > 0 and table.concat(checked, "; ") or "none yet")
	local fields = {}
	for field, stats in pairs(secretStats) do
		local parts = {}
		for situation, n in pairs(stats) do parts[#parts + 1] = ("%s %d"):format(situation, n) end
		table.sort(parts)
		fields[#fields + 1] = ("%s (%s)"):format(field, table.concat(parts, ", "))
	end
	table.sort(fields)
	if #fields > 0 then
		add("Secret aura fields: |cffff4040%s|r", table.concat(fields, "; "))
	else
		add("Secret aura fields: none seen (issecretvalue %s)", type(issecretvalue) == "function" and "present" or "missing")
	end
	add("Snapshots: %d stored (in memory; estimated timers in combat)", snapshotCount())
	for _, def in ipairs(active) do
		if def.display == "charges" then
			local info = chargeInfo[def.key]
			local secretParts = {}
			if info then
				for situation, n in pairs(info.secret) do secretParts[#secretParts + 1] = ("%s %d"):format(situation, n) end
				table.sort(secretParts)
			end
			add("Charges (%s): field %s, current %s / max %s, secret: %s", def.displayName,
				info and info.field or "not seen yet (applications expected)",
				tostring(info and info.current or "?"), tostring(info and info.max or "?"),
				#secretParts > 0 and table.concat(secretParts, ", ") or "never seen secret")
		end
	end
	add("In-combat presence check: %s", Buffs:GetPresenceCheckText())
	add("Aura access now: %s", auraAccessBlocked() and "blocked (no aura reads; snapshots + UNIT_AURA payload)" or "allowed (full scans)")
	add("UNIT_AURA payload in combat: %s", Buffs:GetPayloadText())
	add("Widget path (engine): %s", Buffs:GetWidgetDiagnosis())
	local reasons = {}
	for reason, n in pairs(reasonStats) do reasons[#reasons + 1] = ("%s %d"):format(reason, n) end
	table.sort(reasons)
	add("Secret-timing outcomes: %s", #reasons > 0 and table.concat(reasons, "; ") or "none yet")
	add("Situation now: %s", Buffs:GetSituation())
	return lines
end

ns:AddStatusSection("Group Buffs (engine)", function() return Buffs:GetStatusLines() end)
