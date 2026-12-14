-- Shadow Word: Death Guard (0.9.0)
-- Shadow Word: Death (baseline priest spell on WoW Forever, learned at level 32, ranks at 32 / 40 /
-- 48 / 56) hurts the caster if the target survives. This feature grays out every action button
-- holding it (any rank; Blizzard bars, ElvUI / Bartender4 LibActionButton bars) while the
-- worst-case backlash would kill you. Visual reminder only; it never blocks the cast.
--
-- The backlash on Forever (researched for 0.9.0):
--   * Tooltip: "A word of dark binding that inflicts 444 to 472 Shadow damage to the target. If your
--     target is not killed by Shadow Word: Death, you take backlash damage equal to 30% of your
--     maximum health." (rank 4; Blizzard raised it from 10% to 30% in the 2 Nov 2026 notes.)
--   * A combat log from this client agrees: a critical hit for 712 was followed 1.0 sec later by a
--     backlash (spell 1309598) of 1572 before absorbs = 30% of the caster's 5242 max health; a
--     Power Word: Shield absorbed 472 of it. Targets that died within that second caused none.
--   So the backlash is a share of max health: crits, spell power and the damage range don't change
--   it. The worst case is the full share with no shield to soak it (absorbs only help).
--
-- The guard reads the rule from the tooltip at runtime, so a future change is picked up:
--   "N% of your maximum health"     -> gray while health <= N% of max health. The engine feeds the
--                                     client's UnitHealthPercent through a step curve; health and
--                                     max health stay secret and only N (from the tooltip) is used.
--   "equal to the damage" (old wording, as in the original version of the spell)
--                                   -> gray while health <= top of the damage range x CRIT_MULT.
--                                     The tooltip's range doesn't include spell power, so status
--                                     warns that this estimate can run low.
--   neither                         -> the guard draws nothing; status says why.
-- The tooltip is re-parsed (throttled) when it can change: spells learned, level-up, gear, talents,
-- and player auras out of combat.
local _, ns = ...
if not ns.ok or not ns.SelfDamageGuard then return end

local PathPack = ns.PathPack
local MODULE_ID = ns.MODULE_ID
local FEATURE_ID = "shadowWordDeathGuard"

-- Damage-based backlash only (not the current rule): crit damage on this client is at least x1.5,
-- and Shadowform adds to it (a 1.66x crit shows in the combat log). x2 covers both, as a safe
-- assumption, since the exact multiplier isn't confirmed.
local CRIT_MULT = 2

local function clean(text)
	local s = text:lower()
	s = (s:gsub("|c%x%x%x%x%x%x%x%x", ""))
	s = (s:gsub("|r", ""))
	s = (s:gsub("(%d),(%d%d%d)", "%1%2"))
	s = (s:gsub("(%d),(%d%d%d)", "%1%2"))
	return s
end

-- Returns { low, high, percent = 0..1 | nil, damageBased = bool } or nil when the tooltip has
-- neither a damage amount nor a backlash rule. Handles:
--   "inflicts 444 to 472 Shadow damage to the target"   -> low 444, high 472
--   "inflicts 444-472 Shadow damage" / "inflicts 450 Shadow damage"
--   "...you take backlash damage equal to 30% of your maximum health" -> percent 0.30
--   "...the caster takes damage equal to the damage inflicted upon the target" -> damageBased
local function parseDeath(text)
	local s = clean(text)
	local low, high = s:match("(%d+%.?%d*)%s+to%s+(%d+%.?%d*)%s+shadow damage")
	if not low then low, high = s:match("(%d+%.?%d*)%s*%-%s*(%d+%.?%d*)%s+shadow damage") end
	if not low then
		low = s:match("(%d+%.?%d*)%s+shadow damage")
		high = low
	end
	local pct = s:match("(%d+%.?%d*)%%%s+of%s+your%s+max[%a]*%s+health")
		or s:match("(%d+%.?%d*)%%%s+of%s+[%a%s]-max[%a]*%s+health")
	local damageBased = s:find("equal to the damage", 1, true) ~= nil
		or s:find("equal to the amount of damage", 1, true) ~= nil
	local parsed = {
		low = tonumber(low),
		high = tonumber(high),
		percent = pct and tonumber(pct) and tonumber(pct) / 100 or nil,
		damageBased = damageBased,
	}
	if not parsed.high and not parsed.percent and not damageBased then return nil end
	return parsed
end

-- Worst-case backlash as an engine threshold, or nil, reason.
local function threshold(parsed)
	if not parsed then return nil, "couldn't read the tooltip" end
	if parsed.percent then
		if parsed.percent <= 0 or parsed.percent >= 1 then return nil, "backlash percent out of range" end
		return { kind = "percent", value = parsed.percent }
	end
	if parsed.damageBased then
		if not parsed.high then return nil, "backlash equals damage dealt, but no damage range in the tooltip" end
		return { kind = "flat", value = math.ceil(parsed.high * CRIT_MULT) }
	end
	return nil, "no backlash rule in the tooltip"
end

local function pctText(p)
	local n = math.floor(p * 1000 + 0.5) / 10 -- 0.3 * 100 isn't exactly 30 in floating point
	if n == math.floor(n) then return ("%d%%"):format(n) end
	return ("%.1f%%"):format(n)
end

local function describeDamage(parsed)
	if not parsed or not parsed.high then return "no damage range found" end
	if parsed.low == parsed.high then return ("%s Shadow"):format(parsed.high) end
	return ("%s to %s Shadow"):format(parsed.low, parsed.high)
end

local function describeRule(parsed)
	if not parsed then return "not found" end
	if parsed.percent then return pctText(parsed.percent) .. " of max health if the target survives" end
	if parsed.damageBased then return "equal to the damage dealt if the target survives" end
	return "not found in the tooltip"
end

local function statusParsed(add, text, parsed, th, reason)
	if not text then
		add("Parsed: n/a (tooltip not loaded)")
		return
	end
	add("Parsed damage: %s (tooltip numbers; spell power isn't in them)", describeDamage(parsed))
	add("Backlash rule: %s", describeRule(parsed))
	if parsed and parsed.percent then
		add("Worst-case backlash used: %s of max health, no shield (grays at or below %s health)",
			pctText(parsed.percent), pctText(math.min(parsed.percent + 0.001, 1)))
		add("Crit assumption: none needed. The backlash is a share of max health, not of the damage dealt, so crits and spell power don't change it (matches this client's combat log)")
	elseif parsed and parsed.damageBased and parsed.high then
		add("Worst-case backlash used: %d health (top of range %s x %d for a crit)", math.ceil(parsed.high * CRIT_MULT), parsed.high, CRIT_MULT)
		add("Crit assumption: x%d (safe assumption: crit size unconfirmed). Spell power isn't in the tooltip, so this can still run low", CRIT_MULT)
	else
		add("Worst-case backlash used: none (%s)", reason or "couldn't read the tooltip")
	end
	if not th then
		add("HP comparison: none (%s)", reason or "no threshold")
	elseif th.mode == "curve" then
		add("HP comparison: secret health percent, through a step curve at %s, into a statusbar; compared by the client", pctText(th.percent))
	elseif th.percent then
		add("HP comparison: secret health into a statusbar at %d health (%s of plain max health; no curve API here); compared by the client", th.value, pctText(th.percent))
	else
		add("HP comparison: secret health into a statusbar at %d health; compared by the client", th.value)
	end
end

local guard = ns.SelfDamageGuard.New({
	label = "Shadow Word: Death",
	-- Rank 1 and rank 4 as seen in this client's combat log (the 0.9.0 research). Other ranks are
	-- found by name in the spellbook and on the buttons.
	spellIDs = { 1309595, 1309636 },
	spellName = "Shadow Word: Death",
	notLearnedText = "priest spell, learned at level 32; the guard turns on once you learn it",
	multiRank = true,
	Parse = parseDeath,
	Threshold = threshold,
	ReportParsed = function(text, parsed)
		if not text then return "Parsed: n/a" end
		return ("Parsed damage: %s. Backlash: %s"):format(describeDamage(parsed), describeRule(parsed))
	end,
	StatusParsed = statusParsed,
	noThresholdText = "couldn't work out the backlash",
	refreshOnMaxHealth = true,
	reparseEvents = {
		"PLAYER_LEVEL_UP",
		"PLAYER_EQUIPMENT_CHANGED",
		"CHARACTER_POINTS_CHANGED",
		"PLAYER_TALENT_UPDATE",
		"TRAIT_CONFIG_UPDATED",
		"ACTIVE_TALENT_GROUP_CHANGED",
	},
	reparseOnAura = true,
})

-- For tests (ns is private to the addon).
ns.ShadowWordDeathGuard = { Parse = parseDeath, Threshold = threshold, guard = guard, CRIT_MULT = CRIT_MULT }

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Shadow Word: Death Guard",
	description = "Grays out Shadow Word: Death when its backlash could kill you. Visual only; it can't block the cast.",
	info = "Worst case: it assumes the full backlash (30% of your max health on the current tooltip) lands with no shield to soak it, so it may gray out when you'd actually survive, for example when the target dies or a shield absorbs the hit.",
	-- Settings tree: CLASS > Priest, right after Dark Sacrifice Guard (.toc order). Gated on knowing
	-- the spell (any rank), not on spec.
	isAvailable = guard.IsLearned,
	unavailableNote = "Learned at level 32",
	defaultEnabled = true,
	OnEnable = guard.OnEnable,
	OnDisable = guard.OnDisable,
	GetStatus = guard.GetStatus,
})
