-- PathPack - Gear: combat rating ids and the ESTIMATED fallback conversions.
--
-- The stat engine (Core/Player.lua) reads rating -> % LIVE from the client:
--   conversion = GetCombatRatingBonus(CR_x) / GetCombatRating(CR_x)
-- whenever the player has some of that rating. This file is only used when they have none
-- (nothing to divide by) or the client lacks the API. Every value here is marked "estimated" in
-- /ppgear stats and dumpitem, and should be replaced by what the live read logs once players
-- have the rating.
--
-- CR ids: WoW Forever's own stat pane (Blizzard_UIPanels_Game/Camelot/PaperDollFrame.lua,
-- interface 16001) defines them; the client's globals win when present. There is no unified
-- CR_HIT/CR_CRIT: the unified Hit/Crit item rating feeds the melee, ranged and spell ratings,
-- and the pane reads each flavor separately (CR_HIT_MELEE + GetHitModifier, CR_HIT_SPELL +
-- GetSpellHitModifier, ...).
local _, ns = ...

local Ratings = {}
ns.Ratings = Ratings

local function cr(name, default)
	local v = _G[name]
	return type(v) == "number" and v or default
end

Ratings.CR = {
	DEFENSE = cr("CR_DEFENSE_SKILL", 2),
	DODGE = cr("CR_DODGE", 3),
	PARRY = cr("CR_PARRY", 4),
	BLOCK = cr("CR_BLOCK", 5),
	HIT_MELEE = cr("CR_HIT_MELEE", 6),
	HIT_RANGED = cr("CR_HIT_RANGED", 7),
	HIT_SPELL = cr("CR_HIT_SPELL", 8),
	CRIT_MELEE = cr("CR_CRIT_MELEE", 9),
	CRIT_RANGED = cr("CR_CRIT_RANGED", 10),
	CRIT_SPELL = cr("CR_CRIT_SPELL", 11),
	HASTE_MELEE = cr("CR_HASTE_MELEE", 18),
	HASTE_RANGED = cr("CR_HASTE_RANGED", 19),
	HASTE_SPELL = cr("CR_HASTE_SPELL", 20),
	EXPERTISE = cr("CR_EXPERTISE", 24),
	ARMOR_PENETRATION = cr("CR_ARMOR_PENETRATION", 25),
}

-- Internal item stat (Data/StatKeys.lua) -> the rating it adds to, per flavor.
-- "flavor" is the preset's rating flavor: spell (casters, healers), melee, ranged (hunters).
Ratings.FOR_STAT = {
	hit = { melee = "HIT_MELEE", ranged = "HIT_RANGED", spell = "HIT_SPELL" },
	crit = { melee = "CRIT_MELEE", ranged = "CRIT_RANGED", spell = "CRIT_SPELL" },
	haste = { melee = "HASTE_MELEE", ranged = "HASTE_RANGED", spell = "HASTE_SPELL" },
	expertise = { all = "EXPERTISE" },
	defense = { all = "DEFENSE" },
	dodge = { all = "DODGE" },
	parry = { all = "PARRY" },
	block = { all = "BLOCK" },
	armorPenetration = { all = "ARMOR_PENETRATION" },
}

-- What one unit of the converted value is called (for the why line and dumps).
Ratings.UNIT = {
	HIT_MELEE = "%", HIT_RANGED = "%", HIT_SPELL = "%",
	CRIT_MELEE = "%", CRIT_RANGED = "%", CRIT_SPELL = "%",
	HASTE_MELEE = "%", HASTE_RANGED = "%", HASTE_SPELL = "%",
	DODGE = "%", PARRY = "%", BLOCK = "%",
	EXPERTISE = " expertise", DEFENSE = " defense", ARMOR_PENETRATION = " armor pen",
}

-- ESTIMATED: rating points per 1 unit (1% or 1 skill point) at level 60, from the TBC-era rating
-- formula (a Classic+ client with ratings most likely uses its curve). Not verified on Forever.
Ratings.FALLBACK_AT_60 = {
	HIT_MELEE = 10, HIT_RANGED = 10, HIT_SPELL = 8,
	CRIT_MELEE = 14, CRIT_RANGED = 14, CRIT_SPELL = 14,
	HASTE_MELEE = 10, HASTE_RANGED = 10, HASTE_SPELL = 10,
	EXPERTISE = 2.5, DEFENSE = 1.5, DODGE = 12, PARRY = 15, BLOCK = 5,
	ARMOR_PENETRATION = 4.69,
}

-- ESTIMATED level scaling (TBC formula): levels 10-60 scale by (level - 8) / 52, below 10 the
-- level-10 value. Forever's cap is 60, so nothing above.
function Ratings.FallbackPerUnit(key, level)
	local at60 = Ratings.FALLBACK_AT_60[key]
	if not at60 then return nil end
	level = math.max(10, math.min(60, level or 60))
	return at60 * (level - 8) / 52
end

-- ESTIMATED Intellect per 1% spell crit and Agility per 1% melee/ranged crit at level 60
-- (Classic-era values). Used only when GetSpellCritChanceFromStat / GetCritChanceFromStat
-- are missing or return nothing.
Ratings.INT_PER_SPELL_CRIT = {
	PRIEST = 59.5, MAGE = 59.5, WARLOCK = 60.6, DRUID = 60, SHAMAN = 59.5, PALADIN = 54,
	HUNTER = 60, -- hunters' spell crit from int is rarely relevant
}
Ratings.AGI_PER_CRIT = {
	ROGUE = 29, HUNTER = 53, WARRIOR = 20, DRUID = 20, PALADIN = 20, SHAMAN = 20,
	PRIEST = 20, MAGE = 20, WARLOCK = 20,
}

-- ESTIMATED mana regen from Spirit, mana per 5 s per point while not casting (Classic: priests
-- and mages 13 + Spirit/4 per 2 s tick, the other mana classes Spirit/5).
Ratings.SPIRIT_MP5 = {
	PRIEST = 0.625, MAGE = 0.625, DRUID = 0.5, SHAMAN = 0.5, PALADIN = 0.5, HUNTER = 0.5, WARLOCK = 0.5,
}

-- Mana per Intellect above the first 20 (the Forever pane's MANA_PER_INTELLECT / INTELLECT_BREAK).
Ratings.MANA_PER_INT = type(_G.MANA_PER_INTELLECT) == "number" and _G.MANA_PER_INTELLECT > 0 and _G.MANA_PER_INTELLECT or 15
Ratings.MANA_PER_INT_SOURCE = (type(_G.MANA_PER_INTELLECT) == "number" and _G.MANA_PER_INTELLECT > 0) and "MANA_PER_INTELLECT (client)" or "estimated (15)"

-- Spell/melee miss chance by target level offset (0..3), from the Forever stat pane's hit
-- tooltip (CharacterHitFrame_OnEnter). The hit caps in Data/Weights are derived from these and
-- are ASSUMED until the 0.3.0 research pass confirms them in-game.
Ratings.SPELL_MISS = { [0] = 4.0, [1] = 5.0, [2] = 6.0, [3] = 17.0 }
Ratings.MELEE_MISS = { [0] = 5.0, [1] = 5.2, [2] = 5.4, [3] = 9.0 }
