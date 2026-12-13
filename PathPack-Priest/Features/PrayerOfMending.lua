-- Prayer of Mending Tracker (0.7.0)
--
-- Shows where your Prayer of Mending (PoM) is: the holder, the time left on the current jump and
-- the charges (jumps) left. On WoW Forever PoM is the 31-point Holy talent. It sits on one group
-- member, heals them the next time they take damage or get a direct heal, then jumps to another
-- group member within 20 yards. Up to 5 jumps; each jump resets the 30 s duration. One PoM per
-- priest: a new cast replaces the old one wherever it is.
--
-- Spells: the cast IDs and the buff IDs are built at runtime.
--   * Seeds (0.7.1): the IDs confirmed on WoW Forever (cast 401859 1240826 1240827, buff 401877
--     1240848), then PoM IDs from other clients (cast 33076 48112 48113, buff 41635 48110 48111).
--     Only those that exist on this client count.
--   * The localized PoM name, read from the client for any seed that exists ("Prayer of Mending" if
--     none does), and C_Spell.GetSpellInfo(name) for the ID the client knows under that name.
--   * A spellbook scan: every known, non-passive entry with that name (every rank).
--   * Buff IDs found by name on a real aura (out of combat) are added to the buff set and logged.
--   The tracker only runs while one of the cast IDs is known (re-checked on spell and talent changes).
--
-- Tracking tiers (chosen at runtime; /pathpack status says which one is active)
--   1. Cast: UNIT_SPELLCAST_SENT (target name) + UNIT_SPELLCAST_SUCCEEDED (spell ID). A PoM cast
--      starts our own 30 s clock (GetTime(), plain arithmetic, never on aura data). A secret target
--      name is kept as is and only ever passed to FontString:SetText. A new cast resets everything.
--   2. Aura scan: whenever aura reads are allowed (out of combat, no encounter, no recent aura API
--      error), "player" and the party/raid units are scanned for the PoM buff cast by you
--      (HELPFUL|PLAYER filter + sourceUnit check). Holder, expirationTime and applications/charges
--      (jumps left) replace the cast guess. Runs on PLAYER_REGEN_ENABLED, ENCOUNTER_END,
--      GROUP_ROSTER_UPDATE, UNIT_AURA for group units while out of combat, and shortly after a cast.
--   3. Display passthrough (0.7.2; replaces 0.7.1's disabled combat-payload tier). Two parts:
--      a) Per-unit listener (an experiment, measured in /pathpack status): one hidden event frame per
--         group unit (player + party1-4, or raid1-N), each with RegisterUnitEvent("UNIT_AURA", unit).
--         Rebuilt on GROUP_ROSTER_UPDATE out of combat (queued until combat ends). In combat:
--           * every payload field (isFullUpdate, addedAuras, updatedAuraInstanceIDs,
--             removedAuraInstanceIDs) is checked with issecretvalue / issecrettable first, and each
--             event counts as readable or secret for that unit;
--           * a readable payload is walked (added auras, updated IDs re-read with
--             C_UnitAuras.GetAuraDataByAuraInstanceID); otherwise the unit's slots are read with
--             GetAuraSlots(unit, "HELPFUL") + GetAuraDataBySlot (coalesced, at most every 0.1 s);
--           * our PoM = a plain spellId in the buff ID set AND
--             IsAuraFilteredOutByInstanceID(unit, auraInstanceID, "HELPFUL|PLAYER") returning a plain
--             false. sourceUnit is never read;
--           * found: that unit is the holder (its name goes to SetText, secret or not), the time comes
--             from GetAuraDuration -> Cooldown:SetCooldownFromDurationObject (the client draws it) and
--             the charges from GetAuraApplicationDisplayCount -> SetText. State: confirmed (live);
--           * a readable removal of the tracked (plain) auraInstanceID on the holder clears the holder
--             ("jumped — holder not seen") until the next unit shows it (a jump).
--         Every API call is wrapped: its first error marks that call unsupported for the session. If
--         after a combat no payload was readable and no slot read gave a plain aura, the listener
--         turns itself off for the session and combat UNIT_AURA events return at once (0.7.1's
--         early-return behavior).
--      b) Client-drawn overlay: what ElvUI actually uses on Forever for its raid-frame HoT indicators
--         (oUF.isModern is true there, so oUF's payload path never runs; ElvUI builds AuraContainer
--         frames instead). One AuraContainer per group unit, each with one aura slot filtered
--         "HELPFUL|PLAYER" to the PoM buff IDs, stacked over the tracker frame. The client shows the
--         slot's button only on the unit that has your PoM and wires its icon, duration bar, cooldown
--         and charge count itself (button:SetIcon / SetDurationBar / SetDurationCooldown /
--         SetApplicationCount); we only add the unit's name (SetText). Nothing comes back to Lua, so
--         nothing is decided from it. Built and changed out of combat only, on a host frame parented
--         to UIParent (never to the tracker frame, so the tracker can't become protected). An error
--         creating containers turns the overlay off for the session. Option "Client-drawn live
--         overlay" (default on).
--         0.7.3 (confirmed working in combat on Forever): each slot button is built in independent
--         steps (frame, background, icon, timer, name, charges, tag), each pcall'd, counted in
--         diag.overlay.steps and logged once on failure; every FontString gets its font before any
--         text (0.7.2 died on "Font not set" right after the client wired the icon: a bare icon). The
--         button is the tracker's size and layout with an opaque background, one level above it, so
--         a filled slot fully covers the tracker; with no slot shown the tracker is what you see.
--         Test overlay (settings, out of combat) adds one of your own buffs to the "player"
--         container's spell list for 15 s.
--      Tier 1 (cast timer) stays the fallback whenever tier 3 sees nothing; tier 2 is unchanged.
--
-- Display states: active (confirmed), active (estimated: our clock only, dimmer text and "est."; not
-- "~", which Expressway draws like a minus),
-- unconfirmed (our clock ran out in combat: "PoM: last on <name>" + "unconfirmed", gray, until the
-- next cast or the after-combat rescan), hidden (nothing out; unless "Always show" is on or the frame
-- is unlocked for moving).
--
-- Secret values: every value read from an event payload, aura or unit API is checked with
-- PathPack.IsSecret FIRST, before any comparison (even `== nil`), arithmetic, string op or branch
-- (0.7.1). Secret values only go into FontString:SetText. No combat log, no secure frames, no protected actions.
--
-- Saved (per character, through the core): options in PathPackCharDB.options.Priest.pomTracker
-- (alwaysShow, showCharges, scale, lockDefaulted, saved = the PoM out at logout so a /reload keeps
-- the timer; written at logout / reload only); frame position and lock in PathPackCharDB.frames.priestPomTracker.
local _, ns = ...
if not ns.ok then return end

local PathPack = ns.PathPack
local MODULE_ID = ns.MODULE_ID

-- Needs the Panel and Theme (API 2) and feature options (PathPack 0.4.0).
if (PathPack.API_VERSION or 0) < 2 or type(PathPack.Panel) ~= "table" or type(PathPack.Theme) ~= "table"
	or type(PathPack.GetFeatureOption) ~= "function" or type(PathPack.SetFeatureOption) ~= "function" then
	PathPack:Print(("The Prayer of Mending Tracker needs PathPack 0.4.0 or newer (you have %s). Update PathPack to get it; Dark Sacrifice Guard and the buffs still work."):format(
		tostring(PathPack.VERSION or "?")), MODULE_ID)
	return
end

local Panel = PathPack.Panel
local Theme = PathPack.Theme
local IsSecret = PathPack.IsSecret
local protect = PathPack.Protect or function(fn) return fn end

local FEATURE_ID = "pomTracker"
local PANEL_KEY = "priestPomTracker"

local DURATION = 30                -- seconds per jump
local MAX_CHARGES = 5              -- jumps per cast
-- Confirmed on WoW Forever (client 1.60.1, 0.7.1) first; IDs from other clients after them as a
-- fallback (only those that exist here count). Runtime discovery still adds any other rank.
local CAST_SEEDS = { 401859, 1240826, 1240827, 33076, 48112, 48113 }
local BUFF_SEEDS = { 401877, 1240848, 41635, 48110, 48111 }
local FALLBACK_NAME = "Prayer of Mending"
local FALLBACK_ICON = "Interface\\Icons\\Spell_Holy_PrayerOfMendingtga"

local SENT_WINDOW = 5              -- a SUCCEEDED this long after a SENT uses that SENT's target
local CAST_GRACE = 1.5             -- an aura scan finding nothing this soon after a cast is ignored
local CONFIRM_DELAYS = { 0.3, 1.0 } -- aura scans after a cast (out of combat)
local RESYNC_DELAYS = { 0.2, 1.0 } -- aura scans after combat / an encounter (lockdown can outlast the event)
local SCAN_DELAY = 0.1             -- UNIT_AURA bursts are coalesced
local SPELL_DELAY = 0.2            -- spell/talent event bursts are coalesced
local READ_RETRY = 10              -- no aura API calls this long after one errored
local MAX_AURAS = 40
local EXPIRE_SLACK = 0.5

local SCALE_MIN, SCALE_MAX, SCALE_STEP, SCALE_DEFAULT = 50, 200, 5, 100
local FRAME_W, FRAME_H = 196, 38
local ICON_SIZE = 32
local PAD = 3
local BAR_H = 8
local DEFAULT_POINT = { "CENTER", "CENTER", 0, -170 }

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local running = false   -- feature enabled (OnEnable .. OnDisable)
local known = false     -- the player knows PoM
local eventFrame = CreateFrame("Frame")
local frame

-- Current PoM (nil = none known). Times are GetTime().
--   holderRaw    name as received (may be secret; display only)
--   holderPlain  plain name or nil
--   holderUnit   plain unit token or nil
--   holderClass  plain class file or nil
--   expiresAt    plain number (our clock, or the aura's plain expirationTime)
--   charges      plain number or nil; chargesRaw: secret count (display only)
--   basis        "cast" | "aura" | "live" | "saved"
--   confirmedAt  when an aura (scan or live listener) last confirmed it
--   castAt       when the cast that made it succeeded
--   instanceID   plain auraInstanceID or nil (only a plain one is ever compared)
--   liveIIDRaw   the live aura's instance ID as received (may be secret; only passed to aura APIs)
--   durationObj  duration object from GetAuraDuration (display only); durationSeq bumps per new one
--   unconfirmed  true: our clock ran out while aura data was restricted
--   holderLost   true: it left the holder in combat and the new holder wasn't seen
local pom

local combatFlag = false
local combatStartedAt
local encounter = false
local readErrorAt
local lastSent          -- { targetRaw, targetPlain, castGUID (plain or nil), spellID (plain or nil), at }

local diag = {
	castIDs = {}, buffIDs = {}, name = FALLBACK_NAME, nameFrom = "fallback", knownVia = nil,
	scans = 0, blockedScans = 0, lastScan = nil, lastScanResult = "not scanned yet",
	auraErrors = 0, lastAuraError = nil,
	casts = 0, castSecret = 0, sentSecretTarget = 0, chargesSecretShown = 0,
	nameSource = nil,    -- where the last cast's holder name came from (0.7.3)
	knownDeferred = 0,   -- "not known" answers in combat, deferred until it ends (0.7.3)
	-- Tier 3a: per-unit listener (combat only; see the header)
	live = {
		perUnit = {},        -- [unit] = { readable = n, secret = n } combat UNIT_AURA payloads
		calls = {},          -- [api] = { ok, err, secret, off, lastErr }
		combatEvents = 0, combats = 0,
		addedPlainID = 0, addedSecretID = 0, slotAurasPlain = 0, slotAurasSecret = 0,
		found = 0, jumps = 0, removals = 0, notMine = 0, ownerUnknown = 0, cooldownErr = nil,
		lastFoundUnit = nil, lastFoundAt = nil,
	},
	-- Tier 3b: client-drawn overlay (AuraContainer)
	-- steps: [step] = { ok, failed, lastErr } per button setup step (0.7.3)
	overlay = { state = "not built", err = nil, containers = 0, buttons = 0, wired = {}, missing = {}, steps = {} },
}

local LIVE_APIS = { "GetAuraSlots", "GetAuraDataBySlot", "GetAuraDataByAuraInstanceID",
	"IsAuraFilteredOutByInstanceID", "GetAuraDuration", "GetAuraApplicationDisplayCount" }
for _, api in ipairs(LIVE_APIS) do diag.live.calls[api] = { ok = 0, err = 0, secret = 0 } end

local logged = {}
local function log(text) PathPack:Debug("PoM Tracker: " .. tostring(text), MODULE_ID) end
local function logOnce(key, text)
	if logged[key] then return end
	logged[key] = true
	log(text)
end

---------------------------------------------------------------------------
-- Small helpers (secret-safe)
---------------------------------------------------------------------------
local function safeValue(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, value = pcall(fn, ...)
	if not ok or IsSecret(value) then return nil end
	return value
end

-- Secret value, or a secret table (issecrettable): neither may be compared, tested or indexed.
local function isSecretTable(t)
	if IsSecret(t) then return true end
	if type(issecrettable) == "function" then
		local ok, secret = pcall(issecrettable, t)
		if ok and not IsSecret(secret) and secret == true then return true end
	end
	return false
end

-- The value if it's plain, else nil.
local function plain(value)
	if isSecretTable(value) or value == nil then return nil end
	return value
end

-- "There is a value" without ever comparing a secret: secret counts as present (0.7.1).
local function hasValue(value)
	if isSecretTable(value) then return true end
	return value ~= nil
end

-- t[key] as it is (secret or not); nil when it can't be read.
local function rawField(t, key)
	if isSecretTable(t) or t == nil or type(t) ~= "table" then return nil end
	local ok, value = pcall(function() return t[key] end)
	if not ok then return nil end
	return value
end

-- t[key] if plain; second result true when it exists but is secret (or unreadable).
local function plainField(t, key)
	if isSecretTable(t) or t == nil or type(t) ~= "table" then return nil, true end
	local ok, value = pcall(function() return t[key] end)
	if not ok then return nil, true end
	if isSecretTable(value) then return nil, true end
	return value, false
end

-- A plain table copy of a payload list, or nil + "secret" | "absent".
local function plainList(list)
	if isSecretTable(list) then return nil, "secret" end
	if list == nil then return nil, "absent" end
	if type(list) ~= "table" then return nil, "secret" end
	local out, secret = {}, false
	local ok = pcall(function()
		for i, v in ipairs(list) do
			if isSecretTable(v) then secret = true end
			out[i] = v
		end
	end)
	if not ok or secret then return nil, "secret" end
	return out, "readable"
end

local function inCombat()
	return combatFlag or (InCombatLockdown and InCombatLockdown()) and true or false
end

local function groupUnits()
	local units = { "player" }
	if IsInRaid and IsInRaid() then
		local n = safeValue(GetNumGroupMembers) or 0
		for i = 1, min(n, 40) do units[#units + 1] = "raid" .. i end
	else
		local n = (GetNumSubgroupMembers and safeValue(GetNumSubgroupMembers)) or 0
		for i = 1, min(n, 4) do units[#units + 1] = "party" .. i end
	end
	return units
end

local function unitName(unit)
	local ok, name = pcall(UnitName, unit)
	if not ok then return nil, nil end
	if IsSecret(name) then return nil, name end
	if type(name) ~= "string" or name == "" or name == UNKNOWNOBJECT then return nil, nil end
	return name, name
end

local function unitClass(unit)
	if not unit then return nil end
	local ok, _, classFile = pcall(UnitClass, unit)
	if ok and type(classFile) == "string" and not IsSecret(classFile) then return classFile end
	return nil
end

local function stripRuleset(name)
	-- Forever has no rulesets in names, but a "Name-Something" from another client generation is cut.
	return (name:gsub("%-.*$", ""))
end

-- Group unit whose plain name is `name`, or nil. On WoW Forever characters have surnames: a cast's
-- target text can be the full "Name Surname" while UnitName (and raid frames) give only "Name"
-- (0.7.3). So an exact match wins, else the one unit whose name is followed by a space. Two
-- candidates (two "Name ..." in the group) count as no match.
local function unitByName(name)
	if type(name) ~= "string" or name == "" then return nil end
	name = stripRuleset(name)
	local exact, prefixed, count = nil, nil, 0
	for _, unit in ipairs(groupUnits()) do
		local n = unitName(unit)
		if n then
			if n == name then
				exact = exact or unit
			elseif name:sub(1, #n + 1) == n .. " " then
				if prefixed == nil or not safeValue(UnitIsUnit, prefixed, unit) then count = count + 1 end
				prefixed = prefixed or unit
			end
		end
	end
	if exact then return exact end
	if count == 1 then return prefixed end
	return nil
end

local function classColor(classFile)
	if type(classFile) ~= "string" then return nil end
	local color
	if C_ClassColor and C_ClassColor.GetClassColor then
		local ok, c = pcall(C_ClassColor.GetClassColor, classFile)
		if ok and type(c) == "table" then color = c end
	end
	color = color or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile])
	if color and type(color.r) == "number" then return color.r, color.g, color.b end
	return nil
end

-- Theme color with a fallback (older cores may not have every token).
local function themeColor(token, r, g, b, a)
	local tr, tg, tb, ta = Theme:Get(token)
	if type(tr) == "number" then return tr, tg, tb, ta or 1 end
	return r, g, b, a or 1
end

local function formatSeconds(left)
	left = max(0, left)
	if left >= 10 then return ("%d"):format(ceil(left - 0.001)) end
	return ("%.1f"):format(left)
end

---------------------------------------------------------------------------
-- Spells: ID sets, name, known check
---------------------------------------------------------------------------
local castIDs, buffIDs = {}, {}
local pomName = FALLBACK_NAME
local nameCache = {}  -- [spellID] = true/false

local function spellName(spellID)
	if C_Spell and C_Spell.GetSpellName then
		local name = safeValue(C_Spell.GetSpellName, spellID)
		if type(name) == "string" and name ~= "" then return name end
	end
	if GetSpellInfo then
		local name = safeValue(GetSpellInfo, spellID)
		if type(name) == "string" and name ~= "" then return name end
	end
	return nil
end

local function spellTexture(spellID)
	if C_Spell and C_Spell.GetSpellTexture then
		local texture = safeValue(C_Spell.GetSpellTexture, spellID)
		if texture then return texture end
	end
	if GetSpellTexture then
		local texture = safeValue(GetSpellTexture, spellID)
		if texture then return texture end
	end
	return nil
end

local function idByName(name)
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, name)
		if ok and type(info) == "table" and not IsSecret(info) then
			local id = plain(info.spellID)
			if type(id) == "number" then return id end
		end
	elseif GetSpellInfo then
		local ok, _, _, _, _, _, _, id = pcall(GetSpellInfo, name)
		if ok and type(id) == "number" and not IsSecret(id) then return id end
	end
	return nil
end

-- Known, non-passive spellbook entries named `name` (every rank).
local function scanSpellbook(name)
	local found = {}
	if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and C_SpellBook.GetSpellBookSkillLineInfo
		and C_SpellBook.GetSpellBookItemInfo then
		local bank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
		local futureType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.FutureSpell
		for line = 1, C_SpellBook.GetNumSpellBookSkillLines() or 0 do
			local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
			if info and info.itemIndexOffset and info.numSpellBookItems then
				for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
					local item = C_SpellBook.GetSpellBookItemInfo(slot, bank)
					local id, itemName = item and plain(item.spellID), item and plain(item.name)
					if type(id) == "number" and itemName == name
						and (futureType == nil or plain(item.itemType) ~= futureType) and not plain(item.isPassive) then
						found[id] = true
					end
				end
			end
		end
	elseif GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName and GetSpellBookItemInfo then
		local bookType = BOOKTYPE_SPELL or "spell"
		for tab = 1, GetNumSpellTabs() do
			local _, _, offset, numSlots = GetSpellTabInfo(tab)
			for slot = (offset or 0) + 1, (offset or 0) + (numSlots or 0) do
				local itemType, id = GetSpellBookItemInfo(slot, bookType)
				if itemType == "SPELL" and type(id) == "number" and GetSpellBookItemName(slot, bookType) == name then
					found[id] = true
				end
			end
		end
	end
	return found
end

local KNOWN_APIS = {
	{ "IsPlayerSpell", function() return IsPlayerSpell end },
	{ "IsSpellKnownOrOverridesKnown", function() return IsSpellKnownOrOverridesKnown end },
	{ "IsSpellKnown", function() return IsSpellKnown end },
	{ "C_SpellBook.IsSpellKnown", function() return C_SpellBook and C_SpellBook.IsSpellKnown end },
}

local function isKnownID(spellID)
	for _, api in ipairs(KNOWN_APIS) do
		local fn = api[2]()
		if type(fn) == "function" then
			local ok, result = pcall(fn, spellID)
			if ok and not IsSecret(result) and result then return true, api[1] end
		end
	end
	return false, nil
end

-- Rebuilds the ID sets and the known flag. Returns the new known flag.
local function resolveSpells()
	-- Name: from the first seed that exists on this client.
	pomName, diag.nameFrom = FALLBACK_NAME, "fallback (no seed ID exists here)"
	for _, list in ipairs({ CAST_SEEDS, BUFF_SEEDS }) do
		for _, id in ipairs(list) do
			local name = spellName(id)
			if name then
				pomName, diag.nameFrom = name, "spell " .. id
				break
			end
		end
		if diag.nameFrom ~= "fallback (no seed ID exists here)" then break end
	end

	local cast, buff = {}, {}
	for _, id in ipairs(CAST_SEEDS) do
		if spellName(id) then cast[id] = true end
	end
	for _, id in ipairs(BUFF_SEEDS) do
		if spellName(id) then buff[id] = true end
	end
	for id in pairs(buffIDs) do buff[id] = true end -- learned from auras this session
	local byName = idByName(pomName)
	if byName then cast[byName] = true end
	local ok, book = pcall(scanSpellbook, pomName)
	if not ok then
		log("spellbook scan failed: " .. tostring(book))
		book = {}
	end
	for id in pairs(book) do cast[id] = true end

	local isKnown, via = false, nil
	if next(book) then
		isKnown, via = true, "spellbook"
	else
		for id in pairs(cast) do
			local k, api = isKnownID(id)
			if k then isKnown, via = true, api .. " (" .. id .. ")" break end
		end
	end

	castIDs, buffIDs = cast, buff
	wipe(nameCache)
	diag.name, diag.knownVia = pomName, via
	local function sorted(set)
		local list = {}
		for id in pairs(set) do list[#list + 1] = id end
		table.sort(list)
		return list
	end
	diag.castIDs, diag.buffIDs = sorted(cast), sorted(buff)
	return isKnown
end

-- Is this (plain) spell ID a PoM cast? Any rank, by ID set or by name.
local function isPoMSpell(spellID)
	if type(spellID) ~= "number" then return false end
	if castIDs[spellID] then return true end
	local cached = nameCache[spellID]
	if cached ~= nil then return cached end
	local name = spellName(spellID)
	if name == nil then return false end
	nameCache[spellID] = (name == pomName)
	return nameCache[spellID]
end

-- Is this aura (by plain spellId / name) a PoM buff? Learns new buff IDs matched by name.
local function isPoMAura(spellId, name)
	if type(spellId) == "number" and (buffIDs[spellId] or castIDs[spellId]) then return true, "spell ID" end
	if type(name) == "string" and name == pomName then
		if type(spellId) == "number" and not buffIDs[spellId] then
			buffIDs[spellId] = true
			diag.buffIDs[#diag.buffIDs + 1] = spellId
			log(("learned PoM buff spell ID %d (matched by name \"%s\")."):format(spellId, name))
		end
		return true, "name"
	end
	return false, nil
end

local function pomTexture()
	for id in pairs(castIDs) do
		local tex = spellTexture(id)
		if tex then return tex end
	end
	return FALLBACK_ICON
end

---------------------------------------------------------------------------
-- Options
---------------------------------------------------------------------------
local function option(key)
	return PathPack:GetFeatureOption(MODULE_ID, FEATURE_ID, key)
end

local function setRaw(key, value)
	-- Keys not listed in `options` are stored as is by the core (per character).
	PathPack:SetFeatureOption(MODULE_ID, FEATURE_ID, key, value)
end

local function getScale()
	local v = tonumber(option("scale"))
	if not v then return SCALE_DEFAULT end
	return max(SCALE_MIN, min(SCALE_MAX, floor(v / SCALE_STEP + 0.5) * SCALE_STEP))
end

---------------------------------------------------------------------------
-- Aura guard: the only place this file calls an aura API.
---------------------------------------------------------------------------
local function restrictionState(which)
	local get = C_RestrictedActions and C_RestrictedActions.GetAddOnRestrictionState
	local enum = Enum and Enum.AddOnRestrictionType
	if type(get) ~= "function" or type(enum) ~= "table" or enum[which] == nil then return nil end
	local ok, state = pcall(get, enum[which])
	if not ok or IsSecret(state) or type(state) ~= "number" then return nil end
	return state
end

-- Returns allowed, reason.
local function canReadAuras()
	if combatFlag then return false, "combat" end
	if InCombatLockdown and InCombatLockdown() then return false, "combat lockdown" end
	if encounter then
		local state = restrictionState("Encounter")
		if state == nil or state > 0 then return false, "encounter" end
	end
	if readErrorAt and (GetTime() - readErrorAt) < READ_RETRY then return false, "cooldown after an aura API error" end
	return true, nil
end

-- Reads one helpful aura cast by the player. Returns ok, aura-table-or-nil.
local function readAura(unit, index)
	if not canReadAuras() then return false, "blocked" end
	local ok, a, b, c, d, e, f, g, h, i, j
	if C_UnitAuras and C_UnitAuras.GetAuraDataByIndex then
		ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, "HELPFUL|PLAYER")
		if ok then return true, a end
	elseif UnitAura then
		ok, a, b, c, d, e, f, g, h, i, j = pcall(UnitAura, unit, index, "HELPFUL|PLAYER")
		if ok then
			if not IsSecret(a) and a == nil then return true, nil end
			-- name, icon, count, dispelType, duration, expirationTime, source, isStealable, shouldConsolidate, spellId
			return true, { name = a, icon = b, applications = c, duration = e, expirationTime = f, sourceUnit = g, spellId = j }
		end
	else
		return false, "no aura API"
	end
	diag.auraErrors = diag.auraErrors + 1
	diag.lastAuraError = tostring(a)
	readErrorAt = GetTime()
	logOnce("auraError", ("aura API failed (%s); no aura reads for %ds or until combat ends."):format(tostring(a), READ_RETRY))
	return false, tostring(a)
end

-- Is the aura's source the player? true / false / nil (unknown: secret or missing).
local function auraFromPlayer(aura)
	local source, secret = plainField(aura, "sourceUnit")
	if type(source) == "string" then
		local same = safeValue(UnitIsUnit, source, "player")
		if same ~= nil then return same and true or false end
	end
	local fromPlayer, fpSecret = plainField(aura, "isFromPlayerOrPlayerPet")
	if type(fromPlayer) == "boolean" then return fromPlayer end
	if secret or fpSecret then return nil end
	return nil
end

-- Plain charges (jumps left) from an aura; or nil + the secret raw value for display.
local function auraCharges(aura)
	local secretRaw
	for _, key in ipairs({ "applications", "charges" }) do
		local raw = rawField(aura, key)
		if hasValue(raw) then
			if IsSecret(raw) then
				secretRaw = secretRaw or raw
			elseif type(raw) == "number" and raw > 0 then
				return raw, nil
			end
		end
	end
	return nil, secretRaw
end

---------------------------------------------------------------------------
-- Saving across /reload
---------------------------------------------------------------------------
local function save()
	if not pom or pom.unconfirmed then
		setRaw("saved", nil)
		return
	end
	local left = pom.expiresAt - GetTime()
	if left <= 0 then
		setRaw("saved", nil)
		return
	end
	setRaw("saved", {
		expiresWall = time() + left,
		holder = pom.holderPlain,
		holderClass = pom.holderClass,
		charges = pom.charges,
		maxCharges = pom.maxCharges,
		savedWall = time(),
	})
end

local function restoreSaved()
	local saved = option("saved")
	if type(saved) ~= "table" or type(saved.expiresWall) ~= "number" then return false end
	setRaw("saved", nil)
	local left = saved.expiresWall - time()
	if left <= 0 or left > DURATION + 2 then return false end
	local holder = type(saved.holder) == "string" and saved.holder or nil
	pom = {
		holderRaw = holder, holderPlain = holder, holderUnit = holder and unitByName(holder),
		holderClass = type(saved.holderClass) == "string" and saved.holderClass or nil,
		expiresAt = GetTime() + left,
		charges = tonumber(saved.charges), maxCharges = tonumber(saved.maxCharges) or MAX_CHARGES,
		basis = "saved", castAt = GetTime() + left - DURATION,
	}
	log(("restored after /reload: %s, %.0fs left (estimated until the next aura read)."):format(tostring(holder or "holder unknown"), left))
	return true
end

---------------------------------------------------------------------------
-- Frame
---------------------------------------------------------------------------
local render -- forward

-- Is the current PoM confirmed by aura data since combat started (or out of combat)?
local function isConfirmed()
	if not pom or pom.unconfirmed or pom.holderLost then return false end
	if pom.basis ~= "aura" and pom.basis ~= "live" then return false end
	if inCombat() and combatStartedAt and (pom.confirmedAt or 0) < combatStartedAt then return false end
	return true
end

local function displayState()
	if not known then return "hidden" end
	if pom then
		if pom.unconfirmed then return "unconfirmed" end
		return isConfirmed() and "confirmed" or "estimated"
	end
	return "none"
end

local function setFont(fs, delta)
	Theme:ApplyFont(fs, "font.primary", delta)
end

local function applyTheme()
	if not frame then return end
	frame:ApplyTheme()
	setFont(frame.prefix, 0)
	setFont(frame.name, 0)
	setFont(frame.chargesNum, 0)
	setFont(frame.chargesMax, 0)
	setFont(frame.time, -1)
	setFont(frame.status, -1)
	frame.barBg:SetColorTexture(themeColor("switch.off", 1, 1, 1, 0.16))
	for _, edge in ipairs(frame.iconRing) do edge:SetColorTexture(themeColor("panel.border", 0.23, 0.23, 0.23, 1)) end
	frame.lastLook = nil
	if render then render() end
end

local function fillTooltip(owner)
	if not owner.TooltipsEnabled or not owner:TooltipsEnabled() then return end
	GameTooltip:SetOwner(owner, "ANCHOR_TOP")
	GameTooltip:SetText(pomName, themeColor("text.primary", 1, 1, 1))
	local sr, sg, sb = themeColor("text.secondary", 0.7, 0.7, 0.7)
	local state = displayState()
	if state == "confirmed" then
		GameTooltip:AddLine(pom.basis == "live" and "Confirmed live: the game reported it on this player in combat."
			or "Confirmed by aura data.", sr, sg, sb, true)
	elseif state == "estimated" then
		GameTooltip:AddLine("Estimated: counting down on PathPack's own 30 s clock from your cast or the last jump it saw. Aura data is restricted in combat, so jumps may not be seen.", sr, sg, sb, true)
	elseif state == "unconfirmed" then
		GameTooltip:AddLine("The 30 s clock ran out in combat without confirmation. It may have jumped or expired. Resolved by your next cast or the rescan after combat.", sr, sg, sb, true)
	else
		GameTooltip:AddLine("No Prayer of Mending out.", sr, sg, sb, true)
	end
	if not Panel:IsLocked(PANEL_KEY) then GameTooltip:AddLine("Drag to move. Lock it in /pathpack.", sr, sg, sb) end
	GameTooltip:Show()
end

local function createFrame()
	local f = Panel:Create({
		key = PANEL_KEY,
		name = "PathPackPriestPoMFrame",
		defaultPoint = DEFAULT_POINT,
		strata = "MEDIUM",
	})
	f:SetSize(FRAME_W, FRAME_H)

	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetPoint("LEFT", f, "LEFT", PAD, 0)
	f.icon:SetSize(ICON_SIZE, ICON_SIZE)
	f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	f.iconRing = {}
	for i = 1, 4 do f.iconRing[i] = f:CreateTexture(nil, "OVERLAY") end
	local t = f.icon
	f.iconRing[1]:SetPoint("TOPLEFT", t, "TOPLEFT"); f.iconRing[1]:SetPoint("TOPRIGHT", t, "TOPRIGHT"); f.iconRing[1]:SetHeight(1)
	f.iconRing[2]:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT"); f.iconRing[2]:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT"); f.iconRing[2]:SetHeight(1)
	f.iconRing[3]:SetPoint("TOPLEFT", t, "TOPLEFT"); f.iconRing[3]:SetPoint("BOTTOMLEFT", t, "BOTTOMLEFT"); f.iconRing[3]:SetWidth(1)
	f.iconRing[4]:SetPoint("TOPRIGHT", t, "TOPRIGHT"); f.iconRing[4]:SetPoint("BOTTOMRIGHT", t, "BOTTOMRIGHT"); f.iconRing[4]:SetWidth(1)

	-- Top line: [prefix] name ........ charges ("3" + "/5": two strings, so a secret count is never
	-- concatenated).
	f.prefix = f:CreateFontString(nil, "OVERLAY")
	f.name = f:CreateFontString(nil, "OVERLAY")
	f.chargesNum = f:CreateFontString(nil, "OVERLAY")
	f.chargesMax = f:CreateFontString(nil, "OVERLAY")
	f.time = f:CreateFontString(nil, "OVERLAY")
	f.status = f:CreateFontString(nil, "OVERLAY")
	for _, fs in ipairs({ f.prefix, f.name, f.chargesNum, f.chargesMax, f.time, f.status }) do setFont(fs, 0) end

	f.chargesMax:SetPoint("TOPRIGHT", f, "TOPRIGHT", -5, -5)
	f.chargesMax:SetJustifyH("RIGHT")
	f.chargesNum:SetPoint("RIGHT", f.chargesMax, "LEFT", 0, 0)
	f.chargesNum:SetJustifyH("RIGHT")
	f.prefix:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 6, -1)
	f.prefix:SetJustifyH("LEFT")
	f.name:SetJustifyH("LEFT")
	f.name:SetWordWrap(false)

	-- Bottom line: bar + seconds, or a status line.
	f.time:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -5, 5)
	f.time:SetJustifyH("RIGHT")
	f.time:SetWidth(54) -- room for "12 est." (0.7.3)
	f.bar = CreateFrame("StatusBar", nil, f)
	f.bar:SetPoint("BOTTOMLEFT", f.icon, "BOTTOMRIGHT", 6, 2)
	f.bar:SetPoint("RIGHT", f.time, "LEFT", -4, 0)
	f.bar:SetHeight(BAR_H)
	f.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
	f.bar:SetMinMaxValues(0, DURATION)
	if f.bar.EnableMouse then f.bar:EnableMouse(false) end
	f.barBg = f.bar:CreateTexture(nil, "BACKGROUND")
	f.barBg:SetAllPoints(f.bar)
	f.status:SetPoint("BOTTOMLEFT", f.icon, "BOTTOMRIGHT", 6, 1)
	f.status:SetPoint("RIGHT", f, "RIGHT", -5, 0)
	f.status:SetJustifyH("LEFT")
	f.status:SetWordWrap(false)

	-- Tier 3a: the client draws the live time here from a duration object (swipe + countdown numbers
	-- on the icon); we never read it.
	f.cd = CreateFrame("Cooldown", nil, f, "CooldownFrameTemplate")
	f.cd:SetAllPoints(f.icon)
	if f.cd.SetDrawEdge then f.cd:SetDrawEdge(false) end
	if f.cd.SetHideCountdownNumbers then f.cd:SetHideCountdownNumbers(false) end
	if f.cd.EnableMouse then f.cd:EnableMouse(false) end
	f.cd:Hide()

	f:SetScript("OnEnter", fillTooltip)
	f:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return f
end

-- Places the name: after the prefix when the prefix shows, else at the start of the line.
local function layoutName(withPrefix)
	frame.name:ClearAllPoints()
	if withPrefix then
		frame.name:SetPoint("LEFT", frame.prefix, "RIGHT", 4, 0)
	else
		frame.name:SetPoint("TOPLEFT", frame.icon, "TOPRIGHT", 6, -1)
	end
	frame.name:SetPoint("RIGHT", frame.chargesNum, "LEFT", -6, 0)
end

local function setHolderText(dim)
	local name = frame.name
	if pom.holderLost then
		name:SetText("jumped — holder not seen")
		name:SetTextColor(themeColor("text.secondary", 0.7, 0.7, 0.7))
		return
	end
	if hasValue(pom.holderRaw) then
		name:SetText(pom.holderRaw) -- may be secret: the client draws it
	else
		name:SetText("unknown target")
	end
	local r, g, b = classColor(pom.holderClass)
	if not r then r, g, b = themeColor("text.primary", 1, 1, 1) end
	if dim then r, g, b = r * 0.72, g * 0.72, b * 0.72 end
	name:SetTextColor(r, g, b)
end

local function setCharges(dim, gray)
	local f = frame
	local show = option("showCharges") and pom and not pom.holderLost
	local r, g, b = themeColor("text.primary", 1, 1, 1)
	if gray then r, g, b = themeColor("buff.missing", 0.5, 0.5, 0.5)
	elseif dim then r, g, b = themeColor("buff.estimated", 0.82, 0.82, 0.82) end
	if show and pom.charges then
		f.chargesNum:SetText(tostring(pom.charges))
	elseif show and hasValue(pom.chargesRaw) then
		f.chargesNum:SetText(pom.chargesRaw) -- secret count: displayed by the client, never read
	else
		show = false
	end
	if show then
		f.chargesMax:SetText("/" .. tostring(pom.maxCharges or MAX_CHARGES))
		f.chargesNum:SetTextColor(r, g, b)
		f.chargesMax:SetTextColor(r, g, b)
		f.chargesNum:Show()
		f.chargesMax:Show()
	else
		f.chargesNum:SetText("")
		f.chargesMax:SetText("")
		f.chargesNum:Hide()
		f.chargesMax:Hide()
	end
end

-- Tier 3a time: hands the live duration object to the Cooldown frame once per new object. The object
-- may be secret; it's only passed on, never read. Returns true while the client draws the time.
local function showLiveCooldown()
	local f = frame
	if f.cdSeq == pom.durationSeq then return f.cdOK end
	f.cdSeq, f.cdOK = pom.durationSeq, false
	if type(f.cd.SetCooldownFromDurationObject) ~= "function" then
		diag.live.cooldownErr = "Cooldown:SetCooldownFromDurationObject isn't on this client"
		return false
	end
	local ok, err = pcall(f.cd.SetCooldownFromDurationObject, f.cd, pom.durationObj)
	if not ok then
		diag.live.cooldownErr = tostring(err)
		logOnce("cooldownErr", "SetCooldownFromDurationObject failed: " .. tostring(err))
		return false
	end
	f.cd:Show()
	f.cdOK = true
	return true
end

local function hideLiveCooldown()
	local f = frame
	if f.cdSeq == nil then return end
	f.cdSeq, f.cdOK = nil, false
	if f.cd.Clear then pcall(f.cd.Clear, f.cd) end
	f.cd:Hide()
end

local function wantShown(state)
	if not running or state == "hidden" then return false end
	if state ~= "none" then return true end
	return option("alwaysShow") or not Panel:IsLocked(PANEL_KEY)
end

render = function()
	if not frame then return end
	local state = displayState()
	if not wantShown(state) then
		if frame:IsShown() then
			if GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
			frame:Hide()
		end
		return
	end
	local f = frame
	local now = GetTime()
	f.icon:SetTexture(f.texture or FALLBACK_ICON)

	local liveTime = false
	if state ~= "none" and state ~= "unconfirmed" and pom.basis == "live" and not pom.holderLost and pom.durationSeq then
		liveTime = showLiveCooldown()
	end
	if not liveTime then hideLiveCooldown() end

	if state == "none" then
		f.icon:SetDesaturated(true)
		f.icon:SetAlpha(0.6)
		f.prefix:Hide()
		layoutName(false)
		f.name:SetText("No Prayer of Mending out")
		f.name:SetTextColor(themeColor("text.secondary", 0.7, 0.7, 0.7))
		f.chargesNum:Hide(); f.chargesMax:Hide()
		f.bar:Hide(); f.time:Hide()
		f.status:SetText(Panel:IsLocked(PANEL_KEY) and "" or "Unlocked: drag to move")
		f.status:SetTextColor(themeColor("text.secondary", 0.7, 0.7, 0.7))
		f.status:Show()
	elseif state == "unconfirmed" then
		local gr, gg, gb = themeColor("buff.missing", 0.5, 0.5, 0.5)
		f.icon:SetDesaturated(true)
		f.icon:SetAlpha(0.7)
		f.prefix:SetText("PoM: last on")
		f.prefix:SetTextColor(gr, gg, gb)
		f.prefix:Show()
		layoutName(true)
		if hasValue(pom.holderRaw) then f.name:SetText(pom.holderRaw) else f.name:SetText("unknown") end
		f.name:SetTextColor(gr, gg, gb)
		setCharges(false, true)
		f.bar:Hide(); f.time:Hide()
		f.status:SetText("— unconfirmed (may have jumped or expired)")
		f.status:SetTextColor(gr, gg, gb)
		f.status:Show()
	else
		local estimated = state == "estimated"
		f.icon:SetDesaturated(false)
		f.icon:SetAlpha(estimated and 0.85 or 1)
		f.prefix:Hide()
		layoutName(false)
		setHolderText(estimated)
		setCharges(estimated, false)
		local left = max(0, pom.expiresAt - now)
		f.bar:SetValue(left)
		local ar, ag, ab = themeColor("accent", 0.25, 0.76, 0.79)
		if left <= 5 then ar, ag, ab = themeColor("buff.warn", 0.9, 0.75, 0.15) end
		f.bar:SetStatusBarColor(ar, ag, ab, estimated and 0.55 or 1)
		f.bar:Show()
		if liveTime then
			f.time:SetText("live") -- the client draws the live time on the icon
			f.time:SetTextColor(themeColor("accent", 0.25, 0.76, 0.79))
			f.time:Show()
		else
			-- "est.", not "~": Expressway draws "~" like a minus, so "~12" read as "-12" (0.7.3).
			f.time:SetText(formatSeconds(left) .. (estimated and " est." or ""))
			if estimated then
				f.time:SetTextColor(themeColor("buff.estimated", 0.82, 0.82, 0.82))
			else
				f.time:SetTextColor(themeColor("text.primary", 1, 1, 1))
			end
			f.time:Show()
		end
		f.status:Hide()
	end
	if not f:IsShown() then f:Show() end
end

local function applyScale()
	if not frame then return end
	local newScale = getScale() / 100
	local oldScale = frame:GetScale() or 1
	if math.abs(newScale - oldScale) < 0.001 then return end
	local point, _, relativePoint, x, y = frame:GetPoint(1)
	frame:SetScale(newScale)
	if point then
		frame:ClearAllPoints()
		frame:SetPoint(point, UIParent, relativePoint or point, (x or 0) * oldScale / newScale, (y or 0) * oldScale / newScale)
		if frame.SavePosition then frame:SavePosition() end
	end
end

---------------------------------------------------------------------------
-- State changes
---------------------------------------------------------------------------
local function clearPoM(why)
	if pom then log("cleared: " .. why .. ".") end
	pom = nil
	render()
end

-- Holder identity from a group unit token (plain). Name may be secret: kept for display only.
local function holderFromUnit(unit)
	local plainName, rawName = unitName(unit)
	return { holderRaw = rawName, holderPlain = plainName, holderUnit = unit, holderClass = unitClass(unit) }
end

local function setHolder(info)
	pom.holderRaw, pom.holderPlain = info.holderRaw, info.holderPlain
	pom.holderUnit, pom.holderClass = info.holderUnit, info.holderClass
	pom.holderLost = nil
end

-- Tier 1: our own cast.
local function onCast(spellID)
	local now = GetTime()
	local sent = lastSent
	if sent and (now - sent.at) > SENT_WINDOW then sent = nil end
	-- When both cast GUIDs are plain they must match; otherwise the latest SENT is used.
	if sent and sent.spellID and sent.spellID ~= spellID then sent = nil end
	local targetRaw, targetPlain = nil, nil
	if sent then targetRaw, targetPlain = sent.targetRaw, sent.targetPlain end
	-- targetRaw may be secret: hasValue checks that first; only targetPlain is ever compared.
	local source
	if not hasValue(targetRaw) or targetPlain == "" then
		-- No target name (self-cast or no target): it's on you.
		local p, r = unitName("player")
		targetRaw, targetPlain = r, p
		source = "self-cast (no target name): you"
	end
	local unit = targetPlain and unitByName(targetPlain) or nil
	if unit and not source then
		-- Shown as the unit's own name, like raid frames ("Undead", not "Undead Warriors").
		local p, r = unitName(unit)
		if p then targetRaw, targetPlain = r, p end
		source = ("cast target text matched group unit %s; shown as its unit name"):format(unit)
	elseif not source then
		source = IsSecret(targetRaw)
			and "cast target text, secret: shown exactly as the game sent it (full name; can't be matched to a group unit)"
			or "cast target text, plain, not in your group: shown as sent"
	end
	diag.nameSource = source
	pom = {
		holderRaw = targetRaw, holderPlain = targetPlain and stripRuleset(targetPlain), holderUnit = unit,
		holderClass = unitClass(unit),
		expiresAt = now + DURATION, castAt = now, basis = "cast",
		charges = MAX_CHARGES, maxCharges = MAX_CHARGES,
	}
	diag.casts = diag.casts + 1
	lastSent = nil
	log(("cast (spell %d) on %s%s."):format(spellID, targetPlain or (IsSecret(targetRaw) and "<secret name>" or "?"),
		unit and (" (" .. unit .. ")") or ""))
	render()
end

-- Tier 2: a PoM aura seen on `unit` by the aura scan. info = { expiresAt (plain, optional), charges,
-- chargesRaw, instanceID }.
local function onAuraSeen(unit, info)
	local now = GetTime()
	if not pom then pom = { castAt = now - DURATION, maxCharges = MAX_CHARGES } end
	local prevUnit = pom.holderUnit
	local moved = not (prevUnit and safeValue(UnitIsUnit, prevUnit, unit))
	setHolder(holderFromUnit(unit))
	pom.expiresAt = info.expiresAt or pom.expiresAt or (now + DURATION)
	if info.charges then
		pom.charges, pom.chargesRaw = info.charges, nil
		if info.charges > (pom.maxCharges or MAX_CHARGES) then pom.maxCharges = info.charges end
	elseif hasValue(info.chargesRaw) then
		pom.charges, pom.chargesRaw = nil, info.chargesRaw
		diag.chargesSecretShown = diag.chargesSecretShown + 1
	end
	if info.instanceID then
		pom.instanceID = info.instanceID
	elseif moved then
		pom.instanceID = nil -- the old holder's instance ID means nothing on the new holder
	end
	pom.liveIIDRaw, pom.durationObj, pom.durationSeq = nil, nil, nil
	pom.basis, pom.confirmedAt, pom.unconfirmed = "aura", now, nil
	render()
end

---------------------------------------------------------------------------
-- Tier 2: aura scan
---------------------------------------------------------------------------
-- Returns "found", unit, info | "none" | "incomplete" | "blocked", reason.
local function scanGroup()
	local allowed, reason = canReadAuras()
	if not allowed then
		diag.blockedScans = diag.blockedScans + 1
		return "blocked", reason
	end
	diag.scans = diag.scans + 1
	diag.lastScan = GetTime()
	local incomplete = false
	local best, bestUnit
	for _, unit in ipairs(groupUnits()) do
		if safeValue(UnitExists, unit) then
			for index = 1, MAX_AURAS do
				local ok, aura = readAura(unit, index)
				if not ok then return "blocked", tostring(aura) end
				if not isSecretTable(aura) and aura == nil then break end
				local spellId, idSecret = plainField(aura, "spellId")
				local name, nameSecret = plainField(aura, "name")
				local match = isPoMAura(spellId, name)
				if match then
					-- The HELPFUL|PLAYER filter already means "cast by you"; a plain sourceUnit that
					-- says otherwise rules it out.
					if auraFromPlayer(aura) ~= false then
						local expiration = plainField(aura, "expirationTime")
						local info = { instanceID = plain(rawField(aura, "auraInstanceID")) }
						if type(expiration) == "number" and expiration > 0 then info.expiresAt = expiration end
						info.charges, info.chargesRaw = auraCharges(aura)
						if not best or (info.expiresAt or 0) > (best.expiresAt or 0) then best, bestUnit = info, unit end
					end
				elseif idSecret and (nameSecret or name == nil) then
					incomplete = true
				end
			end
		end
	end
	if best then return "found", bestUnit, best end
	if incomplete then
		logOnce("scanIncomplete", "an aura's spell ID and name were both secret out of combat; a missing PoM can't be ruled out then.")
		return "incomplete"
	end
	return "none"
end

local function scanNow(why)
	if not running or not known then return end
	local result, a, b = scanGroup()
	diag.lastScanResult = result .. ((result == "blocked") and (" (" .. tostring(a) .. ")") or "") .. " [" .. why .. "]"
	if result == "found" then
		onAuraSeen(a, b)
	elseif result == "none" then
		if pom and pom.basis == "cast" and pom.castAt and (GetTime() - pom.castAt) < CAST_GRACE then return end
		if pom then clearPoM("aura scan found no PoM from you (" .. why .. ")") end
	elseif result == "incomplete" then
		render()
	end
end

local scanPending = false
local function scheduleScan(why, delay)
	if scanPending then return end
	scanPending = true
	C_Timer.After(delay or SCAN_DELAY, protect(function()
		scanPending = false
		scanNow(why)
	end))
end

local function scanAfter(delays, why)
	for _, delay in ipairs(delays) do
		C_Timer.After(delay, protect(function()
			if running and known and canReadAuras() then scanNow(why) end
		end))
	end
end

---------------------------------------------------------------------------
-- Tier 3a: per-unit listener (combat only). See the header.
---------------------------------------------------------------------------
local SLOT_DELAY = 0.1      -- slot reads are coalesced: at most once per this many seconds
local MAX_SLOTS = 40
local LIVE_OFF_WHY = "no payload was readable and no aura read gave a plain spell ID in combat"
local PAYLOAD_LISTS = { added = "addedAuras", updated = "updatedAuraInstanceIDs", removed = "removedAuraInstanceIDs" }

local live = {
	frames = {},            -- [unit] = hidden event frame with RegisterUnitEvent("UNIT_AURA", unit)
	units = {},             -- units watched now
	off = false,            -- short-circuit for the session (every path secret or erroring)
	offWhy = nil,
	rebuildPending = false, -- roster changed in combat: rebuild when it ends
	dirty = {},             -- [unit] = true: read its slots at the next flush
	flushPending = false,
	combatEvents = 0,       -- combat UNIT_AURA events in the current combat
}
local liveSeq = 0           -- numbers each duration object handed to the Cooldown frame

local function containsID(list, id)
	for _, v in ipairs(list) do
		if v == id then return true end
	end
	return false
end

local function packed(ok, ...)
	return ok, select("#", ...), { ... }
end

-- C_UnitAuras[api](...) for tier 3a. Returns true, n, results | false. The first error marks the
-- call unsupported for the session: it isn't tried again.
local function liveCall(api, ...)
	local c = diag.live.calls[api]
	if c.off then return false end
	local fn = C_UnitAuras and C_UnitAuras[api]
	if type(fn) ~= "function" then
		c.off, c.lastErr = true, "not on this client"
		return false
	end
	local ok, n, r = packed(pcall(fn, ...))
	if not ok then
		c.err, c.off, c.lastErr = c.err + 1, true, tostring(r[1])
		log(("tier 3: C_UnitAuras.%s errored in combat (%s); not used again this session."):format(api, c.lastErr))
		return false
	end
	c.ok = c.ok + 1
	return true, n, r
end

-- Is this aura instance cast by you? A plain answer from the client: true / false / nil (unknown).
local function ownedByPlayer(unit, iidRaw)
	local ok, _, r = liveCall("IsAuraFilteredOutByInstanceID", unit, iidRaw, "HELPFUL|PLAYER")
	if not ok then return nil end
	local filteredOut = r[1]
	if IsSecret(filteredOut) then
		local c = diag.live.calls.IsAuraFilteredOutByInstanceID
		c.secret = c.secret + 1
		return nil
	end
	if filteredOut == false then return true end
	if filteredOut == true then return false end
	return nil
end

-- Is `aura` (on `unit`) your PoM? Returns true, auraInstanceID-as-received | false. The decision uses
-- only a plain spellId and the plain ownership answer; sourceUnit is never read.
local function liveMatch(unit, aura, fromSlots)
	local L = diag.live
	if isSecretTable(aura) then
		if fromSlots then L.slotAurasSecret = L.slotAurasSecret + 1 else L.addedSecretID = L.addedSecretID + 1 end
		return false
	end
	if type(aura) ~= "table" then return false end
	local spellId, idSecret = plainField(aura, "spellId")
	if idSecret then
		if fromSlots then L.slotAurasSecret = L.slotAurasSecret + 1 else L.addedSecretID = L.addedSecretID + 1 end
		return false
	end
	if fromSlots then L.slotAurasPlain = L.slotAurasPlain + 1 else L.addedPlainID = L.addedPlainID + 1 end
	if type(spellId) ~= "number" or not (buffIDs[spellId] or castIDs[spellId]) then return false end
	local iidRaw = rawField(aura, "auraInstanceID")
	if not hasValue(iidRaw) then return false end
	local mine = ownedByPlayer(unit, iidRaw)
	if mine == nil then
		L.ownerUnknown = L.ownerUnknown + 1
		return false
	end
	if not mine then
		L.notMine = L.notMine + 1
		return false
	end
	return true, iidRaw
end

-- (d) Your PoM is on `unit` now. aura: its data table when we have one (plain fields used, if any).
-- force: re-read time and charges even if it's the aura already shown.
local function onLiveFound(unit, iidRaw, aura, force)
	local now = GetTime()
	local L = diag.live
	L.found = L.found + 1
	L.lastFoundUnit, L.lastFoundAt = unit, now
	local fresh = pom == nil
	if fresh then pom = { castAt = now - DURATION, maxCharges = MAX_CHARGES } end
	local prevUnit = pom.holderUnit
	local moved = pom.holderLost or not (prevUnit and safeValue(UnitIsUnit, prevUnit, unit))
	-- The first aura right after our cast is the cast landing, not a jump.
	local landing = pom.basis == "cast" and pom.castAt ~= nil and (now - pom.castAt) < 2
	local iidPlain = plain(iidRaw)
	local refresh = force or moved or pom.basis ~= "live" or (iidPlain ~= nil and iidPlain ~= pom.instanceID)
	if not refresh then return end -- already showing this aura

	-- A jump: it moved from a holder we knew (or one it was seen leaving) to this unit.
	local jumped = moved and not landing and not fresh and (prevUnit ~= nil or pom.holderLost == true)
	if jumped then
		L.jumps = L.jumps + 1
		log(("tier 3: PoM jump followed live to %s."):format(unit))
	elseif pom.basis ~= "live" then
		log(("tier 3: PoM seen live on %s."):format(unit))
	end
	setHolder(holderFromUnit(unit))
	pom.instanceID, pom.liveIIDRaw = iidPlain, iidRaw

	-- Time: a plain expirationTime if the aura gives one; else a fresh 30 s on a jump (each jump resets
	-- the duration). The client draws the real time from the duration object below.
	local expiration = aura and plainField(aura, "expirationTime")
	if type(expiration) == "number" and expiration > now then
		pom.expiresAt = expiration
	elseif moved or not pom.expiresAt then
		pom.expiresAt = now + DURATION
	end
	local ok, _, r = liveCall("GetAuraDuration", unit, iidRaw)
	if ok and hasValue(r[1]) then
		liveSeq = liveSeq + 1
		pom.durationObj, pom.durationSeq = r[1], liveSeq
	else
		pom.durationObj, pom.durationSeq = nil, nil
	end

	-- Charges: plain applications if readable; else the client's display string (SetText only).
	local charges, chargesRaw = nil, nil
	if aura then charges, chargesRaw = auraCharges(aura) end
	local shown = false
	if charges then
		pom.charges, pom.chargesRaw, shown = charges, nil, true
	else
		local got, _, c = liveCall("GetAuraApplicationDisplayCount", unit, iidRaw, 1, 99)
		if got then
			local text = c[1]
			if IsSecret(text) then
				pom.charges, pom.chargesRaw, shown = nil, text, true
				diag.chargesSecretShown = diag.chargesSecretShown + 1
			elseif tonumber(text) then
				pom.charges, pom.chargesRaw, shown = tonumber(text), nil, true
			end
		end
		if not shown and hasValue(chargesRaw) then
			pom.charges, pom.chargesRaw, shown = nil, chargesRaw, true
		end
	end
	if not shown and jumped and not pom.jumpCharged and pom.charges and pom.charges > 1 then
		pom.charges, pom.chargesRaw = pom.charges - 1, nil -- a jump uses one charge
	end
	pom.jumpCharged = nil
	pom.basis, pom.confirmedAt, pom.unconfirmed, pom.holderLost = "live", now, nil, nil
	render()
end

-- (e) Your PoM left the holder (a readable removal, or a complete slot read without it). Until the
-- next unit shows it, the holder is unknown.
local function onLiveRemoved(unit)
	local now = GetTime()
	diag.live.removals = diag.live.removals + 1
	if (pom.charges and pom.charges <= 1) or now >= pom.expiresAt - EXPIRE_SLACK then
		clearPoM(("left %s in combat with no charges or time left (used up or expired)"):format(unit))
		return
	end
	pom.holderLost = true
	pom.instanceID, pom.liveIIDRaw, pom.durationObj, pom.durationSeq = nil, nil, nil, nil
	pom.expiresAt = now + DURATION -- it jumped: the duration resets on the next holder
	pom.chargesRaw = nil
	if pom.charges and pom.charges > 1 then pom.charges = pom.charges - 1 end
	pom.jumpCharged = true -- the find on the next holder mustn't take this charge off again
	render()
end

local function isLiveHolder(unit)
	return pom ~= nil and pom.basis == "live" and not pom.holderLost and pom.holderUnit ~= nil
		and safeValue(UnitIsUnit, unit, pom.holderUnit) == true
end

-- Reads `unit`'s helpful auras by slot. Returns true when your PoM was found.
local function scanSlots(unit)
	local ok, n, r = liveCall("GetAuraSlots", unit, "HELPFUL")
	if not ok then return false end
	-- r[1] is the continuation token, r[2..n] the slots: passed on as received, never inspected.
	local complete = true
	for i = 2, min(n, MAX_SLOTS + 1) do
		local got, _, a = liveCall("GetAuraDataBySlot", unit, r[i])
		if not got then return false end
		local aura = a[1]
		local hit, iidRaw = liveMatch(unit, aura, true)
		if hit then
			onLiveFound(unit, iidRaw, aura)
			return true
		end
		if isSecretTable(aura) or (type(aura) == "table" and select(2, plainField(aura, "spellId"))) then complete = false end
	end
	-- Every aura on the holder was readable and none is your PoM: it left.
	if complete and isLiveHolder(unit) then onLiveRemoved(unit) end
	return false
end

local function flushSlots()
	live.flushPending = false
	if not running or not known or live.off or canReadAuras() then
		wipe(live.dirty)
		return
	end
	for unit in pairs(live.dirty) do
		live.dirty[unit] = nil
		if scanSlots(unit) then break end -- one PoM per priest
	end
	wipe(live.dirty)
end

local function markDirty(unit)
	local calls = diag.live.calls
	if calls.GetAuraSlots.off or calls.GetAuraDataBySlot.off then return end
	live.dirty[unit] = true
	if live.flushPending then return end
	live.flushPending = true
	C_Timer.After(SLOT_DELAY, protect(flushSlots))
end

-- (b) The payload as plain lists, or nil when any part of it is secret. Each field is checked for
-- secrecy before anything else touches it.
local function readPayload(info)
	if isSecretTable(info) or type(info) ~= "table" then return nil end
	local full = rawField(info, "isFullUpdate")
	if isSecretTable(full) then return nil end
	local p = { full = (full == true) }
	for key, field in pairs(PAYLOAD_LISTS) do
		local list, status = plainList(rawField(info, field))
		if status == "secret" then return nil end
		p[key] = list or {}
	end
	return p
end

-- A combat UNIT_AURA on `unit` (the listener's own plain unit token).
local function processLive(unit, info)
	local L = diag.live
	L.combatEvents = L.combatEvents + 1
	live.combatEvents = live.combatEvents + 1
	local u = L.perUnit[unit]
	if not u then
		u = { readable = 0, secret = 0, none = 0 }
		L.perUnit[unit] = u
	end
	local p
	if isSecretTable(info) then
		u.secret = u.secret + 1
	elseif info == nil then
		u.none = u.none + 1
	else
		p = readPayload(info)
		if p then u.readable = u.readable + 1 else u.secret = u.secret + 1 end
	end

	if p and not p.full then
		-- (e) a readable removal of the tracked aura on the holder
		if pom and pom.instanceID and not pom.holderLost and pom.holderUnit
			and safeValue(UnitIsUnit, unit, pom.holderUnit) == true and containsID(p.removed, pom.instanceID) then
			onLiveRemoved(unit)
		end
		-- (c) added auras, then updated ones (re-read by instance ID)
		for _, aura in ipairs(p.added) do
			local hit, iidRaw = liveMatch(unit, aura, false)
			if hit then
				onLiveFound(unit, iidRaw, aura)
				return
			end
		end
		for _, id in ipairs(p.updated) do
			local ok, _, r = liveCall("GetAuraDataByAuraInstanceID", unit, id)
			if not ok then break end
			local hit, iidRaw = liveMatch(unit, r[1], true)
			if hit then
				onLiveFound(unit, iidRaw, r[1], true)
				return
			end
		end
		return
	end
	-- Full update, or a payload that can't be read: read the unit's slots (coalesced).
	markDirty(unit)
end

-- After a combat: if no path gave anything usable, stop working on combat events for the session.
local function evaluateLive()
	local L = diag.live
	if live.off or live.combatEvents == 0 then
		live.combatEvents = 0
		return
	end
	live.combatEvents = 0
	L.combats = L.combats + 1
	local readable = false
	for _, u in pairs(L.perUnit) do
		if u.readable > 0 then readable = true break end
	end
	local calls = L.calls
	local payloadUseful = readable and (L.addedPlainID > 0 or L.addedSecretID == 0)
	local slotsUseful = L.slotAurasPlain > 0 and not calls.GetAuraSlots.off and not calls.GetAuraDataBySlot.off
	if (payloadUseful or slotsUseful) and not calls.IsAuraFilteredOutByInstanceID.off then return end
	live.off = true
	live.offWhy = LIVE_OFF_WHY
	if calls.IsAuraFilteredOutByInstanceID.off then live.offWhy = "the ownership check (IsAuraFilteredOutByInstanceID) errored" end
	log(("tier 3 listener off for this session: %s. Combat UNIT_AURA events return at once from now on (tier 1 in combat)."):format(live.offWhy))
end

local function watchedUnits()
	local units = {}
	if IsInRaid and IsInRaid() then
		local n = safeValue(GetNumGroupMembers) or 0
		for i = 1, min(n, 40) do units[#units + 1] = "raid" .. i end
	end
	if #units == 0 then
		units[1] = "player"
		local n = (GetNumSubgroupMembers and safeValue(GetNumSubgroupMembers)) or 0
		for i = 1, min(n, 4) do units[#units + 1] = "party" .. i end
	end
	return units
end

local function onUnitAura(self, _, _, updateInfo)
	if not running or not known then return end
	local unit = self.ppUnit -- the listener's own plain unit; the event's unit argument isn't used
	if canReadAuras() then
		-- Out of combat (tier 2): rescan while a PoM is out; with none, only when the payload shows one.
		if pom then
			scheduleScan("UNIT_AURA")
		else
			local added = plainList(rawField(updateInfo, "addedAuras"))
			for _, aura in ipairs(added or {}) do
				if not isSecretTable(aura) and isPoMAura(plainField(aura, "spellId"), (plainField(aura, "name"))) then
					scheduleScan("UNIT_AURA (PoM added)")
					break
				end
			end
		end
		return
	end
	if live.off then return end -- off for the session: nothing to do in combat (0.7.1's early return)
	processLive(unit, updateInfo)
end

local function stopListeners()
	for _, f in pairs(live.frames) do f:UnregisterAllEvents() end
	wipe(live.dirty)
	live.units = {}
end

---------------------------------------------------------------------------
-- Tier 3b: client-drawn overlay (AuraContainer). See the header.
---------------------------------------------------------------------------
local OVERLAY_SLOT = "pom"
local overlay = { host = nil, containers = {}, off = false, pending = false, test = nil, testSeq = 0 }
local overlayTestActive, endOverlayTest -- defined with the test overlay below

local function overlayFail(what, err)
	overlay.off = true
	diag.overlay.state = "off for this session"
	diag.overlay.err = what .. ": " .. tostring(err)
	log("client overlay off for this session (" .. diag.overlay.err .. ").")
	if overlay.host then pcall(overlay.host.Hide, overlay.host) end
end

-- The slot's spell list: your PoM buff IDs, plus the test buff on "player" while a test runs.
local function overlayCandidates(unit)
	local ids = {}
	for id in pairs(buffIDs) do ids[id] = true end
	if unit == "player" and overlay.test then ids[overlay.test.spellID] = true end
	return { includeSpellIDs = ids }
end

-- The host follows the tracker frame (position and scale), out of combat only.
local function syncOverlay()
	if not (overlay.host and frame) then return end
	if inCombat() then
		overlay.pending = true
		return
	end
	local point, _, relativePoint, x, y = frame:GetPoint(1)
	overlay.host:ClearAllPoints()
	if point then
		overlay.host:SetPoint(point, UIParent, relativePoint or point, x or 0, y or 0)
	else
		overlay.host:SetPoint(DEFAULT_POINT[1], UIParent, DEFAULT_POINT[2], DEFAULT_POINT[3], DEFAULT_POINT[4])
	end
	overlay.host:SetScale(frame:GetScale() or 1)
	overlay.host:SetFrameLevel((frame:GetFrameLevel() or 1) + 20)
end

local OVERLAY_STEPS = { "frame", "background", "icon", "timer", "name", "charges", "tag" }
local TEST_SECONDS = 15

-- Gives `fs` a font before it ever gets text. A FontString without one errors on SetText ("Font not
-- set"): in 0.7.2 that stopped the button setup right after the client had wired the icon, leaving
-- a bare icon. Theme:ApplyFont falls back to a safe font; GameFontNormalSmall is the last resort.
local function ensureFont(fs, delta)
	pcall(setFont, fs, delta)
	local ok, font = pcall(fs.GetFont, fs)
	if ok and not IsSecret(font) and font ~= nil then return end
	if fs.SetFontObject and _G.GameFontNormalSmall then fs:SetFontObject(_G.GameFontNormalSmall) end
end

-- One button setup or styling step: pcall'd on its own, counted, logged once per step on failure,
-- so a cosmetic failure never blocks the others.
local function overlayStep(name, fn, ...)
	local steps = diag.overlay.steps
	local st = steps[name]
	if not st then
		st = { ok = 0, failed = 0 }
		steps[name] = st
	end
	local ok, err = pcall(fn, ...)
	if ok then
		st.ok = st.ok + 1
	else
		st.failed = st.failed + 1
		st.lastErr = tostring(err)
		logOnce("overlayStep:" .. name, ("client overlay: button step \"%s\" failed: %s"):format(name, st.lastErr))
	end
	return ok
end

-- Hands one of our regions to the client (b:SetIcon(tex) and so on). Records what worked.
local function wire(b, method, ...)
	local d = diag.overlay
	local fn = b[method]
	if type(fn) ~= "function" then
		d.missing[method] = "not on this client"
		return false
	end
	local ok, err = pcall(fn, b, ...)
	if not ok then
		d.missing[method] = tostring(err)
		return false
	end
	d.wired[method] = true
	d.missing[method] = nil
	return true
end

local function edges(parent, layer, target)
	local t = {}
	for i = 1, 4 do t[i] = parent:CreateTexture(nil, layer) end
	target = target or parent
	t[1]:SetPoint("TOPLEFT", target, "TOPLEFT"); t[1]:SetPoint("TOPRIGHT", target, "TOPRIGHT"); t[1]:SetHeight(1)
	t[2]:SetPoint("BOTTOMLEFT", target, "BOTTOMLEFT"); t[2]:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT"); t[2]:SetHeight(1)
	t[3]:SetPoint("TOPLEFT", target, "TOPLEFT"); t[3]:SetPoint("BOTTOMLEFT", target, "BOTTOMLEFT"); t[3]:SetWidth(1)
	t[4]:SetPoint("TOPRIGHT", target, "TOPRIGHT"); t[4]:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT"); t[4]:SetWidth(1)
	return t
end

-- Overlay button layout: exactly the tracker frame's size and layout, so a filled slot covers the
-- tracker and looks like it in its "confirmed (live)" state.
local function placeButton(c, b)
	b:ClearAllPoints()
	b:SetPoint("TOPLEFT", c, "TOPLEFT", 0, 0)
	b:SetSize(FRAME_W, FRAME_H)
end

local function styleBackground(b)
	b.ppBg:SetColorTexture(themeColor("panel.background", 0.08, 0.08, 0.08, 1))
	b.ppBg:SetAlpha(1) -- opaque: it fully covers the tracker's own (estimated) line below
	for _, e in ipairs(b.ppEdges) do e:SetColorTexture(themeColor("accent", 0.25, 0.76, 0.79, 1)) end
end

local function styleIcon(b)
	for _, e in ipairs(b.ppRing) do e:SetColorTexture(themeColor("panel.border", 0.23, 0.23, 0.23, 1)) end
end

local function styleTimer(b)
	b.ppBarBg:SetColorTexture(themeColor("switch.off", 1, 1, 1, 0.16))
	local ar, ag, ab = themeColor("accent", 0.25, 0.76, 0.79)
	b.ppBar:SetStatusBarColor(ar, ag, ab, 1)
end

-- Name of the container's unit, class-colored where the class is plain. A secret name goes straight
-- to SetText (the client draws it); it's never inspected.
local function styleName(c, b)
	ensureFont(b.ppName, 0)
	local raw
	if overlay.test and c.ppUnit == "player" then
		local _, r = unitName("player")
		raw = r
	else
		local _, r = unitName(c.ppUnit)
		raw = r
	end
	if hasValue(raw) then b.ppName:SetText(raw) else b.ppName:SetText("") end
	local r, g, bl = classColor(unitClass(c.ppUnit))
	if not r then r, g, bl = themeColor("text.primary", 1, 1, 1) end
	b.ppName:SetTextColor(r, g, bl)
end

local function styleCharges(b)
	ensureFont(b.ppCount, 0)
	b.ppCount:SetTextColor(themeColor("text.primary", 1, 1, 1))
	b.ppCount:SetShown(option("showCharges") and true or false)
end

local function styleTag(b)
	ensureFont(b.ppTag, -1)
	b.ppTag:SetText(overlay.test and "test" or "live")
	b.ppTag:SetTextColor(themeColor("accent", 0.25, 0.76, 0.79, 1))
end

-- Restyles a built button (theme, options, test mode). Out of combat; each part on its own.
local function styleOverlayButton(c, b)
	if b.ppBg then overlayStep("background", styleBackground, b) end
	if b.ppRing then overlayStep("icon", styleIcon, b) end
	if b.ppBar then overlayStep("timer", styleTimer, b) end
	if b.ppName then overlayStep("name", styleName, c, b) end
	if b.ppCount then overlayStep("charges", styleCharges, b) end
	if b.ppTag then overlayStep("tag", styleTag, b) end
end

-- Setup steps. The client calls initOverlayButton when it creates the slot's button; we build the
-- look, the client fills it (icon, time, charges).
local function buildFrame(c, b)
	placeButton(c, b)
	wire(b, "SetMouseMotionEnabled", false) -- clicks and tooltips go to the tracker frame below
	if b.EnableMouse then b:EnableMouse(false) end
end

local function buildBackground(b)
	b.ppBg = b:CreateTexture(nil, "BACKGROUND")
	b.ppBg:SetAllPoints(b)
	b.ppEdges = edges(b, "BORDER")
	styleBackground(b)
end

local function buildIcon(b)
	b.ppIcon = b:CreateTexture(nil, "ARTWORK")
	b.ppIcon:SetPoint("LEFT", b, "LEFT", PAD, 0)
	b.ppIcon:SetSize(ICON_SIZE, ICON_SIZE)
	b.ppIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	b.ppIcon:SetTexture(frame and frame.texture or FALLBACK_ICON) -- until the client sets its own
	b.ppRing = edges(b, "OVERLAY", b.ppIcon)
	styleIcon(b)
	wire(b, "SetIcon", b.ppIcon)
end

local function buildTimer(b)
	-- Bar: the client drives it from the aura's duration. Countdown numbers: the Cooldown frame on
	-- the icon, from the same duration (swipe + numbers), like the tracker's live time.
	b.ppBar = CreateFrame("StatusBar", nil, b)
	b.ppBar:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", PAD + ICON_SIZE + 6, 2 + (FRAME_H - ICON_SIZE) / 2)
	b.ppBar:SetPoint("RIGHT", b, "RIGHT", -40, 0)
	b.ppBar:SetHeight(BAR_H)
	b.ppBar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
	if b.ppBar.EnableMouse then b.ppBar:EnableMouse(false) end
	b.ppBarBg = b.ppBar:CreateTexture(nil, "BACKGROUND")
	b.ppBarBg:SetAllPoints(b.ppBar)
	styleTimer(b)
	if not wire(b, "SetDurationBar", b.ppBar) then b.ppBar:Hide() end
	local anchor = b.ppIcon or b
	b.ppCd = CreateFrame("Cooldown", nil, b, "CooldownFrameTemplate")
	if b.ppIcon then b.ppCd:SetAllPoints(anchor) else b.ppCd:SetPoint("LEFT", b, "LEFT", PAD, 0); b.ppCd:SetSize(ICON_SIZE, ICON_SIZE) end
	if b.ppCd.SetDrawEdge then b.ppCd:SetDrawEdge(false) end
	if b.ppCd.SetHideCountdownNumbers then b.ppCd:SetHideCountdownNumbers(false) end
	if b.ppCd.EnableMouse then b.ppCd:EnableMouse(false) end
	wire(b, "SetDurationCooldown", b.ppCd)
end

-- Text sits on its own child frame, above the cooldown swipe. Every FontString gets its font first.
local function textLayer(b)
	if b.ppText then return b.ppText end
	local t = CreateFrame("Frame", nil, b)
	t:SetAllPoints(b)
	t:SetFrameLevel((b:GetFrameLevel() or 1) + 5)
	if t.EnableMouse then t:EnableMouse(false) end
	b.ppText = t
	return t
end

local function buildName(c, b)
	local fs = textLayer(b):CreateFontString(nil, "OVERLAY")
	ensureFont(fs, 0)
	fs:SetPoint("TOPLEFT", b, "TOPLEFT", PAD + ICON_SIZE + 6, -((FRAME_H - ICON_SIZE) / 2) - 1)
	fs:SetPoint("RIGHT", b, "RIGHT", -28, 0)
	fs:SetJustifyH("LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	b.ppName = fs
	styleName(c, b)
end

local function buildCharges(b)
	local fs = textLayer(b):CreateFontString(nil, "OVERLAY")
	ensureFont(fs, 0) -- before the client ever sets the count
	fs:SetPoint("TOPRIGHT", b, "TOPRIGHT", -5, -5)
	fs:SetJustifyH("RIGHT")
	b.ppCount = fs
	styleCharges(b)
	wire(b, "SetApplicationCount", fs)
end

local function buildTag(b)
	local fs = textLayer(b):CreateFontString(nil, "OVERLAY")
	ensureFont(fs, -1)
	fs:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -5, 5)
	fs:SetJustifyH("RIGHT")
	b.ppTag = fs
	styleTag(b)
end

local function initOverlayButton(c, b)
	diag.overlay.buttons = diag.overlay.buttons + 1
	c.ppButtons[#c.ppButtons + 1] = b -- first: restyling reaches it even if a step below fails
	overlayStep("frame", buildFrame, c, b)
	overlayStep("background", buildBackground, b)
	overlayStep("icon", buildIcon, b)
	overlayStep("timer", buildTimer, b)
	overlayStep("name", buildName, c, b)
	overlayStep("charges", buildCharges, b)
	overlayStep("tag", buildTag, b)
end

local function newContainer(unit)
	local ok, c = pcall(CreateFrame, "AuraContainer", nil, overlay.host,
		"CustomAuraContainerTemplate, DisableUntrustedLayoutScriptsTemplate")
	if not ok or type(c) ~= "table" then
		overlayFail("CreateFrame(\"AuraContainer\")", ok and "returned nothing" or c)
		return nil
	end
	c.ppUnit, c.ppButtons = unit, {}
	local sortMethods, sortDirections = _G.AuraContainerSortMethod, _G.AuraContainerSortDirection
	local setupOK, err = pcall(function()
		c:Hide()
		c:SetAllPoints(overlay.host)
		c:SetUnit(unit)
		if c.SetEnabled then c:SetEnabled(true) end
		c:Show()
		c:AddAuraSlot(OVERLAY_SLOT, "HELPFUL|PLAYER", {
			initializeFrame = function(button)
				local fine, why = pcall(initOverlayButton, c, button)
				if not fine then
					diag.overlay.err = "button setup: " .. tostring(why)
					logOnce("overlayButton", "client overlay: " .. diag.overlay.err)
				end
			end,
			candidateFilters = overlayCandidates(unit),
			sortMethod = type(sortMethods) == "table" and sortMethods.Default or nil,
			sortDirection = type(sortDirections) == "table" and sortDirections.Normal or nil,
		})
	end)
	if not setupOK then
		overlayFail("AuraContainer setup", err)
		return nil
	end
	diag.overlay.containers = diag.overlay.containers + 1
	return c
end

-- Builds or updates the overlay for the watched units. Out of combat only (queued otherwise).
local function rebuildOverlay()
	if overlay.off then return end
	if inCombat() then
		overlay.pending = true
		return
	end
	overlay.pending = false
	if not (running and known and option("liveOverlay")) then
		if overlay.host then overlay.host:Hide() end
		diag.overlay.state = option("liveOverlay") and "idle (tracker not running)" or "off (option)"
		return
	end
	if not overlay.host then
		if type(_G.AuraContainerSortMethod) ~= "table" then
			overlay.off = true
			diag.overlay.state = "not on this client (no AuraContainer frames)"
			return
		end
		overlay.host = CreateFrame("Frame", "PathPackPriestPoMOverlay", UIParent)
		overlay.host:SetSize(FRAME_W, FRAME_H)
		overlay.host:SetFrameStrata("MEDIUM")
	end
	syncOverlay()
	overlay.host:Show()
	local want = {}
	for _, unit in ipairs(live.units) do want[unit] = true end
	for unit, c in pairs(overlay.containers) do
		if not want[unit] then
			pcall(function()
				if c.SetEnabled then c:SetEnabled(false) end
				c:Hide()
			end)
		end
	end
	for _, unit in ipairs(live.units) do
		local candidates = overlayCandidates(unit)
		local c = overlay.containers[unit]
		if not c then
			c = newContainer(unit)
			if not c then return end
			overlay.containers[unit] = c
		else
			local ok, err = pcall(function()
				c:SetUnit(unit)
				if c.SetEnabled then c:SetEnabled(true) end
				c:Show()
				if c.SetAuraSlotCandidateFilters then c:SetAuraSlotCandidateFilters(OVERLAY_SLOT, candidates) end
				if c.UpdateAllAuras then c:UpdateAllAuras() end
			end)
			if not ok then
				overlayFail("AuraContainer update", err)
				return
			end
		end
		for _, b in ipairs(c.ppButtons) do
			overlayStep("frame", placeButton, c, b)
			styleOverlayButton(c, b)
		end
	end
	diag.overlay.state = ("active on %d unit%s"):format(#live.units, #live.units == 1 and "" or "s")
end

local function hideOverlay()
	if overlay.host then
		if inCombat() then
			overlay.pending = true -- can't hide the client's frames in combat: done when it ends
		else
			overlay.host:Hide()
		end
	end
	if not overlay.off then diag.overlay.state = "idle (tracker not running)" end
end

---------------------------------------------------------------------------
-- Test overlay (settings button, out of combat): one of your own buffs on the "player" container
-- for TEST_SECONDS, to see the styled slot without a pull. Then the PoM-only filter is restored.
---------------------------------------------------------------------------
overlayTestActive = function()
	return overlay.test ~= nil
end

-- A HELPFUL|PLAYER buff on you with a plain spell ID that isn't PoM. Returns id, name | nil, why.
local function findOwnBuff()
	local fallbackWhy = "no buff of yours is on you: cast Inner Fire or Power Word: Fortitude on yourself first"
	for index = 1, MAX_AURAS do
		local ok, aura = readAura("player", index)
		if not ok then return nil, "aura data isn't readable right now (" .. tostring(aura) .. ")" end
		if not isSecretTable(aura) and aura == nil then break end
		local id = plainField(aura, "spellId")
		if type(id) == "number" and not buffIDs[id] then
			local name = plainField(aura, "name")
			return id, type(name) == "string" and name or ("spell " .. id)
		end
	end
	return nil, fallbackWhy
end

local function setPlayerFilter(c)
	c:SetAuraSlotCandidateFilters(OVERLAY_SLOT, overlayCandidates("player"))
	if c.UpdateAllAuras then c:UpdateAllAuras() end
end

-- Ends the test. direct: change the container now (PLAYER_REGEN_DISABLED still allows it).
endOverlayTest = function(why, direct)
	local test = overlay.test
	if not test then return end
	overlay.test = nil
	overlay.testSeq = (overlay.testSeq or 0) + 1
	diag.overlay.lastTest = ("%s (%s)"):format(test.name, why)
	local c = overlay.containers.player
	if c and (direct or not inCombat()) then
		local ok, err = pcall(setPlayerFilter, c)
		if not ok then
			log("test overlay: couldn't restore the PoM-only filter now (" .. tostring(err) .. "); retried after combat.")
			overlay.pending = true
		end
		for _, b in ipairs(c.ppButtons) do styleOverlayButton(c, b) end
	else
		overlay.pending = true -- rebuildOverlay restores every container's PoM-only filter after combat
	end
end

-- Returns true, buffName | false, why.
local function startOverlayTest()
	if inCombat() then return false, "out of combat only" end
	if overlay.off then return false, "the client overlay is off for this session: " .. tostring(diag.overlay.err) end
	if not (running and known) then return false, "the tracker isn't running (Prayer of Mending not known)" end
	if not option("liveOverlay") then return false, "turn on \"Client-drawn live overlay\" first" end
	if overlay.test then endOverlayTest("restarted") end
	rebuildOverlay()
	local c = overlay.containers.player
	if not c then return false, "no overlay for you yet (" .. tostring(diag.overlay.state) .. ")" end
	local id, name = findOwnBuff()
	if not id then return false, name end
	overlay.test = { spellID = id, name = name, untilAt = GetTime() + TEST_SECONDS }
	local ok, err = pcall(setPlayerFilter, c)
	if not ok then
		overlay.test = nil
		return false, "couldn't change the overlay's filter: " .. tostring(err)
	end
	for _, b in ipairs(c.ppButtons) do styleOverlayButton(c, b) end
	overlay.testSeq = (overlay.testSeq or 0) + 1
	local seq = overlay.testSeq
	C_Timer.After(TEST_SECONDS, protect(function()
		if overlay.testSeq == seq then endOverlayTest("time up") end
	end))
	log(("test overlay: showing %s (spell %d) on you for %d s."):format(name, id, TEST_SECONDS))
	return true, name
end

-- Roster: one listener (and one overlay container) per group unit. Out of combat only.
local function rebuildListeners()
	if inCombat() then
		live.rebuildPending = true
		return
	end
	live.rebuildPending = false
	if not (running and known) then
		stopListeners()
		hideOverlay()
		return
	end
	local units = watchedUnits()
	local want = {}
	for _, unit in ipairs(units) do want[unit] = true end
	for unit, f in pairs(live.frames) do
		if not want[unit] then f:UnregisterAllEvents() end
	end
	for _, unit in ipairs(units) do
		local f = live.frames[unit]
		if not f then
			f = CreateFrame("Frame")
			f:Hide() -- hidden frames still get their events
			f.ppUnit = unit
			f:SetScript("OnEvent", protect(onUnitAura))
			live.frames[unit] = f
		end
		f:UnregisterAllEvents()
		PathPack.SafeRegisterEvent(f, "UNIT_AURA", unit)
	end
	live.units = units
	rebuildOverlay()
end

---------------------------------------------------------------------------
-- Ticker (OnUpdate while the frame is shown, plus expiry handling)
---------------------------------------------------------------------------
local elapsedAcc = 0
local tooltipAcc = 0
local lastExpiryScan = 0

local function onExpiry(now)
	if canReadAuras() then
		-- Readable: the aura decides (at most once a second, in case the clocks differ a little).
		if now - lastExpiryScan >= 1 then
			lastExpiryScan = now
			scanNow("timer ran out")
			if pom and pom.expiresAt <= now then clearPoM("timer ran out and the aura scan couldn't see it") end
		end
	elseif not pom.unconfirmed then
		pom.unconfirmed = true
		log(("30 s clock ran out in combat on %s; unconfirmed until the next cast or the rescan after combat."):format(
			pom.holderPlain or "an unreadable name"))
		render()
	end
end

local function onUpdate(_, elapsed)
	elapsedAcc = elapsedAcc + elapsed
	tooltipAcc = tooltipAcc + elapsed
	if elapsedAcc < 0.05 then return end
	elapsedAcc = 0
	if not running then return end
	if frame.panelMoving then syncOverlay() end -- the overlay follows a drag (out of combat)
	local now = GetTime()
	if pom and not pom.unconfirmed and now >= pom.expiresAt then onExpiry(now) end
	render()
	if tooltipAcc >= 0.5 then
		tooltipAcc = 0
		if frame and GameTooltip:IsOwned(frame) then fillTooltip(frame) end
	end
end

---------------------------------------------------------------------------
-- Tier now (status)
---------------------------------------------------------------------------
local function currentTier()
	if not known then return "none (Prayer of Mending not known)" end
	if canReadAuras() then return "2 (aura scan: aura data readable now)" end
	if pom and pom.basis == "live" and not pom.holderLost then
		return "3 (display passthrough: holder seen live by the per-unit listener)"
	end
	local tier = "1 (cast timer: aura data restricted now)"
	if overlay.host and not overlay.off and option("liveOverlay") then
		tier = tier .. "; the client overlay draws your PoM over it whenever the game shows it"
	end
	return tier
end

---------------------------------------------------------------------------
-- Known check (spell / talent changes)
---------------------------------------------------------------------------
local function startTracking()
	for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED" }) do
		PathPack.SafeRegisterEvent(eventFrame, event, "player")
	end
	rebuildListeners() -- UNIT_AURA: one listener per group unit (0.7.2)
end

local function stopTracking()
	for _, event in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED" }) do
		pcall(eventFrame.UnregisterEvent, eventFrame, event)
	end
	stopListeners()
	hideOverlay()
end

local knownRecheckAfterCombat = false

local function recheckKnown(why)
	if not running then return end
	local was = known
	-- In combat, spell APIs can say "not known" for a spell you know. Turning the tracker off then
	-- hid it while the overlay (which can't be hidden in combat) went on drawing, leaving a bare icon
	-- (0.7.3). Known stays known until combat ends; then it's checked again.
	if was and inCombat() then
		knownRecheckAfterCombat = true
		diag.knownDeferred = diag.knownDeferred + 1
		return
	end
	known = resolveSpells()
	frame.texture = pomTexture()
	if known and not was then
		log(("Prayer of Mending known (%s; %s); cast IDs %s; buff IDs %s; name \"%s\" from %s."):format(why, tostring(diag.knownVia),
			table.concat(diag.castIDs, " "), table.concat(diag.buffIDs, " "), pomName, diag.nameFrom))
		startTracking()
		if not pom then restoreSaved() end
		if canReadAuras() then scheduleScan("tracker started") end
	elseif was and not known then
		log(("Prayer of Mending no longer known (%s); tracker off until it is."):format(why))
		stopTracking()
		pom = nil
		setRaw("saved", nil)
	elseif not known then
		logOnce("notKnown", ("Prayer of Mending isn't known (%s; looked for \"%s\", cast IDs %s); tracker idle."):format(why, pomName,
			#diag.castIDs > 0 and table.concat(diag.castIDs, " ") or "none exist here"))
	end
	render()
end

local spellPending = false
local function scheduleRecheck(why)
	if spellPending then return end
	spellPending = true
	C_Timer.After(SPELL_DELAY, protect(function()
		spellPending = false
		recheckKnown(why)
	end))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local SPELL_EVENTS = {
	SPELLS_CHANGED = true, LEARNED_SPELL_IN_TAB = true, LEARNED_SPELL_IN_SKILL_LINE = true,
	PLAYER_TALENT_UPDATE = true, CHARACTER_POINTS_CHANGED = true, ACTIVE_TALENT_GROUP_CHANGED = true,
	TRAIT_CONFIG_UPDATED = true,
}
local BASE_EVENTS = {
	"PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "GROUP_ROSTER_UPDATE",
	"ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_LOGOUT",
}

eventFrame:SetScript("OnEvent", protect(function(_, event, ...)
	if not running then return end
	if event == "UNIT_SPELLCAST_SENT" then
		local unit, target, castGUID, spellID = ...
		if IsSecret(unit) or unit ~= "player" then return end
		-- A secret target name is stored only for FontString:SetText: never compared, looked up,
		-- class-colored or used in a string op (0.7.1).
		local targetPlain = plain(target)
		if IsSecret(target) then diag.sentSecretTarget = diag.sentSecretTarget + 1 end
		local id = plain(spellID)
		id = type(id) == "number" and id or nil
		-- Only PoM sends (or ones whose spell can't be read) are kept; another spell queued after a
		-- PoM must not replace its target.
		if id == nil or isPoMSpell(id) then
			lastSent = { targetRaw = target, targetPlain = type(targetPlain) == "string" and targetPlain or nil,
				castGUID = plain(castGUID), spellID = id, at = GetTime() }
		end
	elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
		local unit, castGUID, spellID = ...
		if IsSecret(unit) or unit ~= "player" then return end
		local id = plain(spellID)
		if type(id) ~= "number" then
			if IsSecret(spellID) then
				diag.castSecret = diag.castSecret + 1
				logOnce("castSecret", "UNIT_SPELLCAST_SUCCEEDED spellID is secret here; casts can't be recognized then.")
			end
			return
		end
		if not isPoMSpell(id) then return end
		local guid = plain(castGUID)
		if lastSent and lastSent.castGUID and guid and lastSent.castGUID ~= guid then lastSent = nil end
		onCast(id)
		if canReadAuras() then scanAfter(CONFIRM_DELAYS, "after cast") end
	elseif SPELL_EVENTS[event] then
		scheduleRecheck(event)
	elseif event == "PLAYER_ENTERING_WORLD" then
		scheduleRecheck(event)
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- Still allowed to change the overlay during this event: end a running test now.
		if overlayTestActive() then endOverlayTest("combat started", true) end
		combatFlag = true
		combatStartedAt = GetTime()
		render()
	elseif event == "PLAYER_REGEN_ENABLED" then
		combatFlag = false
		readErrorAt = nil
		if knownRecheckAfterCombat then
			knownRecheckAfterCombat = false
			scheduleRecheck("combat ended")
		end
		evaluateLive()
		if live.rebuildPending then
			rebuildListeners()
		elseif overlay.pending then
			rebuildOverlay()
		end
		if known then scanAfter(RESYNC_DELAYS, "combat ended") end
		render()
	elseif event == "ENCOUNTER_START" then
		encounter = true
	elseif event == "ENCOUNTER_END" then
		encounter = false
		if known then scanAfter(RESYNC_DELAYS, "encounter ended") end
	elseif event == "GROUP_ROSTER_UPDATE" then
		if pom and pom.holderPlain then
			pom.holderUnit = unitByName(pom.holderPlain)
			pom.holderClass = unitClass(pom.holderUnit) or pom.holderClass
		end
		if known then rebuildListeners() end -- queued until combat ends when in combat
		if known and canReadAuras() then scheduleScan("GROUP_ROSTER_UPDATE") end
		render()
	elseif event == "PLAYER_LOGOUT" then
		save()
	end
end))

Theme:OnChanged(function()
	applyTheme()
	if overlay.host then rebuildOverlay() end -- restyles the overlay buttons (out of combat)
end)
if Panel.OnChanged then
	Panel:OnChanged(function()
		if not running then return end
		syncOverlay() -- e.g. Reset position
		render()
	end)
end

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
local function pomLine()
	local state = displayState()
	if state == "hidden" then return "PoM: tracker idle (Prayer of Mending not known)" end
	if state == "none" then return "PoM: none out" end
	local holder = pom.holderLost and "jumped, holder not seen" or (pom.holderPlain or (hasValue(pom.holderRaw) and "<secret name>") or "unknown")
	local charges = pom.charges and ("%d/%d"):format(pom.charges, pom.maxCharges or MAX_CHARGES)
		or (hasValue(pom.chargesRaw) and "secret (shown via SetText)") or "unknown"
	if state == "unconfirmed" then return ("PoM: last on %s, |cffaaaaaaunconfirmed|r (clock ran out in combat)"):format(holder) end
	local word = "|cffffd100estimated|r"
	if state == "confirmed" then
		word = pom.basis == "live" and "|cff40ff40confirmed (live)|r" or "|cff40ff40confirmed|r"
	end
	return ("PoM: on %s, %.0fs left%s, charges %s, %s (basis %s)"):format(holder,
		max(0, pom.expiresAt - GetTime()), state == "estimated" and " (est.)" or "", charges, word, tostring(pom.basis))
end

-- "player party1-4", "raid1-25"
local function unitsText(units)
	if #units == 0 then return "none" end
	local first, last = units[1], units[#units]
	if #units == 1 then return first end
	if first == "player" then
		return #units == 2 and "player party1" or ("player party1-" .. (#units - 1))
	end
	return first .. "-" .. (last:match("%d+$") or "?")
end

local function callText(api)
	local c = diag.live.calls[api]
	local parts = {}
	if c.ok > 0 then parts[#parts + 1] = "|cff40ff40" .. c.ok .. " ok|r" end
	if c.err > 0 then parts[#parts + 1] = "|cffff4040errored|r (" .. tostring(c.lastErr) .. ")" end
	if c.secret > 0 then parts[#parts + 1] = c.secret .. " secret answers" end
	if c.off and c.err == 0 then parts[#parts + 1] = "|cffff4040" .. tostring(c.lastErr) .. "|r" end
	if #parts == 0 then return "not tried yet" end
	return table.concat(parts, ", ")
end

local function liveStatus(add)
	local L = diag.live
	if live.off then
		add("Tier 3 listener (per-unit UNIT_AURA): |cffff4040off for this session|r: %s. Combat UNIT_AURA events return at once (tier 1 in combat).", live.offWhy or LIVE_OFF_WHY)
	else
		add("Tier 3 listener (per-unit UNIT_AURA): listening on %s%s", unitsText(live.units),
			live.rebuildPending and " (roster changed in combat: rebuild queued until it ends)" or "")
	end
	local names = {}
	for unit in pairs(L.perUnit) do names[#names + 1] = unit end
	table.sort(names)
	if #names == 0 then
		add("Combat payloads per unit (readable/secret): none seen yet")
	else
		local parts, readable, secret, none = {}, 0, 0, 0
		for _, unit in ipairs(names) do
			local u = L.perUnit[unit]
			readable, secret, none = readable + u.readable, secret + u.secret, none + u.none
			parts[#parts + 1] = ("%s %d/%d"):format(unit, u.readable, u.secret)
		end
		add("Combat payloads per unit (readable/secret): %s; total |cff%s%d readable|r, %d secret%s, %d combat%s evaluated",
			#parts <= 10 and table.concat(parts, ", ") or (#parts .. " units"), readable > 0 and "40ff40" or "ff4040", readable,
			secret, none > 0 and (", " .. none .. " without a payload") or "", L.combats, L.combats == 1 and "" or "s")
	end
	for _, api in ipairs(LIVE_APIS) do add("  C_UnitAuras.%s: %s", api, callText(api)) end
	add("Live: %d finds, |cff%s%d jumps followed|r, %d readable removals; ownership: %d not yours, %d unknown; spell IDs: payload %d plain / %d secret, aura reads %d plain / %d secret%s",
		L.found, L.jumps > 0 and "40ff40" or "ffffff", L.jumps, L.removals, L.notMine, L.ownerUnknown,
		L.addedPlainID, L.addedSecretID, L.slotAurasPlain, L.slotAurasSecret,
		L.lastFoundUnit and (("; last on %s %.0fs ago"):format(L.lastFoundUnit, GetTime() - (L.lastFoundAt or 0))) or "")
	if L.cooldownErr then add("  Cooldown:SetCooldownFromDurationObject: |cffff4040%s|r", L.cooldownErr) end
	local o = diag.overlay
	add("Tier 3 overlay (client-drawn AuraContainer): %s%s", o.state, o.err and (" (|cffff4040" .. o.err .. "|r)") or "")
	if overlay.host then
		local okS, shown = pcall(overlay.host.IsShown, overlay.host)
		local okW, w = pcall(overlay.host.GetWidth, overlay.host)
		local okH, h = pcall(overlay.host.GetHeight, overlay.host)
		local cShown, bShown, bTotal = 0, 0, 0
		for _, c in pairs(overlay.containers) do
			local ok, v = pcall(c.IsShown, c)
			if ok and not IsSecret(v) and v then cShown = cShown + 1 end
			for _, b in ipairs(c.ppButtons) do
				bTotal = bTotal + 1
				local okB, vb = pcall(b.IsShown, b)
				if okB and not IsSecret(vb) and vb then bShown = bShown + 1 end
			end
		end
		local size = (okW and okH and not IsSecret(w) and not IsSecret(h) and type(w) == "number" and type(h) == "number")
			and ("%dx%d"):format(w, h) or "?"
		add("  Host: %s, %s; containers shown: %d; slot buttons: %d created, %d shown now", (okS and not IsSecret(shown) and shown) and "shown" or "hidden",
			size, cShown, bTotal, bShown)
	end
	do
		local parts = {}
		for _, name in ipairs(OVERLAY_STEPS) do
			local st = o.steps[name]
			if st then
				parts[#parts + 1] = ("%s %d ok%s"):format(name, st.ok,
					st.failed > 0 and (", |cffff4040%d failed|r (%s)"):format(st.failed, tostring(st.lastErr)) or "")
			end
		end
		add("  Button setup steps: %s", #parts > 0 and table.concat(parts, "; ") or "none run yet (no slot button created)")
	end
	if overlay.test then
		add("  Test overlay: |cffffd100running|r with %s, %.0fs left", overlay.test.name, max(0, overlay.test.untilAt - GetTime()))
	else
		add("  Test overlay: off%s", o.lastTest and (" (last: " .. o.lastTest .. ")") or "")
	end
	if o.containers > 0 then
		local wired, missing = {}, {}
		for method in pairs(o.wired) do wired[#wired + 1] = method end
		for method, why in pairs(o.missing) do missing[#missing + 1] = method .. " (" .. tostring(why) .. ")" end
		table.sort(wired)
		table.sort(missing)
		add("  %d containers; %d slot buttons created by the client; wired: %s%s", o.containers, o.buttons,
			#wired > 0 and table.concat(wired, ", ") or "nothing yet (no button created yet)",
			#missing > 0 and ("; |cffff4040missing|r: " .. table.concat(missing, ", ")) or "")
	end
end

local function getStatus()
	local lines = { pomLine() }
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
	add("Tracking tier now: %s", currentTier())
	liveStatus(add)
	local allowed, reason = canReadAuras()
	add("Aura data now: %s", allowed and "readable" or ("|cffffd100restricted|r (" .. tostring(reason) .. ")"))
	add("Spell: \"%s\" (name from %s); known: %s", pomName, diag.nameFrom, known and ("yes, " .. tostring(diag.knownVia)) or "|cffff4040no|r")
	add("Cast IDs: %s; buff IDs: %s", #diag.castIDs > 0 and table.concat(diag.castIDs, " ") or "none",
		#diag.buffIDs > 0 and table.concat(diag.buffIDs, " ") or "none (matched by name)")
	add("Casts seen: %d (%d with a secret spell ID, %d secret target names)", diag.casts, diag.castSecret, diag.sentSecretTarget)
	add("Holder name (last cast): %s", diag.nameSource or "no cast yet")
	if diag.knownDeferred > 0 then
		add("Spell checks in combat: %d \"not known\" answer%s ignored until combat ended", diag.knownDeferred, diag.knownDeferred == 1 and "" or "s")
	end
	add("Aura scans: %d (%d blocked), last %s; aura API errors: %d%s", diag.scans, diag.blockedScans, diag.lastScanResult,
		diag.auraErrors, diag.lastAuraError and (" (" .. diag.lastAuraError .. ")") or "")
	add("Options: always show %s, charges %s, live overlay %s, scale %d%%, frame %s", option("alwaysShow") and "on" or "off",
		option("showCharges") and "on" or "off", option("liveOverlay") and "on" or "off", getScale(),
		Panel:IsLocked(PANEL_KEY) and "locked" or "unlocked")
	return lines
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local function onEnable()
	running = true
	if not frame then
		frame = createFrame()
		frame:SetScript("OnUpdate", onUpdate)
	end
	-- "Lock frame" defaults to on: lock once, the first time the tracker runs on this character.
	if not option("lockDefaulted") then
		Panel:SetLocked(PANEL_KEY, true)
		setRaw("lockDefaulted", true)
	end
	frame:SetScale(getScale() / 100)
	frame:RestorePosition()
	combatFlag = inCombat()
	if combatFlag then combatStartedAt = GetTime() end
	for event in pairs(SPELL_EVENTS) do PathPack.SafeRegisterEvent(eventFrame, event) end
	for _, event in ipairs(BASE_EVENTS) do PathPack.SafeRegisterEvent(eventFrame, event) end
	applyTheme()
	recheckKnown("enabled")
end

local function onDisable()
	save()
	running = false
	known = false
	pom = nil
	eventFrame:UnregisterAllEvents()
	stopListeners()
	hideOverlay()
	if frame then
		if GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
		frame:Hide()
	end
end

---------------------------------------------------------------------------
-- Settings page section (pageExtra, PathPack 0.5.0+): scale slider, reset position
---------------------------------------------------------------------------
local function buildSettings(page, kit)
	local sec = CreateFrame("Frame", nil, page)
	sec:SetHeight(18 + 14 + 4 + 40 + 8 + 20 + 4)

	sec.label = kit.newText(sec, 10, "text.secondary")
	sec.label:SetPoint("TOPLEFT", sec, "TOPLEFT", 0, -18)
	sec.label:SetText("FRAME")

	local row = CreateFrame("Frame", nil, sec)
	row:SetHeight(40)
	row:SetPoint("TOPLEFT", sec.label, "BOTTOMLEFT", 0, -4)
	row:SetPoint("RIGHT", sec, "RIGHT", 0, 0)
	row.label = kit.newText(row, 12, "text.primary")
	row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -6)
	row.label:SetText("Scale")
	row.sub = kit.newText(row, 11, "text.secondary")
	row.sub:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -4)
	row.sub:SetText("Size of the Prayer of Mending frame")
	row.value = kit.newText(row, 12, "text.primary")
	row.value:SetJustifyH("RIGHT")
	row.value:SetWidth(44)
	row.value:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.slider = kit.createSlider(row, 120, SCALE_MIN, SCALE_MAX, SCALE_STEP, function(value)
		setRaw("scale", value)
		applyScale()
		syncOverlay()
		row.value:SetText(("%d%%"):format(value))
	end)
	row.slider:SetPoint("RIGHT", row.value, "LEFT", -8, 0)
	row.slider:SetScript("OnEnter", function(self)
		kit.showTooltip(self, "Scale", ("%d%%. 50%% to 200%%, saved per character."):format(getScale()))
	end)
	row.slider:SetScript("OnLeave", function() kit.hideTooltip() end)
	row.line = kit.colorTex(row:CreateTexture(nil, "BACKGROUND"), "row.line")
	row.line:SetPoint("BOTTOMLEFT"); row.line:SetPoint("BOTTOMRIGHT"); row.line:SetHeight(1)
	sec.scale = row

	sec.reset = kit.createButton(sec, "Reset position", 110, 20, {
		tooltip = { "Reset position", "Moves the Prayer of Mending frame back to its default spot." },
	})
	sec.reset:SetPoint("TOPLEFT", row, "BOTTOMLEFT", 0, -8)
	sec.reset:SetScript("OnClick", function() Panel:ResetPosition(PANEL_KEY) end)
	sec.test = kit.createButton(sec, "Test overlay", 100, 20, {
		tooltip = { "Test overlay", ("Out of combat: shows one of your own buffs (Inner Fire, Fortitude...) in the client-drawn overlay for %d seconds, so you can see the styled live slot without a pull."):format(TEST_SECONDS) },
	})
	sec.test:SetPoint("LEFT", sec.reset, "RIGHT", 8, 0)
	sec.note = kit.newText(sec, 11, "text.secondary")
	sec.note:SetPoint("LEFT", sec.test, "RIGHT", 10, 0)
	sec.note:SetPoint("RIGHT", sec, "RIGHT", 0, 0)
	if sec.note.SetWordWrap then sec.note:SetWordWrap(false) end
	sec.test:SetScript("OnClick", function()
		local ok, msg = startOverlayTest()
		sec.testMsg = ok and ("Showing %s for %d s"):format(msg, TEST_SECONDS) or msg
		sec.testMsgAt = GetTime()
		sec:Refresh(true, true)
	end)

	sec.Refresh = function(self, available, enabled)
		local on = available and enabled
		self.scale.slider:SetValueSilently(getScale())
		self.scale.value:SetText(("%d%%"):format(getScale()))
		self.scale:SetAlpha(on and 1 or 0.6)
		self.reset:SetAlpha(on and 1 or 0.6)
		self.test:SetAlpha(on and 1 or 0.6)
		local note = ""
		if on and running and not known then note = "Prayer of Mending isn't known on this character." end
		if self.testMsg and self.testMsgAt and GetTime() - self.testMsgAt < TEST_SECONDS + 1 then note = self.testMsg end
		self.note:SetText(note)
	end
	return sec
end

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Prayer of Mending Tracker",
	navName = "PoM Tracker",
	description = "A small frame showing who has your Prayer of Mending, the time left on the current jump and the jumps left. Only runs while you know Prayer of Mending.",
	defaultEnabled = true,
	options = {
		{ key = "alwaysShow", label = "Always show frame", sub = "Show the frame even when no Prayer of Mending is out", default = false,
			OnChange = function() render() end },
		{ key = "showCharges", label = "Show charges", sub = "Jumps left (\"3/5\") when they're known", default = true,
			OnChange = function()
				render()
				if overlay.host then rebuildOverlay() end
			end },
		{ key = "liveOverlay", label = "Client-drawn live overlay", sub = "In combat the game draws your PoM's holder, time and charges over the frame", default = true,
			OnChange = function() rebuildOverlay() end },
		{ key = "locked", label = "Lock frame", sub = "Unlock to drag the frame; it shows while unlocked", default = true,
			get = function() return Panel:IsLocked(PANEL_KEY) or (not option("lockDefaulted")) end,
			set = function(value)
				setRaw("lockDefaulted", true)
				Panel:SetLocked(PANEL_KEY, value and true or false)
			end,
			OnChange = function() render() end },
	},
	pageExtra = buildSettings,
	info = "Out of combat the tracker reads the real holder, time and charges. In combat addons can't read other players' auras on this client, so it counts down on its own 30-second clock from your cast (dimmer, with \"est.\") and tries to follow jumps live: when it can, it shows \"live\" with the time drawn by the game. With the live overlay on, the game itself draws your PoM (holder, time, charges, accent border) over the frame whenever it has it; Test overlay shows that look with one of your own buffs. After combat it re-reads the real aura.",
	OnEnable = onEnable,
	OnDisable = onDisable,
	GetStatus = getStatus,
})

Panel:Describe(PANEL_KEY, {
	title = "Prayer of Mending",
	order = 50,
	isShown = function() return PathPack:IsFeatureEnabled(MODULE_ID, FEATURE_ID) end,
	setShown = function(show) PathPack:SetFeatureEnabled(MODULE_ID, FEATURE_ID, show) end,
})

-- Read-only view for tests (internal).
ns.PoMTracker = {
	GetState = function() return pom end,
	DisplayState = displayState,
	CurrentTier = currentTier,
	Diag = diag,
	Live = live,
	Overlay = overlay,
	TestOverlay = function() return startOverlayTest() end, -- same as the settings button
}
