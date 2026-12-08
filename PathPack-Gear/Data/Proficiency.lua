-- PathPack - Gear: which armor and weapon types each class can ever equip.
--
-- Baseline: Classic 1.x class proficiencies (to verify on Forever). This is the "never usable"
-- check; skills not trained yet (e.g. Mail before level 40) are caught on the tooltip itself,
-- where the game colors the unusable line red (Core/Usability.lua). A subclass missing from
-- the tables below is allowed, so a Forever-only item type is never wrongly blocked.
--
-- Item class 4 (armor) subclasses: 0 Misc, 1 Cloth, 2 Leather, 3 Mail, 4 Plate, 6 Shield,
-- 7 Libram, 8 Idol, 9 Totem, 10 Sigil, 11 Relic.
-- Item class 2 (weapon) subclasses: 0 1H Axe, 1 2H Axe, 2 Bow, 3 Gun, 4 1H Mace, 5 2H Mace,
-- 6 Polearm, 7 1H Sword, 8 2H Sword, 10 Staff, 13 Fist, 14 Misc, 15 Dagger, 16 Thrown,
-- 18 Crossbow, 19 Wand, 20 Fishing Pole.
local _, ns = ...

local ARMOR, WEAPON = 4, 2

-- Subclasses every class handles the same way (listed so they're never "unknown").
local KNOWN_ARMOR = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [6] = true, [7] = true, [8] = true, [9] = true }
local KNOWN_WEAPON = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [5] = true, [6] = true, [7] = true, [8] = true,
	[10] = true, [13] = true, [14] = true, [15] = true, [16] = true, [18] = true, [19] = true, [20] = true }

local function set(list)
	local t = {}
	for _, v in ipairs(list) do t[v] = true end
	return t
end

local CLASSES = {
	WARRIOR = { armor = set { 0, 1, 2, 3, 4, 6 }, weapon = set { 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 13, 14, 15, 16, 18, 20 } },
	PALADIN = { armor = set { 0, 1, 2, 3, 4, 6, 7 }, weapon = set { 0, 1, 4, 5, 6, 7, 8, 14, 20 } },
	HUNTER  = { armor = set { 0, 1, 2, 3 }, weapon = set { 0, 1, 2, 3, 6, 7, 8, 10, 13, 14, 15, 16, 18, 20 } },
	ROGUE   = { armor = set { 0, 1, 2 }, weapon = set { 2, 3, 4, 7, 13, 14, 15, 16, 18, 20 } },
	PRIEST  = { armor = set { 0, 1 }, weapon = set { 4, 10, 14, 15, 19, 20 } },
	SHAMAN  = { armor = set { 0, 1, 2, 3, 6, 9 }, weapon = set { 0, 1, 4, 5, 10, 13, 14, 15, 20 } },
	MAGE    = { armor = set { 0, 1 }, weapon = set { 7, 10, 14, 15, 19, 20 } },
	WARLOCK = { armor = set { 0, 1 }, weapon = set { 7, 10, 14, 15, 19, 20 } },
	DRUID   = { armor = set { 0, 1, 2, 8 }, weapon = set { 4, 5, 10, 13, 14, 15, 20 } },
}

local Proficiency = {}
ns.Proficiency = Proficiency

-- Proficiency.CanEverUse(classFile, itemClassID, subclassID) -> true | false
function Proficiency.CanEverUse(classFile, classID, subclassID)
	local class = CLASSES[classFile]
	if not class or subclassID == nil then return true end
	if classID == ARMOR then
		if not KNOWN_ARMOR[subclassID] then return true end
		return class.armor[subclassID] == true
	elseif classID == WEAPON then
		if not KNOWN_WEAPON[subclassID] then return true end
		return class.weapon[subclassID] == true
	end
	return true
end
