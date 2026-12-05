-- PathPack - Gear: generic role weights, so every class gets a tooltip now.
--
-- Four roles (healer, caster DPS, physical DPS, tank) with PLACEHOLDER weights, and a spec list
-- for every class that hasn't had its research pass yet. Each spec gets one preset named after
-- its role. Classes with their own file (Data/Weights/Priest.lua, ...) replace these entirely;
-- the remaining classes get researched presets in 0.5.0-0.8.0.
--
-- Units: values are "score per point of the stat as GetItemStats reports it". Hit, crit, haste,
-- expertise, dodge, parry, block and defense are RATING POINTS on Forever items (0.1.2; see
-- Data/StatKeys.lua), so their weights are per rating point and conservative: one rating point
-- is worth at most one point of the role's main stat (spell damage / healing / strength /
-- stamina) until the 0.2.0 stat engine converts rating to %. Spell power and strength are the
-- anchors (1.0); attack power is 0.5.
-- Weapon DPS (`dps`) is weighted for physical roles only (7 per DPS point, about 14 attack power
-- x 0.5); casters and feral druids leave it at 0.
local _, ns = ...
local Presets = ns.Presets
local merge = Presets.Merge

-- PLACEHOLDER: shapes only, not tuned. Real values come from the per-class research passes.
local ROLE = {
	healer = {
		spellHealing = 1.0, spellPower = 1.0, intellect = 0.55, spirit = 0.45, mp5 = 1.6,
		crit = 0.6, haste = 0.7, stamina = 0.1, mana = 0.03,
	},
	caster = {
		-- School damage (spellDamageFire, ...) is added per class below: only the schools it casts.
		spellDamage = 1.0, spellPower = 1.0, intellect = 0.4, spirit = 0.15, mp5 = 0.8,
		hit = 0.8, crit = 0.7, haste = 0.7, stamina = 0.1, spellPenetration = 0.3, mana = 0.02,
	},
	physical = {
		strength = 1.0, agility = 1.0, attackPower = 0.5, stamina = 0.2,
		hit = 0.9, crit = 0.8, haste = 0.6, expertise = 0.8, armorPenetration = 0.2, dps = 7.0,
	},
	tank = {
		stamina = 1.0, armor = 0.06, defense = 0.8, dodge = 0.8, parry = 0.7, block = 0.5, blockValue = 0.4,
		strength = 0.6, agility = 0.6, hit = 0.3, expertise = 0.3, attackPower = 0.1, health = 0.08, dps = 2.0,
	},
}
ns.ROLE_WEIGHTS = ROLE

-- ASSUMED caps, breakpoints and pressure (0.2.0 stat engine). Caps come from the miss tables in
-- Forever's own stat pane (Data/Ratings.lua): spell miss vs a boss (+3 levels) 17% with 1% that
-- can't be removed -> 16%; melee miss vs a boss 9%. Expertise has no cap yet: whether
-- GetExpertise reports % or expertise points on Forever is unverified (see /ppgear stats).
-- Tank: uncrittable at 440 defense vs a level-63 boss (5% + 0.04% per skill below 440), worth
-- 1.5x until then. All of it is checked in each class's research pass.
local ROLE_SHAPE = {
	healer = {
		pressure = { resource = "mana", level = 0.4 },
	},
	caster = {
		caps = { hit = { cap = 16, unit = "pct", overCapFactor = 0, label = "spell hit cap vs bosses" } },
		pressure = { resource = "mana", level = 0.2 },
	},
	physical = {
		caps = { hit = { cap = 9, unit = "pct", overCapFactor = 0, label = "hit cap vs bosses" } },
	},
	tank = {
		caps = { hit = { cap = 9, unit = "pct", overCapFactor = 0.3, label = "hit cap vs bosses" } },
		breakpoints = { { stat = "defense", at = 440, unit = "skill", bonusBelow = 0.5, label = "uncrittable defense (440)" } },
	},
}

-- A fresh copy of a role's shape (presets get their own tables: Normalize writes defaults in).
local function shapeOf(role)
	local src = ROLE_SHAPE[role] or {}
	local out = {}
	if src.caps then
		out.caps = {}
		for stat, c in pairs(src.caps) do out.caps[stat] = merge(c) end
	end
	if src.breakpoints then
		out.breakpoints = {}
		for i, bp in ipairs(src.breakpoints) do out.breakpoints[i] = merge(bp) end
	end
	if src.pressure then out.pressure = merge(src.pressure) end
	return out
end

local ROLE_LABEL = { healer = "Healer", caster = "Caster DPS", physical = "Physical DPS", tank = "Tank" }

local NOTE = "Generic %s weights (placeholder). This class's own presets arrive in its research pass."

local function spec(name, role, overrides, flavor)
	local shape = shapeOf(role)
	return {
		name = name,
		role = role,
		presets = {
			{ name = ROLE_LABEL[role] .. " (generic)", weights = merge(ROLE[role], overrides), caps = shape.caps,
				breakpoints = shape.breakpoints, pressure = shape.pressure, flavor = flavor, notes = NOTE:format(ROLE_LABEL[role]) },
		},
	}
end

local CLASSES = {
	WARRIOR = { spec("Arms / Fury", "physical"), spec("Protection", "tank") },
	PALADIN = { spec("Holy", "healer"), spec("Protection", "tank"), spec("Retribution", "physical") },
	HUNTER  = { spec("All specs", "physical", { rangedAttackPower = 0.5, attackPower = 0.1, strength = 0.1, expertise = 0, dps = 9.0 }, "ranged") },
	ROGUE   = { spec("All specs", "physical") },
	SHAMAN  = { spec("Elemental", "caster", { spellDamageNature = 1.0, spellDamageFire = 0.5, spellDamageFrost = 0.3 }),
		spec("Enhancement", "physical", { intellect = 0.2 }), spec("Restoration", "healer") },
	-- "All specs" can't know the mage's school: each counts half until spec detection (0.4.0).
	MAGE    = { spec("All specs", "caster", { spellDamageFire = 0.5, spellDamageFrost = 0.5, spellDamageArcane = 0.5 }) },
	WARLOCK = { spec("All specs", "caster", { stamina = 0.2, spellDamageShadow = 1.0, spellDamageFire = 0.5 }) },
	DRUID   = {
		spec("Balance", "caster", { spellDamageNature = 1.0, spellDamageArcane = 1.0 }),
		spec("Feral – Cat", "physical", { feralAttackPower = 0.5, dps = 0 }),
		spec("Feral – Bear", "tank", { feralAttackPower = 0.1, dps = 0 }),
		spec("Restoration", "healer"),
	},
	-- PRIEST: Data/Weights/Priest.lua
}

for classFile, specs in pairs(CLASSES) do
	Presets.RegisterClass(classFile, { source = "generic", specs = specs })
end
