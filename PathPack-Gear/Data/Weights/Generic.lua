-- PathPack - Gear: generic role weights, so every class gets a tooltip now.
--
-- Four roles (healer, caster DPS, physical DPS, tank) with PLACEHOLDER weights, and a spec list
-- for every class that hasn't had its research pass yet. Each spec gets one preset named after
-- its role. Classes with their own file (Data/Weights/Priest.lua, ...) replace these entirely;
-- the remaining classes get researched presets in 0.5.0-0.8.0.
--
-- Units: values are "score per point of the stat as GetItemStats reports it". Hit, crit and
-- haste assume Forever reports them as whole percent (1 = 1%), as Classic does; /ppgear dumpitem
-- shows the raw values to check. Spell power and attack power are the anchors (1.0 / 0.5).
local _, ns = ...
local Presets = ns.Presets
local merge = Presets.Merge

-- PLACEHOLDER: shapes only, not tuned. Real values come from the per-class research passes.
local ROLE = {
	healer = {
		spellHealing = 1.0, spellPower = 1.0, intellect = 0.55, spirit = 0.45, mp5 = 1.6,
		crit = 7.0, haste = 7.0, stamina = 0.1, mana = 0.03,
	},
	caster = {
		spellDamage = 1.0, spellPower = 1.0, intellect = 0.4, spirit = 0.15, mp5 = 0.8,
		hit = 12.0, crit = 9.0, haste = 8.0, stamina = 0.1, spellPenetration = 0.3, mana = 0.02,
	},
	physical = {
		strength = 1.0, agility = 1.0, attackPower = 0.5, stamina = 0.2,
		hit = 14.0, crit = 13.0, haste = 9.0, expertise = 10.0, armorPenetration = 0.2, dps = 7.0,
	},
	tank = {
		stamina = 1.0, armor = 0.06, defense = 1.5, dodge = 12.0, parry = 11.0, block = 7.0, blockValue = 0.4,
		strength = 0.6, agility = 0.6, hit = 6.0, expertise = 6.0, attackPower = 0.1, health = 0.08, dps = 2.0,
	},
}
ns.ROLE_WEIGHTS = ROLE

local ROLE_LABEL = { healer = "Healer", caster = "Caster DPS", physical = "Physical DPS", tank = "Tank" }

local NOTE = "Generic %s weights (placeholder). This class's own presets arrive in its research pass."

local function spec(name, role, overrides)
	return {
		name = name,
		role = role,
		presets = {
			{ name = ROLE_LABEL[role] .. " (generic)", weights = merge(ROLE[role], overrides), caps = {}, notes = NOTE:format(ROLE_LABEL[role]) },
		},
	}
end

local CLASSES = {
	WARRIOR = { spec("Arms / Fury", "physical"), spec("Protection", "tank") },
	PALADIN = { spec("Holy", "healer"), spec("Protection", "tank"), spec("Retribution", "physical") },
	HUNTER  = { spec("All specs", "physical", { rangedAttackPower = 0.5, attackPower = 0.1, strength = 0.1, expertise = 0, dps = 9.0 }) },
	ROGUE   = { spec("All specs", "physical") },
	SHAMAN  = { spec("Elemental", "caster"), spec("Enhancement", "physical", { intellect = 0.2 }), spec("Restoration", "healer") },
	MAGE    = { spec("All specs", "caster") },
	WARLOCK = { spec("All specs", "caster", { stamina = 0.2 }) },
	DRUID   = {
		spec("Balance", "caster"),
		spec("Feral – Cat", "physical", { feralAttackPower = 0.5, dps = 0 }),
		spec("Feral – Bear", "tank", { feralAttackPower = 0.1, dps = 0 }),
		spec("Restoration", "healer"),
	},
	-- PRIEST: Data/Weights/Priest.lua
}

for classFile, specs in pairs(CLASSES) do
	Presets.RegisterClass(classFile, { source = "generic", specs = specs })
end
