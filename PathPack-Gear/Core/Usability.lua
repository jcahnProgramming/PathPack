-- PathPack - Gear: can the player use this item?
--
-- Usability.Check(info [, tooltip, blizzardLines]) -> nil when usable, otherwise
--   { kind = "level", level = N }          -- usable later: "Usable at level N"
--   { kind = "cantuse", reason = text }    -- class can't, or the game says no
--
-- Checks, in order:
--   1. Data/Proficiency.lua: an armor or weapon type the class can never equip.
--   2. Required level above the player's.
--   3. The tooltip itself (when given): the game colors every unmet requirement red (class or
--      race restriction, untrained armor/weapon skill, profession, reputation). Only the first
--      `blizzardLines` lines are read, so lines other addons appended are ignored; the
--      required-level line (handled by 2) and a red durability line (broken, still usable) are
--      skipped.
local _, ns = ...

local Usability = {}
ns.Usability = Usability

-- Turns a GlobalStrings format ("Requires Level %d") into a Lua pattern.
local function formatToPattern(fmt)
	if type(fmt) ~= "string" then return nil end
	local p = fmt:gsub("%%%d%$([ds])", "%%%1")              -- "%1$d" -> "%d"
	p = p:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")         -- escape magic characters (not %)
	p = p:gsub("%%d", "%%d+"):gsub("%%s", ".+")              -- "%d" -> "%d+", "%s" -> ".+"
	return "^" .. p .. "$"
end

local LEVEL_PATTERN = formatToPattern(ITEM_MIN_LEVEL) or "^Requires Level %d+$"
local DURABILITY_PATTERN = formatToPattern(DURABILITY_TEMPLATE) or "^Durability %d+ / %d+$"

local function isRed(fs)
	if not fs or not fs:IsShown() then return false end
	local r, g, b = fs:GetTextColor()
	return r and r > 0.9 and g < 0.25 and b < 0.25
end

local function lineText(fs)
	local ok, text = pcall(fs.GetText, fs)
	if not ok or type(text) ~= "string" then return nil end
	if ns.PathPack and ns.PathPack.IsSecret and ns.PathPack.IsSecret(text) then return nil end
	return text
end

-- The first red requirement line in the tooltip's own (Blizzard) lines, or nil.
local function redRequirement(tooltip, blizzardLines)
	local name = tooltip and tooltip.GetName and tooltip:GetName()
	if not name then return nil end
	local count = math.min(blizzardLines or tooltip:NumLines(), tooltip:NumLines())
	for i = 2, count do -- line 1 is the item name
		for _, side in ipairs({ "TextLeft", "TextRight" }) do
			local fs = _G[name .. side .. i]
			if isRed(fs) then
				local text = lineText(fs)
				if text and text ~= "" and not text:find(LEVEL_PATTERN) and not text:find(DURABILITY_PATTERN) then
					return text
				end
			end
		end
	end
	return nil
end

function Usability.Check(info, tooltip, blizzardLines)
	local classFile = ns.PlayerClass()
	if not ns.Proficiency.CanEverUse(classFile, info.classID, info.subclassID) then
		return { kind = "cantuse", reason = "your class can't equip this type" }
	end
	local level = UnitLevel("player") or 0
	if type(info.minLevel) == "number" and info.minLevel > level then
		return { kind = "level", level = info.minLevel }
	end
	if tooltip then
		local red = redRequirement(tooltip, blizzardLines)
		if red then return { kind = "cantuse", reason = red } end
	end
	return nil
end
