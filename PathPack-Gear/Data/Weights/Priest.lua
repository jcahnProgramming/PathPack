-- PathPack - Gear: Priest presets.
--
-- !!! PLACEHOLDER WEIGHTS !!!
-- These six presets have the right names and a plausible shape (what each play style leans on),
-- but the numbers are NOT researched. 0.3.0 replaces them with values worked out from Forever's
-- formulas (and marks the class source "researched"); the 0.2.0 stat engine adds caps and
-- breakpoints against your current stats. Don't tune these by hand: they're thrown away.
--
-- Format: spec -> preset -> { weights = { stat = value per point }, caps = {}, notes = "" }.
-- Stat names: Data/StatKeys.lua. Units: see Data/Weights/Generic.lua.
--
-- Discipline isn't listed yet: until spec auto-detect (0.4.0) the Holy presets cover every
-- healing priest. 0.3.0 decides whether Discipline needs presets of its own.
local _, ns = ...

ns.Presets.RegisterClass("PRIEST", {
	source = "placeholder",
	specs = {
		{
			name = "Holy",
			role = "healer",
			presets = {
				{
					name = "Raid – Renew",
					weights = {
						spellHealing = 1.0, spellPower = 1.0, mp5 = 1.4, spirit = 0.5, intellect = 0.5,
						haste = 6.0, crit = 3.0, stamina = 0.1, mana = 0.03,
					},
					caps = {},
					notes = "PLACEHOLDER. Renew-heavy raid healing: +healing first (Renew scales on it fully, can't crit), then sustained regen.",
				},
				{
					name = "Raid – General heals",
					weights = {
						spellHealing = 1.0, spellPower = 1.0, intellect = 0.6, spirit = 0.6, mp5 = 1.6,
						crit = 7.0, haste = 7.0, stamina = 0.1, mana = 0.03,
					},
					caps = {},
					notes = "PLACEHOLDER. Greater Heal / Flash Heal raid healing: +healing, then mana pool and regen, crit for Inspiration.",
				},
				{
					name = "Group heals",
					weights = {
						spellHealing = 1.0, spellPower = 1.0, intellect = 0.7, spirit = 0.5, mp5 = 1.8,
						crit = 6.0, haste = 5.0, stamina = 0.2, mana = 0.04,
					},
					caps = {},
					notes = "PLACEHOLDER. 5-player dungeons: longer fights per mana bar, so regen and pool weigh more; a bit of stamina.",
				},
			},
		},
		{
			name = "Shadow",
			role = "caster",
			presets = {
				{
					name = "DPS – Solo",
					weights = {
						spellDamage = 1.0, spellPower = 1.0, spellHealing = 0.33, stamina = 0.5, spirit = 0.6,
						intellect = 0.4, mp5 = 0.6, hit = 8.0, crit = 6.0, haste = 6.0, armor = 0.01,
					},
					caps = {},
					notes = "PLACEHOLDER. Questing and open world: damage plus survivability and downtime (spirit, stamina). spellHealing 0.33 = Forever's healing-gives-1/3-damage (verify).",
				},
				{
					name = "DPS – Group",
					weights = {
						spellDamage = 1.0, spellPower = 1.0, spellHealing = 0.33, intellect = 0.4, spirit = 0.4,
						mp5 = 0.8, hit = 11.0, crit = 7.0, haste = 7.0, stamina = 0.2,
					},
					caps = {},
					notes = "PLACEHOLDER. Dungeons: damage first, hit matters more against higher-level mobs.",
				},
				{
					name = "DPS – Raid",
					weights = {
						spellDamage = 1.0, spellPower = 1.0, spellHealing = 0.33, hit = 14.0, crit = 7.0,
						haste = 8.0, intellect = 0.35, spirit = 0.25, mp5 = 0.9, stamina = 0.1,
					},
					caps = {},
					notes = "PLACEHOLDER. Raid bosses: hit up to the cap (0.2.0 applies it), then damage, crit and haste.",
				},
			},
		},
	},
})
