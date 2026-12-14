-- Dark Sacrifice Guard
-- Dark Sacrifice (Undead priest racial on WoW Forever) drains the caster's health over 15 sec.
-- Casting it at low health can kill you. This feature grays out every action button holding Dark
-- Sacrifice (Blizzard bars, ElvUI / Bartender4 LibActionButton bars) while current health <= the
-- spell's total drain.
--
-- 0.9.0: the machinery (spell resolution, button sources, overlays, the client-side health
-- comparison, events, status) moved to Core/SelfDamageGuard.lua, shared with Shadow Word: Death
-- Guard. This file is the Dark Sacrifice definition: its spell, its tooltip parser and its text.
-- Behavior, status lines and the saved setting (Priest / darkSacrificeGuard) are unchanged.
--
-- Secret health: on WoW Forever UnitHealth("player") is always secret. The drain parsed from the
-- tooltip is a plain number; the engine hands it and the secret health to a StatusBar and the
-- client compares them. Percent drains would need arithmetic on the (secret) max health, so they
-- aren't supported.
--
-- Spell resolution (0.1.1): by hardcoded spell ID first (works on every client language), then by
-- English name.
--
-- Availability (0.7.2): Dark Sacrifice is an Undead PRIEST racial on WoW Forever (other Undead
-- classes don't get it), learned at level 20. The guard is listed under CLASS > Priest and runs
-- only while the character knows the spell (isAvailable). Several client APIs answer differently
-- for racials, so "known" means any of them says yes, or the spellbook scan finds it. The core
-- re-checks on SPELLS_CHANGED / level-up, so no /reload is needed.
local _, ns = ...
if not ns.ok or not ns.SelfDamageGuard then return end

local PathPack = ns.PathPack
local MODULE_ID = ns.MODULE_ID
local FEATURE_ID = "darkSacrificeGuard"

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

-- Flat drain amount for a parsed tooltip, or nil. Percent drains would need arithmetic on the
-- (secret) max health, so they aren't supported.
local function threshold(parsed)
	if not parsed or parsed.percent then return nil end
	return { kind = "flat", value = parsed.value * parsed.mult }
end

local function statusParsed(add, text, parsed)
	if not text then
		add("Parsed drain: n/a")
	elseif parsed and parsed.percent then
		add("Parsed drain: %s (percent drains aren't supported while health is secret)", describeParsed(parsed))
	else
		add("Parsed drain: %s", describeParsed(parsed))
	end
end

local guard = ns.SelfDamageGuard.New({
	label = "Dark Sacrifice",
	spellIDs = { 1277326 },         -- Dark Sacrifice on WoW Forever
	spellName = "Dark Sacrifice",   -- English fallback if the ID doesn't exist on this client
	notLearnedText = "Undead priest racial, learned at level 20; the guard turns on once you learn it",
	Parse = parseDrain,
	Threshold = threshold,
	ReportParsed = function(text, parsed, maxHealth)
		return "Parsed drain: " .. (text and describeParsed(parsed, maxHealth) or "n/a")
	end,
	StatusParsed = statusParsed,
	noThresholdText = "couldn't get a flat drain amount",
})

-- For tests (ns is private to the addon).
ns.DarkSacrificeGuard = { Parse = parseDrain, Threshold = threshold, guard = guard }

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Dark Sacrifice Guard",
	description = "Grays out Dark Sacrifice when casting it would kill you. Visual only; it can't block the cast.",
	-- Settings tree: CLASS > Priest (the module's default), right after PoM Tracker (.toc order).
	-- Gated on the spell, not on race (PathPack 0.7.0+; older cores ignore these). The saved state
	-- stays Priest / darkSacrificeGuard, so the 0.7.1 setting carries over.
	isAvailable = guard.IsLearned,
	unavailableNote = "Undead racial: shown once learned",
	statusTag = "Undead racial",
	defaultEnabled = true,
	OnEnable = guard.OnEnable,
	OnDisable = guard.OnDisable,
	GetStatus = guard.GetStatus,
})
