-- Self-damage guard engine (0.9.0)
-- Shared by the guards that gray out a spell on the action bars while casting it could kill you
-- (Dark Sacrifice Guard, Shadow Word: Death Guard). A guard is a small definition (which spell,
-- how to read its tooltip, what "too low" means) handed to SelfDamageGuard.New; this file does
-- the rest: spell resolution and "known" checks, button discovery, overlays, events and status.
--
-- Secret health: on WoW Forever UnitHealth("player") is always secret (and max health can be), so
-- this file never reads, compares or formats health. The client does the comparison:
--   * An invisible StatusBar per button covers the icon. Its value is passed straight from the
--     client, never inspected here:
--       flat threshold N (health):  SetMinMaxValues(N, N + 1), SetValue(UnitHealth("player")).
--         Health is an integer, so the fill is empty (health <= N) or full (health > N).
--       percent threshold p (0..1): SetMinMaxValues(0, 1), SetValue(UnitHealthPercent("player",
--         false, curve)) with a step curve that is 0 below p (plus a hair) and 1 above. The client
--         evaluates the curve on the secret health percent; the result stays secret. Same 0/1 fill.
--   * A desaturated copy of the icon lives on the button itself, one sublevel above the icon,
--     anchored from the fill texture's right edge to the icon's right edge. Full fill = zero
--     width (button untouched); empty fill = the gray copy covers the icon.
--   Because the gray copy is a region of the button, it stays below the button's cooldown swipe,
--   hotkey/count text, border and highlight, and can share the icon's mask textures (Masque).
--   Only plain numbers parsed from tooltips go into SetMinMaxValues and the curve points.
--
-- Buttons come from pluggable sources: Blizzard default bars, and LibActionButton-1.0 (ElvUI's
-- embedded "LibActionButton-1.0-ElvUI", Bartender4's "LibActionButton-1.0"). Sources are shared
-- by every guard; each guard subscribes to their change notifications.
--
-- Purely cosmetic: no protected attributes, no blocking the cast. Overlays are only created out
-- of combat; updating their value in combat is fine.
--
-- Definition fields (see Features/DarkSacrificeGuard.lua for a complete one):
--   label            "Dark Sacrifice": used in the debug line
--   spellIDs         { id, ... }: tried in order to resolve the spell; every one counts as a rank
--   spellName        English name: fallback lookup, and button matching by name (every rank)
--   notLearnedText   status text after "Learned: no"
--   multiRank        true: status lists known ranks and reads the highest known rank's tooltip
--   Parse(text)      -> parsed table or nil (cached per spell ID until the tooltip may change)
--   Threshold(parsed) -> { kind = "flat", value = health } | { kind = "percent", value = 0..1 }
--                       or nil, reason
--   ReportParsed(text, parsed, maxHealth) -> the last part of the one-time debug line
--   StatusParsed(add, text, parsed, th, reason) adds status lines after the "Tooltip:" line;
--                       th is the resolved threshold ({ mode = "flat" | "curve", ... }) or nil
--   noThresholdText  State text when Threshold gives no reason
--   refreshOnMaxHealth  true: UNIT_MAXHEALTH also refreshes (percent thresholds)
--   reparseEvents    { event, ... }: tooltip may have changed (gear, level, talents); throttled
--   reparseOnAura    true: UNIT_AURA on the player, out of combat only, also re-parses (throttled)
local _, ns = ...
if not ns.ok then return end

local PathPack = ns.PathPack
local IsSecret = PathPack.IsSecret

-- Runs handlers through the core's protected call (errors are logged in dev builds and still reach
-- the default error handler). Cores older than 0.3.1 have no Protect: handlers run unwrapped.
local protect = PathPack.Protect or function(fn) return fn end

local MODULE_ID = ns.MODULE_ID
local REPORT_TIMEOUT = 10  -- seconds after enable before the debug line prints regardless
local REPARSE_DELAY = 1    -- seconds: tooltip re-parse throttle
local CURVE_MARGIN = 0.001 -- percent thresholds gray a hair early (0.1% of max health) to be safe

-- Blizzard default action bar buttons (the "Blizzard" button source).
local BUTTON_PREFIXES = {
	"ActionButton",
	"MultiBarBottomLeftButton",
	"MultiBarBottomRightButton",
	"MultiBarRightButton",
	"MultiBarLeftButton",
	"MultiBar5Button",
	"MultiBar6Button",
	"MultiBar7Button",
	"BonusActionButton",
}
local BUTTONS_PER_BAR = 12

local SPELL_EVENTS = {
	SPELLS_CHANGED = true,
	LEARNED_SPELL_IN_TAB = true,          -- older clients
	LEARNED_SPELL_IN_SKILL_LINE = true,   -- modern name
	PLAYER_ENTERING_WORLD = true,
}
local REFRESH_EVENTS = {
	"ACTIONBAR_SLOT_CHANGED",
	"ACTIONBAR_PAGE_CHANGED",
	"UPDATE_BONUS_ACTIONBAR",
	"UPDATE_MACROS",
	"SPELL_TEXT_UPDATE",
	-- Page/stance/vehicle changes swap what bar buttons hold (LAB also fires OnButtonUpdate).
	"UPDATE_SHAPESHIFT_FORM",
	"UPDATE_VEHICLE_ACTIONBAR",
	"UPDATE_OVERRIDE_ACTIONBAR",
}
local UNIT_EVENTS = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_HEALTH_FREQUENT" }
local HEALTH_EVENTS = {}
for _, event in ipairs(UNIT_EVENTS) do HEALTH_EVENTS[event] = true end

local FILL_TEXTURE = "Interface\\Buttons\\WHITE8X8"
local MAX_SUBLEVEL = 7

local Engine = {}
ns.SelfDamageGuard = Engine

---------------------------------------------------------------------------
-- Spell helpers (plain answers only; anything secret counts as unknown)
---------------------------------------------------------------------------
local function getSpellName(spellID)
	local ok, name
	if C_Spell and C_Spell.GetSpellName then
		ok, name = pcall(C_Spell.GetSpellName, spellID)
	elseif GetSpellInfo then
		ok, name = pcall(GetSpellInfo, spellID)
	end
	if ok and type(name) == "string" and not IsSecret(name) then return name end
	return nil
end

local function getSpellTexture(spellID)
	local ok, texture
	if C_Spell and C_Spell.GetSpellTexture then
		ok, texture = pcall(C_Spell.GetSpellTexture, spellID)
	elseif GetSpellTexture then
		ok, texture = pcall(GetSpellTexture, spellID)
	end
	if ok and not IsSecret(texture) and texture ~= nil then return texture end
	return nil
end

local function getSpellDescription(spellID)
	local ok, text
	if C_Spell and C_Spell.GetSpellDescription then
		ok, text = pcall(C_Spell.GetSpellDescription, spellID)
	elseif GetSpellDescription then
		ok, text = pcall(GetSpellDescription, spellID)
	end
	if not ok or IsSecret(text) or type(text) ~= "string" or text == "" then return nil end
	return text
end

-- "Rank 4" and the like, or nil.
local function getSpellSubtext(spellID)
	local ok, text
	if C_Spell and C_Spell.GetSpellSubtext then
		ok, text = pcall(C_Spell.GetSpellSubtext, spellID)
	elseif GetSpellSubtext then
		ok, text = pcall(GetSpellSubtext, spellID)
	end
	if not ok or IsSecret(text) or type(text) ~= "string" or text == "" then return nil end
	return text
end

local function spellExists(spellID)
	if C_Spell and C_Spell.DoesSpellExist then
		local ok, exists = pcall(C_Spell.DoesSpellExist, spellID)
		if ok and not IsSecret(exists) then return exists and true or false end
	end
	return getSpellName(spellID) ~= nil
end

local function lookupIDByName(name)
	if C_Spell and C_Spell.GetSpellInfo then
		local ok, info = pcall(C_Spell.GetSpellInfo, name)
		if ok and type(info) == "table" and type(info.spellID) == "number" and not IsSecret(info.spellID) then
			return info.spellID
		end
	elseif GetSpellInfo then
		local ok, _, _, _, _, _, _, id = pcall(GetSpellInfo, name)
		if ok and type(id) == "number" and not IsSecret(id) then return id end
	end
	return nil
end

-- "Is the spell known" APIs, tried in order. Every one that exists is tried until one says yes,
-- because racials answer differently across them (and across client generations).
local KNOWN_APIS = {
	{ "IsPlayerSpell", function() return IsPlayerSpell end },
	{ "IsSpellKnownOrOverridesKnown", function() return IsSpellKnownOrOverridesKnown end },
	{ "IsSpellKnown", function() return IsSpellKnown end },
	{ "C_SpellBook.IsSpellKnown", function() return C_SpellBook and C_SpellBook.IsSpellKnown end },
	{ "C_SpellBook.IsSpellKnownOrInSpellBook", function() return C_SpellBook and C_SpellBook.IsSpellKnownOrInSpellBook end },
	{ "C_SpellBook.IsSpellInSpellBook", function() return C_SpellBook and C_SpellBook.IsSpellInSpellBook end },
}

-- Returns known, apiName, triedList.
local function checkKnown(spellID)
	local tried = {}
	for _, api in ipairs(KNOWN_APIS) do
		local fn = api[2]()
		if type(fn) == "function" then
			local ok, result = pcall(fn, spellID)
			if ok and not IsSecret(result) and result then return true, api[1], tried end
			tried[#tried + 1] = api[1] .. "=" .. (not ok and "error" or IsSecret(result) and "secret" or tostring(result))
		end
	end
	return false, nil, tried
end

-- "ID 1277326 doesn't exist" / "IDs 1, 2 don't exist"
local function describeIDs(ids, single, plural)
	local parts = {}
	for i, id in ipairs(ids) do parts[i] = tostring(id) end
	if #parts == 1 then return ("ID %s %s"):format(parts[1], single) end
	return ("IDs %s %s"):format(table.concat(parts, ", "), plural)
end

---------------------------------------------------------------------------
-- Per-guard spell state
---------------------------------------------------------------------------
local requestRefresh, tryReport -- forward declarations

-- Returns true while a spell data load is in flight (the callback will retry what needed it).
local function requestSpellData(g, spellID)
	local state = g.loadState[spellID]
	if state == "pending" then return true end
	if state == "done" or not (Spell and Spell.CreateFromSpellID) then return false end
	local spell = Spell:CreateFromSpellID(spellID)
	if not spell or (spell.IsSpellEmpty and spell:IsSpellEmpty()) then
		g.loadState[spellID] = "done"
		return false
	end
	g.loadState[spellID] = "pending" -- set first: the callback can run synchronously
	spell:ContinueOnSpellLoad(function()
		g.loadState[spellID] = "done"
		g.parseCache[spellID] = nil
		g.nameMatch[spellID] = nil
		tryReport(g)
		requestRefresh(g)
	end)
	return g.loadState[spellID] == "pending"
end

-- Finds known (non-future, non-passive) spellbook entries for the guarded spell (every rank).
local function scanSpellbook(g)
	local found = {}
	local function matches(id, name)
		return id == g.resolvedID or g.idSet[id] == true or (name ~= nil and name == g.spellName)
	end
	if C_SpellBook and C_SpellBook.GetNumSpellBookSkillLines and C_SpellBook.GetSpellBookSkillLineInfo
		and C_SpellBook.GetSpellBookItemInfo then
		local bank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
		local futureType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.FutureSpell
		for line = 1, C_SpellBook.GetNumSpellBookSkillLines() or 0 do
			local info = C_SpellBook.GetSpellBookSkillLineInfo(line)
			if info and info.itemIndexOffset and info.numSpellBookItems then
				for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
					local item = C_SpellBook.GetSpellBookItemInfo(slot, bank)
					if item and item.spellID and matches(item.spellID, item.name)
						and (futureType == nil or item.itemType ~= futureType) and not item.isPassive then
						found[item.spellID] = true
					end
				end
			end
		end
	elseif GetNumSpellTabs and GetSpellTabInfo and GetSpellBookItemName and GetSpellBookItemInfo then
		local bookType = BOOKTYPE_SPELL or "spell"
		for tab = 1, GetNumSpellTabs() do
			local _, _, offset, numSlots = GetSpellTabInfo(tab)
			for slot = (offset or 0) + 1, (offset or 0) + (numSlots or 0) do
				local itemType, spellID = GetSpellBookItemInfo(slot, bookType)
				if itemType == "SPELL" and spellID and matches(spellID, GetSpellBookItemName(slot, bookType)) then
					found[spellID] = true
				end
			end
		end
	end
	return found
end

-- Returns spellID, via. IDs first (in order), English name second.
local function resolveSpell(g)
	for _, id in ipairs(g.def.spellIDs) do
		if spellExists(id) then return id, "spell ID" end
	end
	local id = lookupIDByName(g.def.spellName)
	if id then return id, "name lookup" end
	return nil, nil
end

local function updateResolution(g)
	g.resolvedID, g.resolvedVia = resolveSpell(g)
	g.spellName = (g.resolvedID and getSpellName(g.resolvedID)) or g.def.spellName
end

local function rescanSpell(g)
	updateResolution(g)
	local ok, found = pcall(scanSpellbook, g)
	if not ok then
		PathPack:Debug("Spellbook scan failed: " .. tostring(found), MODULE_ID)
		found = {}
	end
	g.knownIDs = found
	wipe(g.nameMatch)
	wipe(g.parseCache)
	tryReport(g)
end

-- True when this character has learned the spell, any rank (a "known" API says yes for one of
-- the IDs, or the spellbook has it). Works while the feature is off: the core calls it to decide
-- whether the guard runs.
local function isLearned(g)
	updateResolution(g)
	if not g.resolvedID then return false end
	if checkKnown(g.resolvedID) then return true end
	for _, id in ipairs(g.def.spellIDs) do
		if id ~= g.resolvedID and spellExists(id) and checkKnown(id) then return true end
	end
	local ok, found = pcall(scanSpellbook, g)
	return ok and type(found) == "table" and next(found) ~= nil
end

-- Returns known, source, tried for one spell ID.
local function knownStatus(g, spellID)
	local known, api, tried = checkKnown(spellID)
	if not known and g.knownIDs[spellID] then return true, "spellbook scan", tried end
	return known, api, tried
end

local function isMatch(g, spellID)
	if type(spellID) ~= "number" then return false end
	if spellID == g.resolvedID or g.knownIDs[spellID] or g.idSet[spellID] then return true end
	local cached = g.nameMatch[spellID]
	if cached ~= nil then return cached end
	local name = getSpellName(spellID)
	if name == nil then return false end -- not loaded yet; don't cache
	g.nameMatch[spellID] = (name == g.spellName)
	return g.nameMatch[spellID]
end

local function rankNumber(spellID)
	local sub = getSpellSubtext(spellID)
	return sub and tonumber(sub:match("(%d+)")) or nil, sub
end

-- Known ranks as { { id, sub } }, lowest rank first (by rank number, then spell ID).
local function knownRanks(g)
	local set = {}
	for id in pairs(g.knownIDs) do set[id] = true end
	for _, id in ipairs(g.def.spellIDs) do
		if not set[id] and spellExists(id) and checkKnown(id) then set[id] = true end
	end
	if g.resolvedID and not set[g.resolvedID] and checkKnown(g.resolvedID) then set[g.resolvedID] = true end
	local list = {}
	for id in pairs(set) do
		local n, sub = rankNumber(id)
		list[#list + 1] = { id = id, rank = n, sub = sub }
	end
	table.sort(list, function(a, b)
		if a.rank and b.rank and a.rank ~= b.rank then return a.rank < b.rank end
		return a.id < b.id
	end)
	return list
end

-- The spell ID whose tooltip status shows: the highest known rank (multiRank), else the resolved one.
local function statusSpellID(g)
	if g.def.multiRank then
		local ranks = knownRanks(g)
		if #ranks > 0 then return ranks[#ranks].id, ranks end
		return g.resolvedID, ranks
	end
	return g.resolvedID, nil
end

---------------------------------------------------------------------------
-- Tooltip parsing and thresholds
---------------------------------------------------------------------------
-- Returns the parsed tooltip for a spell, or nil if unavailable (not loaded yet, or unparseable).
local function getParsed(g, spellID)
	local cached = g.parseCache[spellID]
	if cached ~= nil then return cached or nil end
	local text = getSpellDescription(spellID)
	if not text then
		requestSpellData(g, spellID)
		return nil
	end
	local ok, parsed = pcall(g.def.Parse, text)
	if not ok then parsed = nil end
	g.parseCache[spellID] = parsed or false
	return parsed
end

local curves = {} -- [percent] = step curve (shared by every guard)

local function hasCurveAPI()
	return C_CurveUtil ~= nil and type(C_CurveUtil.CreateCurve) == "function" and type(UnitHealthPercent) == "function"
		and Enum ~= nil and Enum.LuaCurveType ~= nil and Enum.LuaCurveType.Step ~= nil
end

-- Step curve over health fraction 0..1: 0 at or below `percent` (plus CURVE_MARGIN), 1 above.
local function stepCurve(percent)
	local curve = curves[percent]
	if curve then return curve end
	local ok, made = pcall(C_CurveUtil.CreateCurve)
	if not ok or type(made) ~= "table" and type(made) ~= "userdata" then return nil end
	local built = pcall(function()
		made:SetType(Enum.LuaCurveType.Step)
		made:AddPoint(0, 0)
		made:AddPoint(math.min(percent + CURVE_MARGIN, 1), 1)
	end)
	if not built then return nil end
	curves[percent] = made
	return made
end

-- Turns a definition's threshold into how the overlay draws it. Returns
--   { mode = "flat", value = health, percent = p | nil }  or  { mode = "curve", curve, percent = p }
-- or nil, reason.
local function resolveThreshold(g, parsed)
	if not parsed then return nil, nil end
	local ok, th, reason = pcall(g.def.Threshold, parsed)
	if not ok or not th then return nil, ok and reason or nil end
	if th.kind == "flat" then
		return { mode = "flat", value = th.value }
	elseif th.kind == "percent" then
		if hasCurveAPI() then
			local curve = stepCurve(th.value)
			if curve then return { mode = "curve", curve = curve, percent = th.value } end
		end
		-- No curve API (older client): a percent becomes health only if max health is plain.
		local maxHealth = UnitHealthMax("player")
		if not IsSecret(maxHealth) and type(maxHealth) == "number" and maxHealth > 0 then
			return { mode = "flat", value = math.ceil(maxHealth * th.value), percent = th.value }
		end
		return nil, "no health-percent curve API on this client and max health is secret"
	end
	return nil, reason
end

local function thresholdFor(g, spellID)
	return resolveThreshold(g, getParsed(g, spellID))
end

---------------------------------------------------------------------------
-- One-time debug line (printed once per session, after chat is ready; the core queues it)
---------------------------------------------------------------------------
tryReport = function(g, force)
	if g.reported or not g.active then return end
	local def = g.def
	if not g.resolvedID then
		if not force then return end -- PLAYER_ENTERING_WORLD may still resolve it
		g.reported = true
		PathPack:Debug(("%s: couldn't resolve the spell (%s on this client and the name lookup for \"%s\" failed). The guard can't work. Run /pathpack status."):format(
			def.label, describeIDs(def.spellIDs, "doesn't exist", "don't exist"), def.spellName), MODULE_ID)
		return
	end

	local id = statusSpellID(g)
	local text = getSpellDescription(id)
	if not text and not force and requestSpellData(g, id) then return end -- load callback retries
	g.reported = true

	local known, source = knownStatus(g, id)
	local maxHealth = UnitHealthMax("player")
	if IsSecret(maxHealth) then maxHealth = nil end
	local parsed
	if text then
		local ok, result = pcall(def.Parse, text)
		parsed = ok and result or nil
	end
	PathPack:Debug(("%s: spell %d (by %s), known: %s. Tooltip: %s. %s."):format(
		def.label, id, id == g.resolvedID and g.resolvedVia or "spellbook",
		known and ("yes, " .. source) or "no",
		text and ("\"" .. text .. "\"") or "(not loaded)",
		def.ReportParsed(text, parsed, maxHealth)), MODULE_ID)
end

---------------------------------------------------------------------------
-- Button sources (shared by every guard)
--
-- Each source owns a set of action buttons and knows how to read them:
--   key, label
--   IsAvailable()             -> true when the source's bars exist (library loaded, etc.)
--   Enumerate(fn)             -> calls fn(button) for every button it owns
--   GetSpellId(button, match) -> spell ID the button currently holds (macros resolved), or nil;
--                                match(id) says whether an ID is the guard's spell (macro edge case)
--   GetIcon(button)           -> the icon texture region to overlay
--   IsShown(button)           -> true when the button is actually on screen
--   wantsHidden               -> true: also prepare overlays for hidden buttons (bars that show and
--                                hide through state drivers, possibly in combat). false: skip them.
--   Watch(fn) / Unwatch(fn)   -> fn() is called whenever contents/state may have changed
-- The overlay code only ever talks to this interface.
---------------------------------------------------------------------------
local function safeSecret(value)
	if IsSecret(value) or value == nil then return nil end
	return value
end

local function defaultIcon(button)
	if button.icon then return button.icon end
	if button.Icon then return button.Icon end
	local name = button.GetName and button:GetName()
	return name and _G[name .. "Icon"]
end

local function isShown(button)
	return button.IsVisible and button:IsVisible() and true or false
end

-- Spell held in an action slot (spell, or the spell a macro casts). Nil if unknown or secret.
local function spellFromActionSlot(slot, match)
	if IsSecret(slot) or type(slot) ~= "number" then return nil end
	local hasAction = HasAction(slot)
	if IsSecret(hasAction) or not hasAction then return nil end
	local actionType, id, subType = GetActionInfo(slot)
	actionType, id, subType = safeSecret(actionType), safeSecret(id), safeSecret(subType)
	if actionType == "spell" then return id end
	if actionType == "macro" then
		-- Some clients report the macro's spell directly, others the macro index.
		if subType == "spell" and match(id) then return id end
		if GetMacroSpell and id then return safeSecret((GetMacroSpell(id))) end
	end
	return nil
end

local function notify(listeners)
	for fn in pairs(listeners) do fn() end
end

--- Blizzard default action bars ---------------------------------------------
local BlizzardSource = { key = "blizzard", label = "Blizzard", wantsHidden = false }
do
	local list, set = nil, {}
	local hooked, globalHooked = {}, false
	local listeners = {}

	local function collect()
		list = list or {}
		for _, prefix in ipairs(BUTTON_PREFIXES) do
			for i = 1, BUTTONS_PER_BAR do
				local button = _G[prefix .. i]
				if button and not set[button] then
					set[button] = true
					list[#list + 1] = button
				end
			end
		end
		return list
	end

	local function changed() notify(listeners) end

	function BlizzardSource.IsAvailable() return #collect() > 0 end
	function BlizzardSource.Enumerate(fn) for _, button in ipairs(collect()) do fn(button) end end
	BlizzardSource.GetIcon = defaultIcon
	BlizzardSource.IsShown = isShown

	function BlizzardSource.GetSpellId(button, match)
		local action = button.action
		if type(action) ~= "number" and ActionButton_GetPagedID then action = ActionButton_GetPagedID(button) end
		return spellFromActionSlot(action, match)
	end

	function BlizzardSource.Watch(fn)
		listeners[fn] = true
		for _, button in ipairs(collect()) do
			if not hooked[button] then
				hooked[button] = true
				if type(button.Update) == "function" then hooksecurefunc(button, "Update", changed) end
				-- ElvUI hides Blizzard buttons; catch them being shown again.
				if button.HookScript then button:HookScript("OnShow", changed) end
			end
		end
		if not globalHooked then
			globalHooked = true
			-- Older action button templates use a global function instead of a mixin method.
			if type(ActionButton_Update) == "function" then hooksecurefunc("ActionButton_Update", changed) end
		end
	end

	-- Hooks can't be removed; they just stop forwarding to this listener.
	function BlizzardSource.Unwatch(fn) listeners[fn] = nil end
end

--- LibActionButton-1.0 (ElvUI embeds its own fork; Bartender4 uses the original) --------
local LAB_CALLBACKS = { "OnButtonCreated", "OnButtonUpdate", "OnButtonContentsChanged", "OnButtonState" }

local function makeLABSource(key, label, major)
	local source = { key = key, label = label, major = major, wantsHidden = true }
	local owner = {} -- CallbackHandler owner token for this source
	local registered = false
	local listeners = {}

	local function getLib()
		return LibStub and LibStub(major, true) or nil
	end

	function source.IsAvailable() return getLib() ~= nil end

	function source.Enumerate(fn)
		local lib = getLib()
		if not lib then return end
		local registry = lib.buttonRegistry
		if type(registry) ~= "table" and lib.GetAllButtons then registry = lib:GetAllButtons() end
		if type(registry) ~= "table" then return end
		for button in pairs(registry) do fn(button) end
	end

	source.GetIcon = defaultIcon
	source.IsShown = isShown

	function source.GetSpellId(button, match)
		if type(button.GetSpellId) == "function" then
			local ok, spellID = pcall(button.GetSpellId, button)
			spellID = ok and safeSecret(spellID)
			if type(spellID) == "number" then return spellID end
		end
		-- LAB's Macro type returns nil from GetSpellId; resolve it ourselves.
		if type(button.GetAction) == "function" then
			local ok, kind, action = pcall(button.GetAction, button)
			if ok then
				kind, action = safeSecret(kind), safeSecret(action)
				if kind == "macro" and action and GetMacroSpell then return safeSecret((GetMacroSpell(action))) end
				if kind == "action" then return spellFromActionSlot(tonumber(action), match) end
				if kind == "spell" then return tonumber(action) end
			end
		end
		return nil
	end

	function source.Watch(fn)
		listeners[fn] = true
		local lib = getLib()
		if registered or not (lib and lib.RegisterCallback) then return end
		registered = true
		for _, event in ipairs(LAB_CALLBACKS) do
			lib.RegisterCallback(owner, event, function() notify(listeners) end)
		end
	end

	-- Unregisters from the library once no guard listens any more.
	function source.Unwatch(fn)
		listeners[fn] = nil
		if next(listeners) ~= nil then return end
		local lib = getLib()
		if not registered or not (lib and lib.UnregisterCallback) then return end
		registered = false
		for _, event in ipairs(LAB_CALLBACKS) do lib.UnregisterCallback(owner, event) end
	end

	function source.IsWatching() return registered end
	return source
end

local SOURCES = {
	BlizzardSource,
	makeLABSource("lab-elvui", "LAB (ElvUI)", "LibActionButton-1.0-ElvUI"),
	makeLABSource("lab", "LAB", "LibActionButton-1.0"),
}
Engine.SOURCES = SOURCES

-- Returns the guarded spell ID held by `button` of `source`, or nil.
local function buttonSpell(g, source, button)
	local ok, spellID = pcall(source.GetSpellId, button, g.match)
	if ok and isMatch(g, spellID) then return spellID end
	return nil
end

---------------------------------------------------------------------------
-- Overlays (see the header comment for how they work). Source-agnostic.
---------------------------------------------------------------------------
local INTERPOLATE_IMMEDIATE = Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.Immediate
local overlayHolder -- parent frame for the (invisible) measuring bars, shared by every guard

-- Passes the secret health (or the client's curve result for it) straight to the client.
-- No arithmetic, comparison or test on it.
local function setBarHealth(overlay)
	local bar = overlay.bar
	if overlay.curve then
		if INTERPOLATE_IMMEDIATE then
			bar:SetValue(UnitHealthPercent("player", false, overlay.curve), INTERPOLATE_IMMEDIATE)
		else
			bar:SetValue(UnitHealthPercent("player", false, overlay.curve))
		end
	elseif INTERPOLATE_IMMEDIATE then
		bar:SetValue(UnitHealth("player"), INTERPOLATE_IMMEDIATE)
	else
		bar:SetValue(UnitHealth("player"))
	end
end

local function anchorOverlay(overlay, icon)
	overlay.icon = icon
	overlay.bar:ClearAllPoints()
	overlay.bar:SetAllPoints(icon)
	overlay.gray:ClearAllPoints()
	overlay.gray:SetPoint("TOPLEFT", overlay.fill, "TOPRIGHT")
	overlay.gray:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT")
end

local function createOverlay(g, button, icon)
	if not overlayHolder then
		overlayHolder = CreateFrame("Frame", nil, UIParent)
		overlayHolder:SetAllPoints(UIParent)
	end

	local bar = CreateFrame("StatusBar", nil, overlayHolder)
	bar:SetStatusBarTexture(FILL_TEXTURE)
	bar:SetStatusBarColor(0, 0, 0, 0) -- invisible: the bar only measures
	if bar.SetOrientation then bar:SetOrientation("HORIZONTAL") end
	if bar.SetReverseFill then bar:SetReverseFill(false) end
	if bar.EnableMouse then bar:EnableMouse(false) end

	local gray = button:CreateTexture(nil, "ARTWORK")
	gray:SetDesaturated(true)

	local overlay = { bar = bar, fill = bar:GetStatusBarTexture(), gray = gray, masks = {}, shown = false }
	anchorOverlay(overlay, icon)
	g.overlays[button] = overlay
	return overlay
end

-- Gives the gray copy the same masks as the icon (Masque skins, round icons). Best effort.
local function syncMasks(overlay, icon)
	local gray = overlay.gray
	if not (icon.GetNumMaskTextures and icon.GetMaskTexture and gray.AddMaskTexture and gray.RemoveMaskTexture) then return end
	local want = {}
	local okCount, count = pcall(icon.GetNumMaskTextures, icon)
	if okCount and type(count) == "number" then
		for i = 1, count do
			local ok, mask = pcall(icon.GetMaskTexture, icon, i)
			if ok and mask then want[mask] = true end
		end
	end
	for mask in pairs(overlay.masks) do
		if not want[mask] then
			pcall(gray.RemoveMaskTexture, gray, mask)
			overlay.masks[mask] = nil
		end
	end
	for mask in pairs(want) do
		if not overlay.masks[mask] and pcall(gray.AddMaskTexture, gray, mask) then
			overlay.masks[mask] = true
		end
	end
end

-- Copies texture, texcoords, draw layer and masks from the icon. Run on every refresh, because
-- ElvUI (TrimIcon), Masque and macros all change these after the button is created.
local function syncIcon(overlay, icon, spellID)
	local gray = overlay.gray
	local texture = icon:GetTexture()
	if IsSecret(texture) or texture == nil then texture = getSpellTexture(spellID) end
	if texture then gray:SetTexture(texture) end
	gray:SetTexCoord(icon:GetTexCoord())
	gray:SetDesaturated(true)
	local layer, sublevel = icon:GetDrawLayer()
	gray:SetDrawLayer(layer or "ARTWORK", math.min((sublevel or 0) + 1, MAX_SUBLEVEL))
	syncMasks(overlay, icon)
end

-- Shows the overlay for `button`. Returns false if it must wait for combat to end.
local function showOverlay(g, button, source, spellID, th)
	local ok, icon = pcall(source.GetIcon, button)
	if not ok or not icon then return true end
	local overlay = g.overlays[button]
	if not overlay then
		if InCombatLockdown() then return false end
		overlay = createOverlay(g, button, icon)
	elseif overlay.icon ~= icon then
		anchorOverlay(overlay, icon)
	end
	overlay.source = source
	syncIcon(overlay, icon, spellID)
	if th.mode == "curve" then
		overlay.curve = th.curve
		overlay.bar:SetMinMaxValues(0, 1)
	else
		overlay.curve = nil
		overlay.bar:SetMinMaxValues(th.value, th.value + 1)
	end
	setBarHealth(overlay)
	overlay.bar:Show()
	overlay.gray:Show()
	overlay.shown = true
	return true
end

local function hideOverlay(overlay)
	overlay.gray:Hide()
	overlay.bar:Hide()
	overlay.shown = false
end

local function hideAllOverlays(g)
	for _, overlay in pairs(g.overlays) do hideOverlay(overlay) end
end

local function updateHealth(g)
	for _, overlay in pairs(g.overlays) do
		if overlay.shown then setBarHealth(overlay) end
	end
end

local function refresh(g)
	g.refreshPending = false
	if not g.active then return end

	local guarding = g.resolvedID ~= nil or next(g.knownIDs) ~= nil
	local deferred = false
	local seen = g.seen
	wipe(seen)
	for _, source in ipairs(SOURCES) do
		if source.IsAvailable() then
			source.Enumerate(function(button)
				seen[button] = true
				local spellID = guarding and buttonSpell(g, source, button)
				local th = spellID and thresholdFor(g, spellID)
				if th and (source.wantsHidden or source.IsShown(button)) then
					if not showOverlay(g, button, source, spellID, th) then deferred = true end
				elseif g.overlays[button] then
					hideOverlay(g.overlays[button])
				end
			end)
		end
	end
	for button, overlay in pairs(g.overlays) do
		if not seen[button] then hideOverlay(overlay) end
	end
	g.waitingForCombat = deferred
end

requestRefresh = function(g)
	if not g.active or g.refreshPending then return end
	g.refreshPending = true
	C_Timer.After(0, g.refreshNow)
end

-- The tooltip may have changed (gear, level, talents, buffs): forget parsed tooltips, throttled.
local function requestReparse(g)
	if not g.active or g.reparsePending then return end
	g.reparsePending = true
	C_Timer.After(REPARSE_DELAY, protect(function()
		g.reparsePending = false
		if not g.active then return end
		wipe(g.parseCache)
		g.reparses = g.reparses + 1
		requestRefresh(g)
	end))
end

-- Starts watching any source that has become available (e.g. ElvUI loaded after us).
local function watchSources(g)
	for _, source in ipairs(SOURCES) do
		if source.IsAvailable() then source.Watch(g.onSourceChange) end
	end
end

local function unwatchSources(g)
	for _, source in ipairs(SOURCES) do source.Unwatch(g.onSourceChange) end
end

---------------------------------------------------------------------------
-- /pathpack status
---------------------------------------------------------------------------
local function getStatus(g)
	local def = g.def
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end

	-- Fresh lookups so this works (and is accurate) even while the feature is off.
	add("Learned: %s", isLearned(g) and "|cff40ff40yes|r (the guard can run)"
		or ("|cffff4040no|r (" .. def.notLearnedText .. ")"))
	updateResolution(g)
	if def.multiRank then
		local ok, found = pcall(scanSpellbook, g)
		if ok then g.knownIDs = found end
	end

	if g.resolvedID then
		add("Spell resolved: yes, ID %d (by %s)", g.resolvedID, g.resolvedVia)
	else
		add("Spell resolved: |cffff4040no|r (%s here, name lookup for \"%s\" failed)",
			describeIDs(def.spellIDs, "doesn't exist", "don't exist"), def.spellName)
	end

	local id, ranks = statusSpellID(g)
	local known, source, tried = false, nil, {}
	if id then known, source, tried = knownStatus(g, id) end
	if known then
		add("Spell known: yes (%s)", source)
	else
		add("Spell known: no (%s)", #tried > 0 and table.concat(tried, ", ") or "no known-check API answered")
	end
	if def.multiRank then
		local parts = {}
		for _, r in ipairs(ranks or {}) do parts[#parts + 1] = ("%s (%d)"):format(r.sub or "rank ?", r.id) end
		add("Ranks known: %s", #parts > 0 and table.concat(parts, ", ") or "none")
	end

	local text = id and getSpellDescription(id)
	if id and not text then requestSpellData(g, id) end
	if def.multiRank and id then
		local sub = getSpellSubtext(id)
		add("Tooltip (%s%d): %s", sub and (sub .. ", ID ") or "ID ", id,
			text and ("\"" .. text .. "\"") or "(not loaded yet; try again in a moment)")
	else
		add("Tooltip: %s", text and ("\"" .. text .. "\"") or "(not loaded yet; try again in a moment)")
	end

	local parsed
	if text then
		local ok, result = pcall(def.Parse, text)
		parsed = ok and result or nil
	end
	local th, reason = resolveThreshold(g, parsed)
	def.StatusParsed(add, text, parsed, th, reason)

	-- Only the type test below touches health; the value itself is never inspected.
	local health = UnitHealth("player")
	if IsSecret(health) then
		add("Current HP: secret (compared by the client)")
	else
		add("Current HP: %d / %d", health, UnitHealthMax("player"))
	end

	-- Sources, and which shown buttons hold the spell.
	local sourceParts, holdingParts = {}, {}
	local holding, hiddenHolding = 0, 0
	for _, src in ipairs(SOURCES) do
		if src.IsAvailable() then
			local total, visible = 0, 0
			src.Enumerate(function(button)
				total = total + 1
				if src.IsShown(button) then visible = visible + 1 end
				if buttonSpell(g, src, button) then
					if src.IsShown(button) then
						holding = holding + 1
						local name = button.GetName and button:GetName() or "?"
						holdingParts[#holdingParts + 1] = ("%s (%s)"):format(name, src.label)
					else
						hiddenHolding = hiddenHolding + 1
					end
				end
			end)
			sourceParts[#sourceParts + 1] = ("%s: active, %d buttons (%d shown)"):format(src.label, total, visible)
		else
			sourceParts[#sourceParts + 1] = ("%s: not loaded"):format(src.label)
		end
	end
	add("Button sources: %s", table.concat(sourceParts, "; "))
	add("Action buttons holding the spell: %d%s%s", holding,
		holding > 0 and (" - " .. table.concat(holdingParts, ", ")) or "",
		hiddenHolding > 0 and (" (+%d on hidden bars, not counted)"):format(hiddenHolding) or "")

	local shown, masks, curved = 0, 0, 0
	for button, overlay in pairs(g.overlays) do
		if overlay.shown and isShown(button) then
			shown = shown + 1
			if overlay.curve then curved = curved + 1 end
			for _ in pairs(overlay.masks) do masks = masks + 1 end
		end
	end
	local method = "statusbar"
	if curved > 0 or (th and th.mode == "curve") then method = "statusbar fed by a health-percent step curve" end
	add("Overlay method: %s, %d shown, %d icon mask(s) copied%s%s", method, shown, masks,
		g.waitingForCombat and " (more waiting for combat to end)" or "",
		g.active and "" or " (feature not running)")

	local state
	if not g.active then state = "inactive (feature not running)"
	elseif not g.resolvedID then state = "inactive (spell not resolved)"
	elseif not known then state = "inactive (spell not known)"
	elseif not text then state = "inactive (tooltip not loaded)"
	elseif not th then state = "inactive (" .. (reason or def.noThresholdText) .. ")"
	else state = "|cff40ff40active|r"
	end
	add("State: %s", state)
	return lines
end

---------------------------------------------------------------------------
-- Events and lifecycle
---------------------------------------------------------------------------
local function onEvent(g, event, arg1)
	if not g.active then return end
	if HEALTH_EVENTS[event] then
		updateHealth(g)
		if event == "UNIT_MAXHEALTH" and g.def.refreshOnMaxHealth then requestRefresh(g) end
		return
	elseif g.reparseSet[event] then
		requestReparse(g)
		return
	elseif event == "UNIT_AURA" then
		-- The payload may be secret and is never read. In combat the tooltip can wait.
		if not InCombatLockdown() then requestReparse(g) end
		return
	elseif event == "PLAYER_REGEN_ENABLED" then
		if not g.waitingForCombat then return end
	elseif event == "ADDON_LOADED" then
		watchSources(g) -- a bar addon may have just loaded its LibActionButton
	elseif SPELL_EVENTS[event] then
		rescanSpell(g)
		watchSources(g)
	elseif event == "SPELL_TEXT_UPDATE" then
		if not IsSecret(arg1) and type(arg1) == "number" then
			g.parseCache[arg1] = nil
		else
			wipe(g.parseCache)
		end
	end
	requestRefresh(g)
end

local function onEnable(g)
	g.active = true
	watchSources(g)

	local frame = g.eventFrame
	for event in pairs(SPELL_EVENTS) do PathPack.SafeRegisterEvent(frame, event) end
	for _, event in ipairs(REFRESH_EVENTS) do PathPack.SafeRegisterEvent(frame, event) end
	for _, event in ipairs(UNIT_EVENTS) do PathPack.SafeRegisterEvent(frame, event, "player") end
	for event in pairs(g.reparseSet) do PathPack.SafeRegisterEvent(frame, event) end
	if g.def.reparseOnAura then PathPack.SafeRegisterEvent(frame, "UNIT_AURA", "player") end
	PathPack.SafeRegisterEvent(frame, "PLAYER_REGEN_ENABLED")
	PathPack.SafeRegisterEvent(frame, "ADDON_LOADED")

	rescanSpell(g)
	refresh(g)
	if not g.reported then
		C_Timer.After(REPORT_TIMEOUT, protect(function() tryReport(g, true) end))
	end
end

local function onDisable(g)
	g.active = false
	g.refreshPending = false
	g.waitingForCombat = false
	g.eventFrame:UnregisterAllEvents()
	unwatchSources(g)
	hideAllOverlays(g)
end

-- Creates a guard. Returns a handle with IsLearned, OnEnable, OnDisable, GetStatus (each ignores
-- its arguments, so they can go straight into PathPack:RegisterFeature) and, for tests, State().
function Engine.New(def)
	local g = {
		def = def,
		active = false,
		refreshPending = false,
		reparsePending = false,
		reparses = 0,
		eventFrame = CreateFrame("Frame"),
		spellName = def.spellName,
		idSet = {},
		knownIDs = {},   -- [spellID] = true for ranks found in the spellbook
		nameMatch = {},  -- [spellID] = true/false: is this spell the guarded one (any rank)?
		parseCache = {}, -- [spellID] = parsed tooltip, or false if unparseable
		loadState = {},  -- [spellID] = "pending" | "done"
		reported = false,
		overlays = {},   -- [button] = { bar, fill, gray, masks = { [mask] = true }, shown, curve }
		seen = {},
		waitingForCombat = false, -- a button needs a new overlay but we're in combat lockdown
		reparseSet = {},
	}
	for _, id in ipairs(def.spellIDs) do g.idSet[id] = true end
	for _, event in ipairs(def.reparseEvents or {}) do g.reparseSet[event] = true end
	g.match = function(id) return isMatch(g, id) end
	g.refreshNow = protect(function() refresh(g) end)
	g.onSourceChange = function() requestRefresh(g) end
	g.eventFrame:SetScript("OnEvent", protect(function(_, event, arg1) onEvent(g, event, arg1) end))

	return {
		IsLearned = function() return isLearned(g) end,
		OnEnable = function() onEnable(g) end,
		OnDisable = function() onDisable(g) end,
		GetStatus = function() return getStatus(g) end,
		State = function() return g end,
	}
end
