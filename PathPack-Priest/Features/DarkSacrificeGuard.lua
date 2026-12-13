-- Dark Sacrifice Guard
-- Dark Sacrifice (Undead priest racial on WoW Forever) drains the caster's health over 15 sec.
-- Casting it at low health can kill you. This feature grays out every default Blizzard action
-- button holding Dark Sacrifice while current health <= the spell's total drain.
--
-- Secret health (0.1.2): on WoW Forever UnitHealth("player") is always a secret value, so this
-- addon never reads, compares or formats health. The client does the comparison:
--   * An invisible StatusBar per button covers the icon, with SetMinMaxValues(drain, drain + 1)
--     and SetValue(UnitHealth("player")) passing the secret straight through. Health is an
--     integer, so the fill is either empty (health <= drain) or full (health > drain).
--   * A desaturated copy of the icon lives on the button itself, one sublevel above the icon,
--     anchored from the fill texture's right edge to the icon's right edge. Full fill = zero
--     width (button untouched); empty fill = the gray copy covers the icon.
--   Because the gray copy is a region of the button, it stays below the button's cooldown swipe,
--   hotkey/count text, border and highlight, and can share the icon's mask textures (Masque).
--
-- Buttons come from pluggable sources (0.1.3): Blizzard default bars, and LibActionButton-1.0
-- (ElvUI's embedded "LibActionButton-1.0-ElvUI", Bartender4's "LibActionButton-1.0"). See
-- "Button sources" below.
--
-- Purely cosmetic: no protected attributes, no blocking the cast. Overlays are only created out
-- of combat; updating their value in combat is fine.
--
-- Spell resolution (0.1.1): by hardcoded spell ID first (works on every client language), then by
-- English name.
--
-- Availability (0.7.2): Dark Sacrifice is an Undead PRIEST racial on WoW Forever (other Undead
-- classes don't get it), learned at level 20. The guard is listed under CLASS > Priest and runs
-- only while the character knows the spell (isLearned below; PathPack 0.7.0's isAvailable). Several
-- client APIs answer differently for racials, so "known" means any of them says yes, or the
-- spellbook scan finds it. The core re-checks on SPELLS_CHANGED / level-up, so no /reload is needed.
local _, ns = ...
if not ns.ok then return end

local PathPack = ns.PathPack
local IsSecret = PathPack.IsSecret

-- Runs handlers through the core's protected call (errors are logged in dev builds and still reach
-- the default error handler). Cores older than 0.3.1 have no Protect: handlers run unwrapped.
local protect = PathPack.Protect or function(fn) return fn end

local MODULE_ID = ns.MODULE_ID
local FEATURE_ID = "darkSacrificeGuard"
local SPELL_ID = 1277326            -- Dark Sacrifice on WoW Forever
local SPELL_NAME = "Dark Sacrifice" -- English fallback if the ID doesn't exist on this client
local REPORT_TIMEOUT = 10           -- seconds after enable before the debug line prints regardless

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

local active = false
local refreshPending = false
local eventFrame = CreateFrame("Frame")

local resolvedID         -- spell ID Dark Sacrifice resolved to, or nil
local resolvedVia        -- "spell ID" or "name lookup"
local spellName = SPELL_NAME -- localized name of resolvedID when available
local knownIDs = {}      -- [spellID] = true for extra ranks found in the spellbook
local nameMatch = {}     -- [spellID] = true/false: is this spell Dark Sacrifice (any rank)?
local drainCache = {}    -- [spellID] = parsed drain table, or false if unparseable
local loadState = {}     -- [spellID] = "pending" | "done"
local reported = false   -- one-time debug line printed this session

local overlays = {}      -- [button] = { bar, fill, gray, masks = { [mask] = true }, shown }
local overlayHolder      -- parent frame for the (invisible) measuring bars
local waitingForCombat = false -- a button needs a new overlay but we're in combat lockdown

local FILL_TEXTURE = "Interface\\Buttons\\WHITE8X8"
local MAX_SUBLEVEL = 7

local requestRefresh, tryReport -- forward declarations

---------------------------------------------------------------------------
-- Spell helpers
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
	if ok and texture ~= nil and not IsSecret(texture) then return texture end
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

-- Returns spellID, via. ID first, English name second.
local function resolveSpell()
	if spellExists(SPELL_ID) then return SPELL_ID, "spell ID" end
	local id = lookupIDByName(SPELL_NAME)
	if id then return id, "name lookup" end
	return nil, nil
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

-- Returns true while a spell data load is in flight (the callback will retry what needed it).
local function requestSpellData(spellID)
	local state = loadState[spellID]
	if state == "pending" then return true end
	if state == "done" or not (Spell and Spell.CreateFromSpellID) then return false end
	local spell = Spell:CreateFromSpellID(spellID)
	if not spell or (spell.IsSpellEmpty and spell:IsSpellEmpty()) then
		loadState[spellID] = "done"
		return false
	end
	loadState[spellID] = "pending" -- set first: the callback can run synchronously
	spell:ContinueOnSpellLoad(function()
		loadState[spellID] = "done"
		drainCache[spellID] = nil
		nameMatch[spellID] = nil
		tryReport()
		requestRefresh()
	end)
	return loadState[spellID] == "pending"
end

-- Finds extra known (non-future, non-passive) spellbook entries for Dark Sacrifice.
local function scanSpellbook()
	local found = {}
	local function matches(id, name)
		return id == resolvedID or id == SPELL_ID or (name ~= nil and name == spellName)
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

---------------------------------------------------------------------------
-- Description parsing: total health drain, read at runtime so every rank works.
---------------------------------------------------------------------------
local function isTimeUnit(rest)
	return rest:match("^%s*sec") or rest:match("^%s*min") or rest:match("^%s*hour")
end

-- Returns { value, percent, mult } or nil. Handles:
--   "Drains 360 health over 15 sec"                 -> 360
--   "Drains 24 health every 3 sec for 15 sec"       -> 24 * 5
--   "Drains 24 health per second for 15 sec"        -> 24 * 15
--   "Drains 20% of your maximum health over 15 sec" -> 20% of max health
local function parseDrain(text)
	local s = text:lower()
	s = (s:gsub("|c%x%x%x%x%x%x%x%x", ""))
	s = (s:gsub("|r", ""))
	s = (s:gsub("(%d),(%d%d%d)", "%1%2"))
	s = (s:gsub("(%d),(%d%d%d)", "%1%2"))

	local tokens, pos = {}, 1
	while true do
		local startPos, endPos, num = s:find("(%d+%.?%d*)", pos)
		if not startPos then break end
		local nextDigit = s:find("%d", endPos + 1) or (#s + 1)
		tokens[#tokens + 1] = { value = tonumber(num), rest = s:sub(endPos + 1, nextDigit - 1) }
		pos = nextDigit
	end

	for i, token in ipairs(tokens) do
		local rest = token.rest
		local healthPos = rest:find("health") or rest:find("damage") or rest:find("life")
		local manaPos = rest:find("mana")
		if token.value and healthPos and healthPos <= 40 and not isTimeUnit(rest)
			and not (manaPos and manaPos < healthPos) then
			local mult = 1
			local nextA, nextB = tokens[i + 1], tokens[i + 2]
			if rest:find("every") and nextA and nextB and isTimeUnit(nextA.rest) and isTimeUnit(nextB.rest) and nextA.value > 0 then
				mult = math.floor(nextB.value / nextA.value + 0.5)
			elseif rest:find("per sec") or rest:find("each sec") or rest:find("every sec") or rest:find("a sec") then
				for j = i + 1, #tokens do
					if isTimeUnit(tokens[j].rest) then mult = tokens[j].value break end
				end
			end
			return { value = token.value, percent = rest:sub(1, 1) == "%", mult = mult }
		end
	end
	return nil
end

local function drainAmount(parsed, maxHealth)
	local amount = parsed.value * parsed.mult
	if parsed.percent then amount = maxHealth * amount / 100 end
	return amount
end

-- Human-readable drain; maxHealth (optional, non-secret) converts percent drains to health.
local function describeParsed(parsed, maxHealth)
	if not parsed then return "couldn't find a health amount" end
	if parsed.percent then
		local text = ("%s%% of max health"):format(parsed.value * parsed.mult)
		if maxHealth then text = text .. (" (= %d health)"):format(math.floor(drainAmount(parsed, maxHealth) + 0.5)) end
		return text
	end
	return tostring(parsed.value * parsed.mult) .. " health"
end

-- Returns the parsed drain for a spell, or nil if unavailable (not loaded yet, or unparseable).
local function getParsedDrain(spellID)
	local cached = drainCache[spellID]
	if cached ~= nil then return cached or nil end
	local text = getSpellDescription(spellID)
	if not text then
		requestSpellData(spellID)
		return nil
	end
	local parsed = parseDrain(text)
	drainCache[spellID] = parsed or false
	return parsed
end

local function isDarkSacrifice(spellID)
	if type(spellID) ~= "number" then return false end
	if spellID == resolvedID or knownIDs[spellID] then return true end
	local cached = nameMatch[spellID]
	if cached ~= nil then return cached end
	local name = getSpellName(spellID)
	if name == nil then return false end -- not loaded yet; don't cache
	nameMatch[spellID] = (name == spellName)
	return nameMatch[spellID]
end

local function updateResolution()
	resolvedID, resolvedVia = resolveSpell()
	spellName = (resolvedID and getSpellName(resolvedID)) or SPELL_NAME
end

local function rescanSpell()
	updateResolution()
	local ok, found = pcall(scanSpellbook)
	if not ok then
		PathPack:Debug("Spellbook scan failed: " .. tostring(found), MODULE_ID)
		found = {}
	end
	knownIDs = found
	wipe(nameMatch)
	wipe(drainCache)
	tryReport()
end

-- True when this character has learned Dark Sacrifice (any "known" API says yes, or the spellbook
-- has it). Works while the feature is off: the core calls it to decide whether the guard runs.
local function isLearned()
	updateResolution()
	if not resolvedID then return false end
	if checkKnown(resolvedID) then return true end
	local ok, found = pcall(scanSpellbook)
	return ok and type(found) == "table" and next(found) ~= nil
end

-- Returns known, source, tried for the resolved spell.
local function knownStatus(spellID)
	local known, api, tried = checkKnown(spellID)
	if not known and knownIDs[spellID] then return true, "spellbook scan", tried end
	return known, api, tried
end

---------------------------------------------------------------------------
-- One-time debug line (printed once per session, after chat is ready; the core queues it)
---------------------------------------------------------------------------
tryReport = function(force)
	if reported or not active then return end
	if not resolvedID then
		if not force then return end -- PLAYER_ENTERING_WORLD may still resolve it
		reported = true
		PathPack:Debug(("Dark Sacrifice: couldn't resolve the spell (ID %d doesn't exist on this client and the name lookup for \"%s\" failed). The guard can't work. Run /pathpack status."):format(SPELL_ID, SPELL_NAME), MODULE_ID)
		return
	end

	local text = getSpellDescription(resolvedID)
	if not text and not force and requestSpellData(resolvedID) then return end -- load callback retries
	reported = true

	local known, source = knownStatus(resolvedID)
	local maxHealth = UnitHealthMax("player")
	if IsSecret(maxHealth) then maxHealth = nil end
	local parsed = text and parseDrain(text)
	PathPack:Debug(("Dark Sacrifice: spell %d (by %s), known: %s. Tooltip: %s. Parsed drain: %s."):format(
		resolvedID, resolvedVia,
		known and ("yes, " .. source) or "no",
		text and ("\"" .. text .. "\"") or "(not loaded)",
		text and describeParsed(parsed, maxHealth) or "n/a"), MODULE_ID)
end

---------------------------------------------------------------------------
-- Button sources
--
-- Each source owns a set of action buttons and knows how to read them:
--   key, label
--   IsAvailable()        -> true when the source's bars exist (library loaded, etc.)
--   Enumerate(fn)        -> calls fn(button) for every button it owns
--   GetSpellId(button)   -> spell ID the button currently holds (macros resolved), or nil
--   GetIcon(button)      -> the icon texture region to overlay
--   IsShown(button)      -> true when the button is actually on screen
--   wantsHidden          -> true: also prepare overlays for hidden buttons (bars that show and
--                           hide through state drivers, possibly in combat). false: skip them.
--   Watch(onChange) / Unwatch() -> call onChange() whenever contents/state may have changed
-- The overlay code only ever talks to this interface.
---------------------------------------------------------------------------
local function safeSecret(value)
	if value == nil or IsSecret(value) then return nil end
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
local function spellFromActionSlot(slot)
	if type(slot) ~= "number" or IsSecret(slot) then return nil end
	local hasAction = HasAction(slot)
	if IsSecret(hasAction) or not hasAction then return nil end
	local actionType, id, subType = GetActionInfo(slot)
	actionType, id, subType = safeSecret(actionType), safeSecret(id), safeSecret(subType)
	if actionType == "spell" then return id end
	if actionType == "macro" then
		-- Some clients report the macro's spell directly, others the macro index.
		if subType == "spell" and isDarkSacrifice(id) then return id end
		if GetMacroSpell and id then return safeSecret((GetMacroSpell(id))) end
	end
	return nil
end

--- Blizzard default action bars ---------------------------------------------
local BlizzardSource = { key = "blizzard", label = "Blizzard", wantsHidden = false }
do
	local list, set = nil, {}
	local hooked, globalHooked = {}, false
	local onChange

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

	local function changed() if onChange then onChange() end end

	function BlizzardSource.IsAvailable() return #collect() > 0 end
	function BlizzardSource.Enumerate(fn) for _, button in ipairs(collect()) do fn(button) end end
	BlizzardSource.GetIcon = defaultIcon
	BlizzardSource.IsShown = isShown

	function BlizzardSource.GetSpellId(button)
		local action = button.action
		if type(action) ~= "number" and ActionButton_GetPagedID then action = ActionButton_GetPagedID(button) end
		return spellFromActionSlot(action)
	end

	function BlizzardSource.Watch(fn)
		onChange = fn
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

	-- Hooks can't be removed; they just stop forwarding.
	function BlizzardSource.Unwatch() onChange = nil end
end

--- LibActionButton-1.0 (ElvUI embeds its own fork; Bartender4 uses the original) --------
local LAB_CALLBACKS = { "OnButtonCreated", "OnButtonUpdate", "OnButtonContentsChanged", "OnButtonState" }

local function makeLABSource(key, label, major)
	local source = { key = key, label = label, major = major, wantsHidden = true }
	local owner = {} -- CallbackHandler owner token for this source
	local watching = false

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

	function source.GetSpellId(button)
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
				if kind == "action" then return spellFromActionSlot(tonumber(action)) end
				if kind == "spell" then return tonumber(action) end
			end
		end
		return nil
	end

	function source.Watch(fn)
		local lib = getLib()
		if watching or not (lib and lib.RegisterCallback) then return end
		watching = true
		for _, event in ipairs(LAB_CALLBACKS) do
			lib.RegisterCallback(owner, event, function() fn() end)
		end
	end

	function source.Unwatch()
		local lib = getLib()
		if not watching or not (lib and lib.UnregisterCallback) then return end
		watching = false
		for _, event in ipairs(LAB_CALLBACKS) do lib.UnregisterCallback(owner, event) end
	end

	function source.IsWatching() return watching end
	return source
end

local SOURCES = {
	BlizzardSource,
	makeLABSource("lab-elvui", "LAB (ElvUI)", "LibActionButton-1.0-ElvUI"),
	makeLABSource("lab", "LAB", "LibActionButton-1.0"),
}

-- Flat drain amount for a parsed tooltip, or nil. Percent drains would need arithmetic on the
-- (secret) max health, so they aren't supported.
local function flatDrain(parsed)
	if not parsed or parsed.percent then return nil end
	return parsed.value * parsed.mult
end

-- Returns the Dark Sacrifice spell ID held by `button` of `source`, or nil.
local function buttonDarkSacrifice(source, button)
	local ok, spellID = pcall(source.GetSpellId, button)
	if ok and isDarkSacrifice(spellID) then return spellID end
	return nil
end

---------------------------------------------------------------------------
-- Overlays (see the header comment for how they work). Source-agnostic.
---------------------------------------------------------------------------
local INTERPOLATE_IMMEDIATE = Enum and Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.Immediate

-- Passes the secret health straight to the client. No arithmetic, comparison or test on it.
local function setBarHealth(bar)
	if INTERPOLATE_IMMEDIATE then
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

local function createOverlay(button, icon)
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
	overlays[button] = overlay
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
	if texture == nil or IsSecret(texture) then texture = getSpellTexture(spellID) end
	if texture then gray:SetTexture(texture) end
	gray:SetTexCoord(icon:GetTexCoord())
	gray:SetDesaturated(true)
	local layer, sublevel = icon:GetDrawLayer()
	gray:SetDrawLayer(layer or "ARTWORK", math.min((sublevel or 0) + 1, MAX_SUBLEVEL))
	syncMasks(overlay, icon)
end

-- Shows the overlay for `button`. Returns false if it must wait for combat to end.
local function showOverlay(button, source, spellID, drain)
	local ok, icon = pcall(source.GetIcon, button)
	if not ok or not icon then return true end
	local overlay = overlays[button]
	if not overlay then
		if InCombatLockdown() then return false end
		overlay = createOverlay(button, icon)
	elseif overlay.icon ~= icon then
		anchorOverlay(overlay, icon)
	end
	overlay.source = source
	syncIcon(overlay, icon, spellID)
	overlay.bar:SetMinMaxValues(drain, drain + 1)
	setBarHealth(overlay.bar)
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

local function hideAllOverlays()
	for _, overlay in pairs(overlays) do hideOverlay(overlay) end
end

local function updateHealth()
	for _, overlay in pairs(overlays) do
		if overlay.shown then setBarHealth(overlay.bar) end
	end
end

local seen = {}

local function refresh()
	refreshPending = false
	if not active then return end

	local guarding = resolvedID ~= nil or next(knownIDs) ~= nil
	local deferred = false
	wipe(seen)
	for _, source in ipairs(SOURCES) do
		if source.IsAvailable() then
			source.Enumerate(function(button)
				seen[button] = true
				local spellID = guarding and buttonDarkSacrifice(source, button)
				local drain = spellID and flatDrain(getParsedDrain(spellID))
				if drain and (source.wantsHidden or source.IsShown(button)) then
					if not showOverlay(button, source, spellID, drain) then deferred = true end
				elseif overlays[button] then
					hideOverlay(overlays[button])
				end
			end)
		end
	end
	for button, overlay in pairs(overlays) do
		if not seen[button] then hideOverlay(overlay) end
	end
	waitingForCombat = deferred
end

requestRefresh = function()
	if not active or refreshPending then return end
	refreshPending = true
	C_Timer.After(0, protect(refresh))
end

-- Starts watching any source that has become available (e.g. ElvUI loaded after us).
local function watchSources()
	for _, source in ipairs(SOURCES) do
		if source.IsAvailable() then source.Watch(requestRefresh) end
	end
end

local function unwatchSources()
	for _, source in ipairs(SOURCES) do source.Unwatch() end
end

---------------------------------------------------------------------------
-- /pathpack status
---------------------------------------------------------------------------
local function GetStatus()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end

	-- Fresh lookups so this works (and is accurate) even while the feature is off.
	add("Learned: %s", isLearned() and "|cff40ff40yes|r (the guard can run)"
		or "|cffff4040no|r (Undead priest racial, learned at level 20; the guard turns on once you learn it)")
	updateResolution()

	if resolvedID then
		add("Spell resolved: yes, ID %d (by %s)", resolvedID, resolvedVia)
	else
		add("Spell resolved: |cffff4040no|r (ID %d doesn't exist here, name lookup for \"%s\" failed)", SPELL_ID, SPELL_NAME)
	end

	local known, source, tried = false, nil, {}
	if resolvedID then known, source, tried = knownStatus(resolvedID) end
	if known then
		add("Spell known: yes (%s)", source)
	else
		add("Spell known: no (%s)", #tried > 0 and table.concat(tried, ", ") or "no known-check API answered")
	end

	local text = resolvedID and getSpellDescription(resolvedID)
	if resolvedID and not text then requestSpellData(resolvedID) end
	add("Tooltip: %s", text and ("\"" .. text .. "\"") or "(not loaded yet; try again in a moment)")

	local parsed = text and parseDrain(text)
	local drain = flatDrain(parsed)
	if not text then
		add("Parsed drain: n/a")
	elseif parsed and parsed.percent then
		add("Parsed drain: %s (percent drains aren't supported while health is secret)", describeParsed(parsed))
	else
		add("Parsed drain: %s", describeParsed(parsed))
	end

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
				if buttonDarkSacrifice(src, button) then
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

	local shown, masks = 0, 0
	for button, overlay in pairs(overlays) do
		if overlay.shown and isShown(button) then
			shown = shown + 1
			for _ in pairs(overlay.masks) do masks = masks + 1 end
		end
	end
	add("Overlay method: statusbar, %d shown, %d icon mask(s) copied%s%s", shown, masks,
		waitingForCombat and " (more waiting for combat to end)" or "",
		active and "" or " (feature not running)")

	local state
	if not active then state = "inactive (feature not running)"
	elseif not resolvedID then state = "inactive (spell not resolved)"
	elseif not known then state = "inactive (spell not known)"
	elseif not text then state = "inactive (tooltip not loaded)"
	elseif not drain then state = "inactive (couldn't get a flat drain amount)"
	else state = "|cff40ff40active|r"
	end
	add("State: %s", state)
	return lines
end

---------------------------------------------------------------------------
-- Events and lifecycle
---------------------------------------------------------------------------
local HEALTH_EVENTS = {}
for _, event in ipairs(UNIT_EVENTS) do HEALTH_EVENTS[event] = true end

eventFrame:SetScript("OnEvent", protect(function(_, event, arg1)
	if not active then return end
	if HEALTH_EVENTS[event] then
		updateHealth()
		return
	elseif event == "PLAYER_REGEN_ENABLED" then
		if not waitingForCombat then return end
	elseif event == "ADDON_LOADED" then
		watchSources() -- a bar addon may have just loaded its LibActionButton
	elseif SPELL_EVENTS[event] then
		rescanSpell()
		watchSources()
	elseif event == "SPELL_TEXT_UPDATE" then
		if type(arg1) == "number" then
			drainCache[arg1] = nil
		else
			wipe(drainCache)
		end
	end
	requestRefresh()
end))

local function OnEnable()
	active = true
	watchSources()

	for event in pairs(SPELL_EVENTS) do PathPack.SafeRegisterEvent(eventFrame, event) end
	for _, event in ipairs(REFRESH_EVENTS) do PathPack.SafeRegisterEvent(eventFrame, event) end
	for _, event in ipairs(UNIT_EVENTS) do PathPack.SafeRegisterEvent(eventFrame, event, "player") end
	PathPack.SafeRegisterEvent(eventFrame, "PLAYER_REGEN_ENABLED")
	PathPack.SafeRegisterEvent(eventFrame, "ADDON_LOADED")

	rescanSpell()
	refresh()
	if not reported then
		C_Timer.After(REPORT_TIMEOUT, protect(function() tryReport(true) end))
	end
end

local function OnDisable()
	active = false
	refreshPending = false
	waitingForCombat = false
	eventFrame:UnregisterAllEvents()
	unwatchSources()
	hideAllOverlays()
end

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Dark Sacrifice Guard",
	description = "Grays out Dark Sacrifice when casting it would kill you. Visual only; it can't block the cast.",
	-- Settings tree: CLASS > Priest (the module's default), right after PoM Tracker (.toc order).
	-- Gated on the spell, not on race (PathPack 0.7.0+; older cores ignore these). The saved state
	-- stays Priest / darkSacrificeGuard, so the 0.7.1 setting carries over.
	isAvailable = isLearned,
	unavailableNote = "Undead racial: shown once learned",
	statusTag = "Undead racial",
	defaultEnabled = true,
	OnEnable = OnEnable,
	OnDisable = OnDisable,
	GetStatus = GetStatus,
})
