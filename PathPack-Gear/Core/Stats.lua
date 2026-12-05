-- PathPack - Gear: item info and stats, cached per item link.
--
-- Stats.Get(link) -> info | nil (nil while the client hasn't loaded the item yet; the tooltip
-- refreshes itself when it has, and the next call succeeds). info:
--   { link, itemID, equipLoc, classID, subclassID, minLevel,
--     stats = { [internal stat] = value },   -- Data/StatKeys.lua
--     raw = { [raw key] = value },           -- exactly what GetItemStats returned
--     unknown = { raw keys StatKeys didn't know } }
-- Item data doesn't change during a session, so entries are never invalidated.
local _, ns = ...

local Stats = {}
ns.Stats = Stats

local getItemStats = (C_Item and C_Item.GetItemStats) or GetItemStats
local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local getItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

Stats.API_NAME = (C_Item and C_Item.GetItemStats) and "C_Item.GetItemStats"
	or (GetItemStats and "GetItemStats") or "none"

local cache = {}
local cacheCount = 0

local function safe(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, a, b, c, d, e, f, g, h, i, j, k, l, m = pcall(fn, ...)
	if not ok then return nil end
	return a, b, c, d, e, f, g, h, i, j, k, l, m
end

-- Raw stat table straight from the API (a fresh copy), or nil.
function Stats.Raw(link)
	local raw = safe(getItemStats, link)
	if type(raw) ~= "table" then return nil end
	local copy = {}
	for k, v in pairs(raw) do copy[k] = v end
	return copy
end

-- Basic item facts. Instant ones work for uncached items; minLevel needs GetItemInfo.
function Stats.Info(link)
	local itemID, _, _, equipLoc, _, classID, subclassID = safe(getItemInfoInstant, link)
	if not itemID then return nil end
	local name, _, _, _, minLevel = safe(getItemInfo, link)
	return {
		link = link, itemID = itemID, equipLoc = equipLoc, classID = classID, subclassID = subclassID,
		minLevel = minLevel, loaded = name ~= nil,
	}
end

function Stats.Get(link)
	if type(link) ~= "string" or link == "" then return nil end
	local hit = cache[link]
	if hit then return hit end
	local info = Stats.Info(link)
	if not (info and info.loaded) then return nil end
	-- A loaded item with no stats can come back as nil rather than an empty table.
	local raw = Stats.Raw(link) or {}
	info.raw = raw
	info.stats, info.unknown = ns.StatKeys.Translate(raw, link)
	cache[link] = info
	cacheCount = cacheCount + 1
	return info
end

function Stats.CacheCount()
	return cacheCount
end
