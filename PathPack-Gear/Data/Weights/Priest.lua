-- PathPack - Gear: Priest presets.
--
-- !!! PLACEHOLDER WEIGHTS !!!
-- These six presets have the right names and a plausible shape (what each play style leans on),
-- but the numbers are NOT researched. 0.3.0 replaces them with values worked out from Forever's
-- formulas (and marks the class source "researched"); the 0.2.0 stat engine adds caps and
-- breakpoints against your current stats. Don't tune these by hand: they're thrown away.
--
-- Format: spec -> preset -> { weights = { stat = value per point }, caps = {}, notes = "" }.
-- Stat names: Data/StatKeys.lua. Units: see Data/Weights/Generic.lua (hit, crit and haste are
-- per RATING POINT, conservative).
--
-- Spell damage notes (0.1.2, from in-game dumps):
--   - Healing items already list 1/3 of their healing as ITEM_MOD_SPELL_DAMAGE_DONE_SHORT, so
--     the DPS presets weight spellDamage only (spellHealing 0: weighting it would count twice).
--   - School damage: Shadow presets weight spellDamageShadow like spellDamage. Holy damage
--     (Smite, Holy Fire) belongs to Holy/Discipline DPS presets, which don't exist yet (0.3.0);
--     healing presets leave every school at 0.
--   - Damage vs one creature type (spellDamageVsHumanoid, ...) counts a quarter, in DPS – Solo
--     only: it's situational.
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
						haste = 0.6, crit = 0.25, stamina = 0.1, mana = 0.03,
					},
					caps = {},
					notes = "PLACEHOLDER. Renew-heavy raid healing: +healing first (Renew scales on it fully, can't crit), then sustained regen.",
				},
				{
					name = "Raid – General heals",
					weights = {
						spellHealing = 1.0, spellPower = 1.0, intellect = 0.6, spirit = 0.6, mp5 = 1.6,
						crit = 0.6, haste = 0.6, stamina = 0.1, mana = 0.03,
					},
					caps = {},
					notes = "PLACEHOLDER. Greater Heal / Flash Heal raid healing: +healing, then mana pool and regen, crit for Inspiration.",
				},
				{
					name = "Group heals",
					weights = {
						spellHealing = 1.0, spellPower = 1.0, intellect = 0.7, spirit = 0.5, mp5 = 1.8,
						crit = 0.5, haste = 0.45, stamina = 0.2, mana = 0.04,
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
						spellDamage = 1.0, spellDamageShadow = 1.0, spellPower = 1.0, spellHealing = 0, stamina = 0.5, spirit = 0.6,
						intellect = 0.4, mp5 = 0.6, hit = 0.6, crit = 0.5, haste = 0.5, armor = 0.01,
						spellDamageVsHumanoid = 0.25, spellDamageVsUndead = 0.25, spellDamageVsDemon = 0.25,
						spellDamageVsBeast = 0.25, spellDamageVsDragonkin = 0.25, spellDamageVsElemental = 0.25,
						spellDamageVsGiant = 0.25, spellDamageVsMechanical = 0.25,
					},
					caps = {},
					notes = "PLACEHOLDER. Questing and open world: damage plus survivability and downtime (spirit, stamina). Damage vs one creature type counts a quarter.",
				},
				{
					name = "DPS – Group",
					weights = {
						spellDamage = 1.0, spellDamageShadow = 1.0, spellPower = 1.0, spellHealing = 0, intellect = 0.4, spirit = 0.4,
						mp5 = 0.8, hit = 0.8, crit = 0.6, haste = 0.6, stamina = 0.2,
					},
					caps = {},
					notes = "PLACEHOLDER. Dungeons: damage first, hit matters more against higher-level mobs.",
				},
				{
					name = "DPS – Raid",
					weights = {
						spellDamage = 1.0, spellDamageShadow = 1.0, spellPower = 1.0, spellHealing = 0, hit = 0.9, crit = 0.6,
						haste = 0.65, intellect = 0.35, spirit = 0.25, mp5 = 0.9, stamina = 0.1,
					},
					caps = {},
					notes = "PLACEHOLDER. Raid bosses: hit up to the cap (0.2.0 applies it), then damage, crit and haste.",
				},
			},
		},
	},
})
