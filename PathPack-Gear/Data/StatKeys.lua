-- PathPack - Gear: raw item stat keys -> internal stat names.
--
-- Where the keys come from: C_Item.GetItemStats(itemLink) (falling back to the global
-- GetItemStats) returns { [globalStringName] = value }, e.g. { ITEM_MOD_STAMINA_SHORT = 10 }.
-- The names are GlobalStrings keys, not localized text.
--
-- What this client has (WoW Forever 1.60.1, interface 16001; checked against Blizzard's
-- Forever UI source and the Forever stat tables RXPGuides ships for this client):
--   - Enum.BonusStatIndex has the unified HitRating (31) and CritRating (32) next to the old
--     melee/ranged/spell ratings, plus HasteRating (36), ExpertiseRating (37),
--     SpellHealingDone (41), SpellDamageDone (42), ManaRegeneration (43) and SpellPower (45).
--   - Items seen on Forever use ITEM_MOD_HIT_RATING_SHORT / ITEM_MOD_CRIT_RATING_SHORT (unified),
--     ITEM_MOD_SPELL_HEALING_DONE (healing; no _SHORT), ITEM_MOD_SPELL_DAMAGE_DONE (damage),
--     ITEM_MOD_POWER_REGEN0_SHORT (mp5), RESISTANCE0_NAME (armor) and
--     ITEM_MOD_DAMAGE_PER_SECOND_SHORT (weapon DPS).
--
-- Rules:
--   - Hit and Crit are unified on Forever, so every hit/crit flavor (melee, ranged, spell)
--     maps to `hit` / `crit`. Weapon skill is replaced by Expertise on Forever; any
--     WEAPON_SKILL key still maps to its own `weaponSkill` stat so it shows up, unweighted.
--   - Healing and spell damage stay separate (`spellHealing`, `spellDamage`); a generic
--     ITEM_MOD_SPELL_POWER maps to `spellPower`. Forever's "healing also grants 1/3 as spell
--     damage" is a formula, handled in the presets for now and by the stat engine in 0.2.0.
--   - Values are taken as the API returns them. Units (rating vs %) are verified with
--     /ppgear dumpitem, which logs the raw table next to the tooltip text.
--   - Keys not listed here are kept as `raw:<KEY>` (never dropped) and logged once per session.
--
-- Known caveat to verify in 0.2.0 (from RXPGuides' notes on Classic clients): the API's spell
-- damage value can be 1 lower than the tooltip, and school-specific damage ("Increases damage
-- done by Shadow spells...") may be folded into ITEM_MOD_SPELL_DAMAGE_DONE.
local _, ns = ...

local StatKeys = {}
ns.StatKeys = StatKeys

-- Every ITEM_MOD_<BASE> also maps with the _SHORT suffix.
local MOD = {
	STRENGTH = "strength",
	AGILITY = "agility",
	STAMINA = "stamina",
	INTELLECT = "intellect",
	SPIRIT = "spirit",
	MANA = "mana",
	HEALTH = "health",

	ARMOR = "armor",
	EXTRA_ARMOR = "armor",
	ATTACK_POWER = "attackPower",
	MELEE_ATTACK_POWER = "attackPower",
	RANGED_ATTACK_POWER = "rangedAttackPower",
	FERAL_ATTACK_POWER = "feralAttackPower",

	SPELL_HEALING_DONE = "spellHealing",
	SPELL_DAMAGE_DONE = "spellDamage",
	SPELL_POWER = "spellPower",
	SPELL_PENETRATION = "spellPenetration",

	MANA_REGENERATION = "mp5",
	POWER_REGEN0 = "mp5",
	HEALTH_REGEN = "hp5",
	HEALTH_REGENERATION = "hp5",

	HIT_RATING = "hit",
	HIT_MELEE_RATING = "hit",
	HIT_RANGED_RATING = "hit",
	HIT_SPELL_RATING = "hit",
	CRIT_RATING = "crit",
	CRIT_MELEE_RATING = "crit",
	CRIT_RANGED_RATING = "crit",
	CRIT_SPELL_RATING = "crit",
	HASTE_RATING = "haste",
	HASTE_MELEE_RATING = "haste",
	HASTE_RANGED_RATING = "haste",
	HASTE_SPELL_RATING = "haste",
	EXPERTISE_RATING = "expertise",
	WEAPON_SKILL_RATING = "weaponSkill",
	ARMOR_PENETRATION_RATING = "armorPenetration",

	DEFENSE_SKILL_RATING = "defense",
	DODGE_RATING = "dodge",
	PARRY_RATING = "parry",
	BLOCK_RATING = "block",
	BLOCK_VALUE = "blockValue",
	RESILIENCE_RATING = "resilience",

	MASTERY_RATING = "mastery",
	VERSATILITY = "versatility",
	CR_SPEED = "speed",
	CR_LIFESTEAL = "leech",
	CR_AVOIDANCE = "avoidance",

	DAMAGE_PER_SECOND = "dps",

	FIRE_RESISTANCE = "fireResist",
	FROST_RESISTANCE = "frostResist",
	NATURE_RESISTANCE = "natureResist",
	SHADOW_RESISTANCE = "shadowResist",
	ARCANE_RESISTANCE = "arcaneResist",
	HOLY_RESISTANCE = "holyResist",
}

local MAP = {
	-- Resistances by school index (0 = physical = armor).
	RESISTANCE0_NAME = "armor",
	RESISTANCE1_NAME = "holyResist",
	RESISTANCE2_NAME = "fireResist",
	RESISTANCE3_NAME = "natureResist",
	RESISTANCE4_NAME = "frostResist",
	RESISTANCE5_NAME = "shadowResist",
	RESISTANCE6_NAME = "arcaneResist",
}
for base, stat in pairs(MOD) do
	MAP["ITEM_MOD_" .. base] = stat
	MAP["ITEM_MOD_" .. base .. "_SHORT"] = stat
end
StatKeys.MAP = MAP

-- Keys that are known but not stats: kept out of scoring, never reported as unknown.
local IGNORED = {
	EMPTY_SOCKET_RED = true, EMPTY_SOCKET_YELLOW = true, EMPTY_SOCKET_BLUE = true,
	EMPTY_SOCKET_META = true, EMPTY_SOCKET_PRISMATIC = true, EMPTY_SOCKET_COGWHEEL = true,
	EMPTY_SOCKET_HYDRAULIC = true, EMPTY_SOCKET_ORANGE = true, EMPTY_SOCKET_GREEN = true,
	EMPTY_SOCKET_PURPLE = true, EMPTY_SOCKET_NO_COLOR = true, EMPTY_SOCKET_DOMINATION = true,
}
StatKeys.IGNORED = IGNORED

-- Display names for the "why" line and the debug log.
StatKeys.LABELS = {
	strength = "Strength", agility = "Agility", stamina = "Stamina", intellect = "Intellect", spirit = "Spirit",
	mana = "Mana", health = "Health", armor = "Armor",
	attackPower = "Attack Power", rangedAttackPower = "Ranged Attack Power", feralAttackPower = "Feral Attack Power",
	spellHealing = "Healing", spellDamage = "Spell Damage", spellPower = "Spell Power", spellPenetration = "Spell Penetration",
	mp5 = "Mana per 5", hp5 = "Health per 5",
	hit = "Hit", crit = "Crit", haste = "Haste", expertise = "Expertise", weaponSkill = "Weapon Skill",
	armorPenetration = "Armor Penetration",
	defense = "Defense", dodge = "Dodge", parry = "Parry", block = "Block", blockValue = "Block Value", resilience = "Resilience",
	mastery = "Mastery", versatility = "Versatility", speed = "Speed", leech = "Leech", avoidance = "Avoidance",
	dps = "Weapon DPS",
	fireResist = "Fire Resistance", frostResist = "Frost Resistance", natureResist = "Nature Resistance",
	shadowResist = "Shadow Resistance", arcaneResist = "Arcane Resistance", holyResist = "Holy Resistance",
}

function StatKeys.Label(stat)
	return StatKeys.LABELS[stat] or (tostring(stat):gsub("^raw:", ""))
end

-- Unknown raw keys seen this session (for /ppgear status).
StatKeys.unknownSeen = {}

-- StatKeys.Translate(raw, context) -> stats, unknown
--   stats:   { [internal] = summed value }; unknown raw keys appear as stats["raw:<KEY>"]
--   unknown: array of raw keys this table didn't know (each also logged once per session)
function StatKeys.Translate(raw, context)
	local stats, unknown = {}, {}
	for key, value in pairs(raw) do
		if type(value) == "number" and not IGNORED[key] then
			local stat = MAP[key]
			if not stat then
				stat = "raw:" .. tostring(key)
				unknown[#unknown + 1] = key
				StatKeys.unknownSeen[key] = true
				ns.LogOnce("unknownStat:" .. tostring(key), ("unknown stat key %s = %s on %s (kept as %s, unweighted). Add it to Data/StatKeys.lua."):format(
					tostring(key), tostring(value), tostring(context or "an item"), stat))
			end
			stats[stat] = (stats[stat] or 0) + value
		end
	end
	return stats, unknown
end

-- How a raw key is handled, for /ppgear dumpitem: "-> spellHealing", "ignored", "UNKNOWN".
function StatKeys.Describe(key)
	if IGNORED[key] then return "ignored (socket)" end
	local stat = MAP[key]
	if stat then return "-> " .. stat end
	return "UNKNOWN (kept as raw:" .. tostring(key) .. ")"
end
