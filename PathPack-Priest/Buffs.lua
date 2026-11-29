-- PathPack - Priest: group buff definitions for the core buff engine (PathPack API 2+).
-- The engine (PathPack/Core/Buffs.lua) does everything else: which buffs are known, roster,
-- aura scanning, the buff menu and the timer window. Only buffs you know show up.
--
-- Spell IDs (WoW Forever), checked against the installed addons' Forever data:
--   * ElvUI/Game/Forever/Filters/Filters.lua (aurawatch, PRIEST): Power Word: Fortitude
--     1243 1244 1245 2791 10937 10938, Prayer of Fortitude 21562 21564, Divine Spirit 14752 14818
--     14819 27841, Prayer of Spirit 27681, Shadow Protection 976 10957 10958, Prayer of Shadow
--     Protection 27683.
--   * RXPGuides/DB/forever/spells.lua (Forever trainer list, PRIEST): Inner Fire 588 7128 602 1006
--     10951 10952; Fear Ward 6346 ("fear ward dwarf", level 20); trainer levels used for rankLevels.
-- rankLevels are the Forever trainer levels from RXPGuides (Shadow Protection rank 2 is listed as
-- level 42 there, trained later only to save money). Divine Spirit has no verified level table, so
-- it uses the client's GetSpellLevelLearned if that answers, else always the highest rank.
-- PathPack 0.4.0+ lists each buff under Class > Priest in /pathpack with its own on/off switch
-- ("Include <buff> in the Group Buffs menu and timer grid"); shortName is the label there.
local _, ns = ...
if not ns.ok then return end

local PathPack = ns.PathPack
local REQUIRED_BUFF_API = 2

if (PathPack.API_VERSION or 0) < REQUIRED_BUFF_API or type(PathPack.RegisterBuffs) ~= "function" then
	PathPack:Print(("Group buffs need PathPack API %d or newer (you have %d). Update PathPack to get the buff menu and timers; Dark Sacrifice Guard still works."):format(
		REQUIRED_BUFF_API, PathPack.API_VERSION or 0), ns.MODULE_ID)
	return
end

local RXP_SOURCE = "RXPGuides Forever trainer data"

PathPack:RegisterBuffs(ns.MODULE_ID, {
	{
		id = "fortitude",
		displayName = "Power Word: Fortitude",
		shortName = "Fortitude", -- settings tree label (PathPack 0.4.0+)
		single = { 1243, 1244, 1245, 2791, 10937, 10938 },
		group = { 21562, 21564 }, -- Prayer of Fortitude
		auraNames = { "Power Word: Fortitude", "Prayer of Fortitude" },
		class = "PRIEST",
		rankLevels = { [1243] = 1, [1244] = 12, [1245] = 24, [2791] = 36, [10937] = 48, [10938] = 60 },
		rankLevelsSource = RXP_SOURCE,
	},
	{
		id = "divineSpirit",
		displayName = "Divine Spirit",
		shortName = "Divine Spirit", -- settings tree label (PathPack 0.4.0+)
		single = { 14752, 14818, 14819, 27841 }, -- talent
		group = { 27681 }, -- Prayer of Spirit
		auraNames = { "Divine Spirit", "Prayer of Spirit" },
		class = "PRIEST",
	},
	{
		id = "shadowProtection",
		displayName = "Shadow Protection",
		shortName = "Shadow Protection", -- settings tree label (PathPack 0.4.0+)
		single = { 976, 10957, 10958 },
		group = { 27683 }, -- Prayer of Shadow Protection
		auraNames = { "Shadow Protection", "Prayer of Shadow Protection" },
		class = "PRIEST",
		rankLevels = { [976] = 30, [10957] = 42, [10958] = 56 },
		rankLevelsSource = RXP_SOURCE,
	},
	{
		id = "innerFire",
		displayName = "Inner Fire",
		shortName = "Inner Fire", -- settings tree label (PathPack 0.4.0+)
		single = { 588, 7128, 602, 1006, 10951, 10952 },
		auraNames = { "Inner Fire" },
		selfOnly = true,
		display = "charges", -- the timer cell shows charges left (aura `applications`); time is in the tooltip
		class = "PRIEST",
	},
	{
		id = "fearWard",
		displayName = "Fear Ward",
		shortName = "Fear Ward", -- settings tree label (PathPack 0.4.0+)
		single = { 6346 }, -- Dwarf priests on Forever; only shows if you know it
		auraNames = { "Fear Ward" },
		class = "PRIEST",
	},
})
