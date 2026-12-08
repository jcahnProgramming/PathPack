-- PathPack - Gear: item info and stats, cached per item link.
--
-- Stats.Get(link) -> info, state
--   info:  { link, itemID, equipLoc, classID, subclassID, minLevel,
--            stats = { [internal stat] = value },   -- Data/StatKeys.lua
--            raw = { [raw key] = value },           -- what GetItemStats returned
--            unknown = { raw keys StatKeys didn't know },
--            readVia = "link" | "itemString" | "itemID" | "none (no stats)" }
--   state: "ready" | "loading" (info is nil: data not here yet, a load was requested and
--          ns:NotifyChanged("itemdata") fires when it arrives) | "invalid" (not an item link)
--
-- "Couldn't read" is never "no stats" (0.1.0 bug: an empty read was cached as an item with no
-- stats, so equipped items scored 0). A read only counts when:
--   - GetItemInfo has the item (name), and
--   - GetItemStats returns at least one key, trying the full link, then the bare item string,
--     then "item:<id>" (logged when a fallback was needed); or
--   - GetItemInfo has the item and GetItemStats has returned nothing for EMPTY_GRACE seconds
--     in a row: then it really has no stats (a shirt, a plain tabard). This is time-based on
--     purpose: Item:ContinueOnItemLoad (ItemEventListener) only asks the server and waits for a
--     load event, which never comes for an item the client already has, so 0.1.1 could leave a
--     stat-less item "loading" (the shirt in slot 4).
--   - Items the client doesn't have yet (no name): GetItemInfo requests them, and
--     GET_ITEM_INFO_RECEIVED (or LOAD_TIMEOUT) triggers a refresh.
-- Items with stats are cached for the session (item data doesn't change); "no stats" results
-- aren't, so stats that arrive late are still picked up.
local _, ns = ...

local Stats = {}
ns.Stats = Stats

local getItemStats = (C_Item and C_Item.GetItemStats) or GetItemStats
local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
local getItemInfoInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant

Stats.API_NAME = (C_Item and C_Item.GetItemStats) and "C_Item.GetItemStats"
	or (GetItemStats and "GetItemStats") or "none"

local EMPTY_GRACE = 0.5  -- seconds of empty reads of a loaded item before "no stats" is trusted
local LOAD_TIMEOUT = 3   -- refresh even if GET_ITEM_INFO_RECEIVED never comes

local cache = {}       -- [link] = info
local cacheCount = 0
local requested = {}   -- [link] = true while waiting for the client to load the item
local emptySince = {}  -- [link] = GetTime() of the first empty read of a loaded item
local byItemID = {}    -- [itemID] = { [link] = true }, for GET_ITEM_INFO_RECEIVED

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

local function nonEmpty(t)
	return type(t) == "table" and next(t) ~= nil
end

-- Reads stats with the link fallbacks. -> raw, via | nil
function Stats.ReadRaw(link)
	local raw = Stats.Raw(link)
	if nonEmpty(raw) then return raw, "link" end
	local itemString = link:match("item:[%-%d:]+")
	if itemString and itemString ~= link then
		raw = Stats.Raw(itemString)
		if nonEmpty(raw) then return raw, "itemString" end
	end
	local id = itemString and itemString:match("^item:(%d+)")
	if id and ("item:" .. id) ~= itemString then
		raw = Stats.Raw("item:" .. id)
		if nonEmpty(raw) then return raw, "itemID" end
	end
	return nil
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

---------------------------------------------------------------------------
-- Loading
---------------------------------------------------------------------------
local function arrived(link)
	if not requested[link] then return end
	requested[link] = nil
	ns:NotifyChanged("itemdata")
end

local function requestLoad(link, itemID)
	if requested[link] then return end
	requested[link] = true
	if itemID then
		byItemID[itemID] = byItemID[itemID] or {}
		byItemID[itemID][link] = true
	end
	safe(getItemInfo, link) -- asks the client for the item
	C_Timer.After(LOAD_TIMEOUT, function() arrived(link) end)
end

ns:On("GET_ITEM_INFO_RECEIVED", function(_, itemID)
	local links = itemID and byItemID[itemID]
	if not links then return end
	byItemID[itemID] = nil
	for link in pairs(links) do arrived(link) end
end)

---------------------------------------------------------------------------
-- Get
---------------------------------------------------------------------------
function Stats.Get(link)
	if type(link) ~= "string" or link == "" then return nil, "invalid" end
	local hit = cache[link]
	if hit then return hit, "ready" end
	local info = Stats.Info(link)
	if not info then return nil, "invalid" end

	if not info.loaded then
		requestLoad(link, info.itemID)
		return nil, "loading"
	end
	local raw, via = Stats.ReadRaw(link)
	if not raw then
		local now = GetTime()
		if not emptySince[link] then
			emptySince[link] = now
			C_Timer.After(EMPTY_GRACE + 0.05, function() ns:NotifyChanged("itemdata") end)
			return nil, "loading"
		end
		if now - emptySince[link] < EMPTY_GRACE then return nil, "loading" end
		ns.LogOnce("nostats:" .. link, ("%s: %s returned no stats after the item loaded; scored as an item with no stats"):format(
			link:match("item:[%-%d:]+") or link, Stats.API_NAME))
		-- Not cached: read again next time, so stats that turn up late are never missed.
		info.raw, info.readVia = {}, "none (no stats)"
		info.stats, info.unknown = {}, {}
		return info, "ready"
	end
	emptySince[link] = nil
	if via ~= "link" then
		ns.LogOnce("via:" .. link, ("%s: no stats from the full link; read them from the %s instead"):format(
			link:match("item:[%-%d:]+") or link, via == "itemID" and "bare item id (random-suffix stats lost)" or "item string"))
	end

	info.raw, info.readVia = raw, via
	info.stats, info.unknown = ns.StatKeys.Translate(raw, link)
	cache[link] = info
	cacheCount = cacheCount + 1
	return info, "ready"
end

function Stats.CacheCount()
	return cacheCount
end

function Stats.LoadingCount()
	local n = 0
	for _ in pairs(requested) do n = n + 1 end
	local now = GetTime()
	for _, since in pairs(emptySince) do
		if now - since < EMPTY_GRACE then n = n + 1 end
	end
	return n
end
