-- PathPack - Gear: the item tooltip lines.
--
-- Hook: TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, ...) when the client
-- has it (WoW Forever 1.60 does: Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua). It runs
-- for every item tooltip built from tooltip data: bags, bank, loot, vendors, the auction house,
-- quest rewards, chat links (ItemRefTooltip) and so on. Clients without it get
-- HookScript("OnTooltipSetItem") on GameTooltip and ItemRefTooltip instead.
--
-- Skipped:
--   - items you're wearing, shown from the character pane: the tooltip was built by
--     SetInventoryItem("player", slot), i.e. its primary info has getterName "GetInventoryItem"
--     with unit "player" and an equipment slot (1-19); fallback: owner named Character<X>Slot;
--   - comparison tooltips (ShoppingTooltip1/2, ItemRefShoppingTooltip1/2): they show equipped
--     items too;
--   - forbidden tooltips, non-gear items, items the client hasn't loaded yet (the tooltip is
--     rebuilt when the data arrives, and the line appears then).
--
-- Lines:
--   PathPack-Gear: +12.4% (Holy · Raid – Renew)
--   +18 Healing vs equipped                          (gray; settings: showWhy)
local _, ns = ...

local Tooltip = {}
ns.Tooltip = Tooltip
Tooltip.method = "none"

ns.lastHoveredLink = nil -- for /ppgear dumpitem without a link

local WHY_R, WHY_G, WHY_B = 0.62, 0.62, 0.62

local function isComparisonTooltip(tooltip)
	local name = tooltip.GetName and tooltip:GetName()
	return type(name) == "string" and name:find("ShoppingTooltip", 1, true) ~= nil
end

local function isEquippedOnPlayer(tooltip)
	local info = tooltip.GetPrimaryTooltipInfo and tooltip:GetPrimaryTooltipInfo()
	if info and info.getterName == "GetInventoryItem" then
		local args = info.getterArgs
		local unit, slot = args and args[1], args and args[2]
		if unit == "player" and type(slot) == "number" and slot >= 1 and slot <= 19 then return true end
	end
	local owner = tooltip.GetOwner and tooltip:GetOwner()
	local ownerName = owner and owner.GetName and owner:GetName()
	return type(ownerName) == "string" and ownerName:find("^Character%a+Slot$") ~= nil
end

local function linkFrom(tooltip, data)
	local link
	if type(data) == "table" then
		if data.guid and C_Item and C_Item.GetItemLinkByGUID then
			local ok, l = pcall(C_Item.GetItemLinkByGUID, data.guid)
			if ok then link = l end
		end
		if not link and type(data.hyperlink) == "string" then link = data.hyperlink end
	end
	if not link and TooltipUtil and TooltipUtil.GetDisplayedItem then
		local ok, _, l = pcall(TooltipUtil.GetDisplayedItem, tooltip)
		if ok then link = l end
	end
	if not link and tooltip.GetItem then
		local ok, _, l = pcall(tooltip.GetItem, tooltip)
		if ok then link = l end
	end
	-- Last resort (tooltip data with only an item id): the base item's link, without any
	-- random-suffix stats.
	if not link and type(data) == "table" and type(data.id) == "number" then
		local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
		local ok, _, l = pcall(getItemInfo, data.id)
		if ok then link = l end
	end
	if type(link) ~= "string" or link == "" then return nil end
	if ns.PathPack and ns.PathPack.IsSecret and ns.PathPack.IsSecret(link) then return nil end
	return link
end

-- Lines are added once per tooltip build: a post call can run more than once for the same build
-- (appended tooltip info), so look for our own line first. No state is stored on Blizzard's
-- tooltip frames (taint); tooltips we've written to are kept in a local weak set.
local MARKER = "PathPack-Gear:"
local LOADING = "loading…"
local touched = setmetatable({}, { __mode = "k" })

-- -> the text of our line on this tooltip, or nil
local function ourLine(tooltip)
	local name = tooltip.GetName and tooltip:GetName()
	if not name then return nil end
	for i = tooltip:NumLines(), 1, -1 do
		local fs = _G[name .. "TextLeft" .. i]
		if fs then
			local ok, text = pcall(fs.GetText, fs)
			if ok and type(text) == "string" then
				local found, hit = pcall(string.find, text, MARKER, 1, true) -- pcall: secret values
				if found and hit then return text end
			end
		end
	end
	return nil
end

local function handle(tooltip, data, viaScript)
	if not tooltip or (tooltip.IsForbidden and tooltip:IsForbidden()) then return end
	local link = linkFrom(tooltip, data)
	if not link then return end
	ns.lastHoveredLink = link
	if not ns.GetSetting("showTooltip") then return end
	if isComparisonTooltip(tooltip) or isEquippedOnPlayer(tooltip) then return end
	if ourLine(tooltip) then return end

	-- Only the game's own lines are read for red requirement text.
	local blizzardLines = tooltip:NumLines()
	if type(data) == "table" and type(data.lines) == "table" and #data.lines > 0 then
		blizzardLines = math.min(blizzardLines, #data.lines)
	end

	local result, cachedStats = ns.Score.Evaluate(link, tooltip, blizzardLines)
	if not result then return end
	local main, why = ns.Score.Format(result, cachedStats)
	tooltip:AddLine(main)
	touched[tooltip] = true
	if why and ns.GetSetting("showWhy") then tooltip:AddLine(why, WHY_R, WHY_G, WHY_B, true) end
	if viaScript then tooltip:Show() end -- the data path calls Show itself after post calls
end

local function install()
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType
		and Enum.TooltipDataType.Item then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
			ns.SafeCall(handle, tooltip, data, false)
		end)
		Tooltip.method = "TooltipDataProcessor.AddTooltipPostCall (Item)"
		return
	end
	local names = {}
	for _, tip in ipairs({ GameTooltip, ItemRefTooltip }) do
		if tip and pcall(tip.HookScript, tip, "OnTooltipSetItem", function(self) ns.SafeCall(handle, self, nil, true) end) then
			names[#names + 1] = tip:GetName()
		end
	end
	if #names > 0 then Tooltip.method = "OnTooltipSetItem (" .. table.concat(names, ", ") .. ")" end
end

install()

ns:On("PLAYER_LOGIN", function()
	ns.Log(("%s %s loaded. Tooltip hook: %s. Item stats API: %s. %s"):format(ns.LOG_SOURCE, ns.FormatVersion(ns.VERSION),
		Tooltip.method, ns.Stats.API_NAME, ns.hasCore and "PathPack core: yes" or tostring(ns.coreNote)))
	if Tooltip.method == "none" then
		ns.Print("this client has no item tooltip hook PathPack - Gear knows; tooltips are off. /ppgear status")
	end
end)

-- Item data arrived: rebuild open tooltips still showing "loading…", so the real line appears
-- without moving the mouse. RebuildFromTooltipInfo re-runs the tooltip's own data request.
ns:OnChanged(function(reason)
	if reason ~= "itemdata" then return end
	for tooltip in pairs(touched) do
		if tooltip:IsShown() and tooltip.RebuildFromTooltipInfo then
			local text = ourLine(tooltip)
			if text and text:find(LOADING, 1, true) then
				ns.SafeCall(tooltip.RebuildFromTooltipInfo, tooltip)
			end
		end
	end
end)
