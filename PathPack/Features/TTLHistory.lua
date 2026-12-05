-- PathPack General: TTL History recorder (0.5.0). Part of Time To Level: it runs while Time To
-- Level is enabled and its "Track level history" switch is on (default on, saved per character).
-- The window is Features/TTLHistoryWindow.lua.
--
-- PathPackCharDB.ttlHistory = { version = 2, records = { oldest ... newest } }, one record per level:
--   level, xpToLevel (UnitXPMax at that level)
--   startPlayed, endPlayed (played seconds; endPlayed is nil while the level is live)
--   startWall, endWall (time())
--   partial = true: recording started mid-level ("started mid-level"); startXP is the XP the level
--     already had then. levelStartKnown = true when startPlayed is the level's real start (from the
--     server's levelTime), so played time and XP/h still cover the whole level.
--   gap = true: closed without seeing the level-up (the level changed while not recording)
--   totals = { quests, kills, exploration, other }, restedBonus (part of kill XP)
--   quests = { count, biggest = { name, xp }, list = { { n = name, x = xp, t = played, id }, ... } }
--     (the list is capped at 200 per level)
--   kills = { count, zones = { [zone] = xp } }
--   buckets = { [minute offset from startPlayed] = { quests, kills, exploration, other, rested } }
--     sparse, per played minute. Records older than the last 10 are compacted: buckets are replaced
--     by 45 pre-binned bars (bars, barSpan).
--   runs (finished grinding runs), run (the current one), sessions (detected when the level closes)
--   curXP, lastClaim: bookkeeping
--   time (version 2): played-time attribution, see "Time attribution" below. Records saved before
--     version 2 have no `time`.
--   timeEst, estimated = true: time attribution estimated from buckets / bars for a level (or the start
--     of one) recorded without time data; see "Backfill" below. The window shows "—" for the time
--     breakdown only of a record with neither `time` nor any XP timeline.
-- At most 70 records are kept (oldest dropped first).
--
-- Version 2 (unreleased) adds record.time. The migration bumps the version; records closed before it
-- keep no time data, and the live record starts attributing time from the moment tracking resumes
-- (time.from), so the time before that counts as "not attributed". Once closed, both get an estimated
-- breakdown from their XP timeline (record.timeEst), computed lazily; no version bump is needed.
--
-- Time attribution (version 2): how the level's PLAYED time is split by XP type
--   The played time between two consecutive XP events (a gap) goes to the type of the event that ends
--   it: a kill ends a gap as Kills, a quest turn-in as Quests, a discovery as Exploration, and an XP
--   gain nothing else claimed (settled into Other) as Other.
--   Dead time instead of that type:
--     * the whole gap, when it lasts at least the dead-time threshold (default 3 minutes, 1-15, set in
--       Settings > Time To Level, saved account-wide);
--     * the part of a shorter gap spent flagged AFK (PLAYER_FLAGS_CHANGED / UnitIsAFK);
--     * the time from the last XP event to logging out (PLAYER_LOGOUT, or Time To Level / tracking
--       being switched off). A /reload looks like a logout, so when tracking resumes within 60 real
--       seconds the gap simply continues instead.
--   Gaps are stored by type and by length in whole minutes (time.bins[type][minutes + 1] = seconds,
--   16+ minutes in one bin; time.afkBins the same for the AFK part), so a new threshold applies to the
--   whole history at once. time.logout = seconds counted as dead at logout. time.cur = played time of
--   the last XP event (the open gap's start; nil while logged out). The gap still open at a level-up is
--   kept as time.pending and goes to the type of the new level's first XP event (within 30 played
--   seconds; otherwise Other). The live level's open gap counts as Dead time once it's longer than the
--   threshold; before that it isn't attributed yet. Time before tracking started (a partial record, or
--   one migrated from version 1) is "not attributed".
--
-- Attribution (locale-safe: Blizzard's global format strings are turned into patterns)
--   Kills:       CHAT_MSG_COMBAT_XP_GAIN with a COMBATLOG_XPGAIN_* format that names a mob. XP and the
--                rested bonus come from the message; the zone from GetRealZoneText() / C_Map.
--   Quests:      QUEST_TURNED_IN (questID, xpReward). The title from C_QuestLog.GetTitleForQuestID, or
--                the title shown at QUEST_COMPLETE. Unnamed XP chat lines ("You gain 1450 experience.")
--                are never counted on their own, so a quest reward isn't counted twice; one only fills
--                in a turn-in whose xpReward was 0 or unreadable, within 3 seconds.
--   Exploration: CHAT_MSG_SYSTEM matching ERR_ZONE_EXPLORED_XP.
--   Other:       the real XP gained in the level (UnitXP - startXP, or xpToLevel - startXP once the
--                level closes) minus everything attributed above. So the four totals always add up to
--                the XP actually gained, whatever arrives in which order. It's settled 1.5 s after an
--                XP event. Claims made just across a level-up are moved to the level they belong to.
--   Every chat/event value is checked with PathPack.IsSecret first. A secret message is never parsed,
--   compared or formatted; its XP ends up in Other, and status counts it.
--
-- Sessions (detected live for the current level, and stored when a level closes)
--   Grinding session:    kill XP in one zone with gaps under 3 minutes, lasting at least 10 minutes.
--   Quest turn-in burst: at least 3 quest turn-ins within 5 minutes.
local _, ns = ...
local PathPack = ns.PathPack
local Played = ns.Played

local MODULE_ID = ns.GENERAL_MODULE_ID
local FEATURE_ID = "timeToLevel"
local OPTION_KEY = "trackHistory"

local MAX_RECORDS = 70
local KEEP_BUCKETS = 10      -- newest records that keep per-minute buckets
local BARS = 45
local MAX_QUESTS = 200
local MAX_RUNS = 30
local GRIND_GAP = 180        -- played seconds
local GRIND_MIN = 600
local BURST_WINDOW = 300
local BURST_MIN = 3
local SETTLE_DELAY = 1.5     -- seconds after the first unsettled XP event
local REBALANCE_WINDOW = 30  -- played seconds after a level-up in which claims may move across it
local QUEST_PAIR_WINDOW = 3  -- seconds to pair an unnamed XP line with a 0-XP quest turn-in
local TITLE_WINDOW = 15      -- seconds a QUEST_COMPLETE title stays usable
local HISTORY_VERSION = 2
local DEAD_BINS = 16         -- gap-length bins in whole minutes; the last one is 16+ minutes
local DEAD_DEFAULT, DEAD_MIN, DEAD_MAX = 3, 1, 15 -- dead-time threshold, minutes
local RELOAD_WINDOW = 60     -- real seconds: tracking resuming this soon after a logout was a /reload

local SOURCES = { "quests", "kills", "exploration", "other" }
local SLOT = { quests = 1, kills = 2, exploration = 3, other = 4, rested = 5 }

local floor, max, min = math.floor, math.max, math.min
local IsSecret = PathPack.IsSecret

local H = {}
ns.TTLHistory = H
H.BARS = BARS
H.SOURCES = SOURCES
H.SLOT = SLOT
H.DEAD_MIN, H.DEAD_MAX, H.DEAD_DEFAULT = DEAD_MIN, DEAD_MAX, DEAD_DEFAULT

local eventFrame = CreateFrame("Frame")
local active = false
local idleReason = "not started"
local listeners = {}
local syncedLevel          -- { level, start } from the last TIME_PLAYED_MSG
local lastTitle            -- { name, at } from QUEST_COMPLETE
local lastUnnamed          -- { xp, at } unnamed XP chat line not yet matched to a turn-in
local lastQuest            -- { xp, at } turn-in with a readable xpReward, not yet matched to a line
local pendingQuest         -- { record, entry, at } turn-in with no readable xpReward
local settlePending = false
local claimedSinceSettle = false -- a kill / quest / exploration claim since the last settle
local lastXPAt                   -- played time of the last PLAYER_XP_UPDATE
local afkSince                   -- played time the AFK flag went on (nil when not AFK)

local counters = {
	kills = 0, killXP = 0, rested = 0,
	quests = 0, questXP = 0,
	exploration = 0, explorationXP = 0,
	unnamed = 0, unnamedPaired = 0, unnamedIgnored = 0,
	unparsed = 0, otherXP = 0, moved = 0, settles = 0,
	secret = { CHAT_MSG_COMBAT_XP_GAIN = 0, CHAT_MSG_SYSTEM = 0, QUEST_TURNED_IN = 0 },
}

local function playedNow() return Played.Now() end

local function notify(structural)
	for i = 1, #listeners do ns.SafeCall(listeners[i], structural) end
	if structural then ns:NotifyChanged() end -- settings page (record count)
end

-- H.OnChanged(fn(structural)): records changed. structural = a record was opened, closed or cleared.
function H.OnChanged(fn)
	if type(fn) == "function" then listeners[#listeners + 1] = fn end
end

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------
local function historyDB()
	if not ns.dbLoaded or type(PathPackCharDB) ~= "table" then return nil end
	local h = PathPackCharDB.ttlHistory
	if type(h) ~= "table" then
		h = { version = HISTORY_VERSION, records = {} }
		PathPackCharDB.ttlHistory = h
	end
	if type(h.records) ~= "table" then h.records = {} end
	if (tonumber(h.version) or 1) < 2 then
		-- 1 -> 2: record.time (time attribution). Nothing to convert: older records keep no time data,
		-- and the live record gets an empty `time` when tracking resumes (ensureTime).
		h.version = 2
	end
	return h
end

function H.GetRecords()
	local h = historyDB()
	return h and h.records or {}
end

local function liveRecord()
	local records = H.GetRecords()
	local last = records[#records]
	if last and not last.endPlayed then return last end
	return nil
end
H.GetLive = liveRecord

function H.IsTracking()
	return ns:GetOption(MODULE_ID, FEATURE_ID, OPTION_KEY) ~= false
end

function H.IsActive() return active end

---------------------------------------------------------------------------
-- Reads (guarded)
---------------------------------------------------------------------------
local function readLevel()
	local ok, level = pcall(UnitLevel, "player")
	if ok and not IsSecret(level) and type(level) == "number" and level > 0 then return level end
	return nil
end

local function readXP()
	local okXP, xp = pcall(UnitXP, "player")
	local okMax, maxXP = pcall(UnitXPMax, "player")
	if not (okXP and okMax) or IsSecret(xp) or IsSecret(maxXP) then return nil end
	if type(xp) ~= "number" or type(maxXP) ~= "number" then return nil end
	return xp, maxXP
end

local function plainString(value)
	return type(value) == "string" and not IsSecret(value) and value ~= "" and value or nil
end

local function zoneName()
	if type(GetRealZoneText) == "function" then
		local ok, zone = pcall(GetRealZoneText)
		if ok and plainString(zone) then return zone end
	end
	if C_Map and C_Map.GetBestMapForUnit and C_Map.GetMapInfo then
		local ok, mapID = pcall(C_Map.GetBestMapForUnit, "player")
		if ok and not IsSecret(mapID) and type(mapID) == "number" then
			local okInfo, info = pcall(C_Map.GetMapInfo, mapID)
			if okInfo and type(info) == "table" and plainString(info.name) then return info.name end
		end
	end
	return "Unknown zone"
end

local function questTitle(questID)
	if type(questID) == "number" and C_QuestLog then
		for _, fn in ipairs({ C_QuestLog.GetTitleForQuestID, C_QuestLog.GetQuestInfo }) do
			if type(fn) == "function" then
				local ok, title = pcall(fn, questID)
				if ok and plainString(title) then return title end
			end
		end
	end
	if lastTitle and GetTime() - lastTitle.at <= TITLE_WINDOW then return lastTitle.name end
	return type(questID) == "number" and ("Quest #" .. questID) or "Quest"
end

---------------------------------------------------------------------------
-- Format strings -> patterns
---------------------------------------------------------------------------
-- toPattern("%s dies, you gain %d experience.") -> "^(.-) dies, you gain (%d+) experience%.$",
-- { { pos = 1, typ = "s" }, { pos = 2, typ = "d" } }. Handles positional "%1$s" specifiers.
local function toPattern(fmt)
	local out, args, i, n, auto = { "^" }, {}, 1, #fmt, 0
	while i <= n do
		local c = fmt:sub(i, i)
		if c == "%" then
			if fmt:sub(i + 1, i + 1) == "%" then
				out[#out + 1] = "%%"
				i = i + 2
			else
				local pos, typ, after = fmt:match("^(%d+)%$([sdi])()", i + 1)
				if not pos then typ, after = fmt:match("^([sdi])()", i + 1) end
				if not typ then return nil end
				if pos then
					pos = tonumber(pos)
				else
					auto = auto + 1
					pos = auto
				end
				args[#args + 1] = { pos = pos, typ = typ == "s" and "s" or "d" }
				out[#out + 1] = typ == "s" and "(.-)" or "(%d+)"
				i = after
			end
		else
			out[#out + 1] = c:find("[%^%$%(%)%.%[%]%*%+%-%?]") and ("%" .. c) or c
			i = i + 1
		end
	end
	out[#out + 1] = "$"
	return table.concat(out), args
end
H._toPattern = toPattern -- for tests

local xpPatterns, explorePattern
local patternInfo = { xp = 0, unnamed = 0, explore = false }

local function buildPatterns()
	if xpPatterns then return end
	xpPatterns = {}
	local found = {}
	for name, value in pairs(_G) do
		if type(name) == "string" and name:sub(1, 16) == "COMBATLOG_XPGAIN" and type(value) == "string" then
			found[#found + 1] = { name = name, fmt = value }
		end
	end
	for _, f in ipairs(found) do
		local pattern, args = toPattern(f.fmt)
		if pattern and #args > 0 then
			local byPos = {}
			for idx, a in ipairs(args) do byPos[a.pos] = { typ = a.typ, capture = idx } end
			local named = byPos[1] and byPos[1].typ == "s" or false
			local xpCapture, sCaptures = nil, {}
			for pos = 1, #args do
				local a = byPos[pos]
				if a then
					if a.typ == "d" and not xpCapture then xpCapture = a.capture end
					if a.typ == "s" and not (named and pos == 1) then sCaptures[#sCaptures + 1] = a.capture end
				end
			end
			if xpCapture then
				xpPatterns[#xpPatterns + 1] = {
					name = f.name, pattern = pattern, len = #f.fmt, named = named,
					nameCapture = named and byPos[1].capture or nil, xpCapture = xpCapture,
					restCapture = sCaptures[1], bonusDefault = f.name:find("EXHAUSTION1", 1, true) ~= nil,
				}
				if not named then patternInfo.unnamed = patternInfo.unnamed + 1 end
			end
		end
	end
	-- Most specific (longest) formats first, so "(+12 group bonus)" variants win.
	table.sort(xpPatterns, function(a, b) return a.len > b.len end)
	patternInfo.xp = #xpPatterns
	if type(ERR_ZONE_EXPLORED_XP) == "string" then
		local pattern, args = toPattern(ERR_ZONE_EXPLORED_XP)
		if pattern then
			local xpCapture
			for idx, a in ipairs(args) do if a.typ == "d" then xpCapture = idx break end end
			if xpCapture then
				explorePattern = { pattern = pattern, xpCapture = xpCapture }
				patternInfo.explore = true
			end
		end
	end
end

-- Returns kind ("kill" | "unnamed"), xp, rested, or nil.
local function parseXPLine(msg)
	for _, p in ipairs(xpPatterns) do
		local caps = { msg:match(p.pattern) }
		if #caps > 0 then
			local xp = tonumber(caps[p.xpCapture])
			if xp then
				local rested = 0
				local amount = p.restCapture and caps[p.restCapture]
				if amount then
					local sign, digits = amount:match("^%s*([%+%-]?)%s*([%d%.,%s]+)")
					local value = digits and tonumber((digits:gsub("[^%d]", "")))
					if value and (sign == "+" or (sign == "" and p.bonusDefault)) then rested = value end
				end
				return p.named and "kill" or "unnamed", xp, min(rested, xp)
			end
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Records
---------------------------------------------------------------------------
local function newRecord(level, startPlayed, startXP, partial)
	return {
		level = level, startPlayed = startPlayed, startWall = time(),
		partial = partial or nil, startXP = startXP or 0,
		totals = { quests = 0, kills = 0, exploration = 0, other = 0 }, restedBonus = 0,
		quests = { count = 0, list = {} },
		kills = { count = 0, zones = {} },
		buckets = {}, runs = {},
		time = { bins = {}, afkBins = {}, logout = 0, cur = startPlayed, from = startPlayed, afk = 0 },
	}
end

local function claimsOf(r)
	return r.totals.quests + r.totals.kills + r.totals.exploration
end
H.ClaimsOf = claimsOf

function H.TotalOf(r)
	return claimsOf(r) + r.totals.other
end

local function bucketAt(r, played)
	if not r.buckets then return nil end
	local minute = floor(max(0, played - r.startPlayed) / 60)
	local b = r.buckets[minute]
	if not b then
		b = { 0, 0, 0, 0, 0 }
		r.buckets[minute] = b
	end
	return b, minute
end

-- Removes `amount` of Other XP from the newest buckets (a late claim took it over).
local function takeOther(r, amount)
	if not r.buckets or amount <= 0 then return end
	local keys = {}
	for minute in pairs(r.buckets) do keys[#keys + 1] = minute end
	table.sort(keys, function(a, b) return a > b end)
	for _, minute in ipairs(keys) do
		local b = r.buckets[minute]
		local take = min(b[4], amount)
		b[4] = b[4] - take
		amount = amount - take
		if amount <= 0 then return end
	end
end

-- Other = real XP gained - attributed XP (never below 0); the change lands in the bucket at `played`.
local function applyOther(r, real, played)
	local other = max(0, real - claimsOf(r))
	local delta = other - r.totals.other
	if delta > 0 then
		local b = bucketAt(r, played)
		if b then b[4] = b[4] + delta end
	elseif delta < 0 then
		takeOther(r, -delta)
	end
	r.totals.other = other
	counters.otherXP = counters.otherXP + delta
	return delta
end

---------------------------------------------------------------------------
-- Time attribution (see the header)
---------------------------------------------------------------------------
-- A record saved before version 2 (or the live one after the migration) gets an empty time table.
local function ensureTime(r, played)
	if type(r.time) ~= "table" then
		r.time = { bins = {}, afkBins = {}, logout = 0, cur = nil, from = played, afk = 0 }
	end
	local t = r.time
	t.bins = type(t.bins) == "table" and t.bins or {}
	t.afkBins = type(t.afkBins) == "table" and t.afkBins or {}
	t.logout = tonumber(t.logout) or 0
	t.afk = tonumber(t.afk) or 0
	return t
end

-- AFK seconds inside the open gap up to `played` (only meaningful for the live record).
local function gapAFK(t, played)
	local afk = t.afk or 0
	if afkSince and t.cur then afk = afk + max(0, played - max(afkSince, t.cur)) end
	return afk
end

-- Adds a finished gap of `len` seconds (`afk` of it AFK) to `source`.
local function addGap(t, source, len, afk)
	if len <= 0 then return end
	afk = min(len, max(0, afk or 0))
	local bin = min(DEAD_BINS, floor(len / 60)) + 1
	local bins = t.bins[source] or {}
	t.bins[source] = bins
	bins[bin] = (bins[bin] or 0) + (len - afk)
	if afk > 0 then
		local a = t.afkBins[source] or {}
		t.afkBins[source] = a
		a[bin] = (a[bin] or 0) + afk
	end
end

-- The previous level's last gap (open at the level-up) goes to the first XP type of this level, or
-- to Other once REBALANCE_WINDOW has passed. source nil = only resolve when it has expired.
local function resolvePending(source, played)
	local records = H.GetRecords()
	local prev = records[#records - 1]
	local p = prev and type(prev.time) == "table" and prev.time.pending
	if not p then return end
	local expired = played - (prev.endPlayed or played) > REBALANCE_WINDOW
	if not source and not expired then return end
	addGap(prev.time, expired and "other" or source, p.len or 0, p.afk)
	prev.time.pending = nil
end

-- Closes the live record's open gap at `played` and attributes it to `source`.
local function attributeGap(r, source, played)
	if r ~= liveRecord() then return end
	local t = ensureTime(r, played)
	resolvePending(source, played)
	if not t.cur then
		t.cur, t.afk = played, 0
		return
	end
	local len = played - t.cur
	if len <= 0 then return end
	addGap(t, source, len, gapAFK(t, played))
	t.cur, t.afk = played, 0
end

-- Logout (or tracking stopped): the open gap is dead time. Kept in time.brk so a /reload can undo it.
local function breakSession(r, played)
	local t = r and type(r.time) == "table" and r.time
	if not (t and t.cur) then return end
	local len = max(0, played - t.cur)
	t.logout = (t.logout or 0) + len
	t.brk = { cur = t.cur, afk = gapAFK(t, played), len = len, wall = time(), at = played }
	t.cur, t.afk = nil, 0
end

-- Tracking (re)starts on the live record: continue the gap after a /reload, else start a new one.
local function resumeSession(r, played)
	local t = ensureTime(r, played)
	if t.cur then return end
	local brk = t.brk
	t.brk = nil
	if type(brk) == "table" and time() - (brk.wall or 0) <= RELOAD_WINDOW and played >= (brk.at or played) then
		t.logout = max(0, (t.logout or 0) - (brk.len or 0))
		t.cur, t.afk = brk.cur, brk.afk or 0
	else
		t.cur, t.afk = played, 0
	end
end

local function readAFK()
	if type(UnitIsAFK) ~= "function" then return nil end
	local ok, afk = pcall(UnitIsAFK, "player")
	if not ok or IsSecret(afk) then return nil end
	return afk and true or false
end

local function updateAFK()
	local afk = readAFK()
	if afk == nil then return end
	local played = playedNow()
	if afk and not afkSince then
		afkSince = played
	elseif not afk and afkSince then
		local r = liveRecord()
		local t = r and type(r.time) == "table" and r.time
		if t and t.cur then t.afk = (t.afk or 0) + max(0, played - max(afkSince, t.cur)) end
		afkSince = nil
	end
end

---------------------------------------------------------------------------
-- Backfill: estimated time attribution for levels recorded without (complete) time data
---------------------------------------------------------------------------
-- Records closed before version 2 have no record.time, and the record that was live during the
-- migration has time data only from time.from on. Neither kept a timestamp per XP event (only quest
-- turn-ins have one, capped at 200 per level; kills, discoveries and Other have none), so the live rule
-- can't be replayed exactly. The attribution is estimated from the level's XP timeline instead: the
-- per-minute buckets (the newest 10 levels) or the 45 compacted bars (older ones), read as equal
-- "slices" (60 s, or barSpan / 45):
--   * A slice with XP: its own time goes to its XP types in proportion to that slice's XP per type.
--     It's stored as a gap under one minute, so it's never dead time.
--   * A run of empty slices is a gap of (run length x slice length). It's split in proportion to the
--     XP per type of the slice that ends it, and stored in the same length bins as recorded gaps
--     (bins[type][minutes + 1]). So the dead-time threshold applies to it as to recorded data: a run
--     at least as long as the threshold is Dead time, a shorter one goes to the next XP type, and the
--     threshold slider re-sorts estimated levels too.
--   * The empty run after the last XP slice (last XP to the level-up, or to logout for a level closed
--     without seeing the level-up) is Dead time (logout).
--   * The empty run before the first XP slice of a partial record whose start was moved back to the
--     level's real start (levelStartKnown) is time before recording began: not attributed.
-- AFK isn't known for these levels. Accuracy: about one slice (1 minute for buckets, a 45th of the
-- level for bars), both for where a gap starts and ends and for its length against the threshold.
-- A record with exact data from time.from gets an estimate for [startPlayed, time.from) only. The
-- estimate is computed once, the first time it's needed (not before the record has been closed for
-- REBALANCE_WINDOW, when its XP can still move), and cached in record.timeEst with
-- record.estimated = true. record.time (exact data) is never changed. A record with no XP slice in
-- that span caches { v, none = true } and keeps no time breakdown.
local EST_VERSION = 1
local EST_MIN_UNTRACKED = 30 -- played seconds: a shorter untracked start isn't worth estimating

-- The XP timeline over [0, span) as equal slices: list of { len, quests, kills, exploration, other }.
-- prefix = only part of the record (drop data past span); else clamp late buckets into the last slice.
local function timeline(r, span, prefix)
	local slices = {}
	if type(r.bars) == "table" then
		local full = tonumber(r.barSpan) or 0
		if full <= 0 then full = max(1, (r.endPlayed or r.startPlayed) - r.startPlayed) end
		local w = full / BARS
		for i = 1, BARS do
			local t0 = (i - 1) * w
			if t0 >= span then break end
			local b = r.bars[i] or {}
			slices[#slices + 1] = { min(w, span - t0), b[1] or 0, b[2] or 0, b[3] or 0, b[4] or 0 }
		end
		-- Bars cover barSpan; any played time past it (never more than rounding) is one more empty slice.
		local covered = min(span, full)
		if not prefix and span - covered >= 1 then slices[#slices + 1] = { span - covered, 0, 0, 0, 0 } end
	elseif type(r.buckets) == "table" and next(r.buckets) ~= nil then
		local n = math.ceil(span / 60)
		for i = 1, n do slices[i] = { min(60, span - (i - 1) * 60), 0, 0, 0, 0 } end
		for minute, b in pairs(r.buckets) do
			minute = tonumber(minute)
			if minute and minute >= 0 and type(b) == "table" then
				if minute >= n and not prefix then minute = n - 1 end
				local s = slices[floor(minute) + 1]
				if s then for k = 1, 4 do s[k + 1] = s[k + 1] + (tonumber(b[k]) or 0) end end
			end
		end
	end
	return slices
end

local function addEstimated(t, source, gapLen, secs)
	if secs <= 0 then return end
	local bin = min(DEAD_BINS, floor(gapLen / 60)) + 1
	local bins = t.bins[source] or {}
	t.bins[source] = bins
	bins[bin] = (bins[bin] or 0) + secs
end

-- Estimated time data for [0, span) of the record (the method above), or nil without any XP slice.
local function buildEstimate(r, span, prefix)
	local t = { v = EST_VERSION, bins = {}, afkBins = {}, logout = 0, span = span }
	local leadingUntracked = r.partial and r.levelStartKnown
	local run, seen = 0, false
	for _, s in ipairs(timeline(r, span, prefix)) do
		local total = s[2] + s[3] + s[4] + s[5]
		if total <= 0 then
			run = run + s[1]
		else
			local gap = (seen or not leadingUntracked) and run or 0
			for k, source in ipairs(SOURCES) do
				local share = s[k + 1] / total
				if share > 0 then
					addEstimated(t, source, gap, gap * share) -- the run of empty slices this slice ends
					addEstimated(t, source, 0, s[1] * share)  -- the slice's own time
				end
			end
			run, seen = 0, true
		end
	end
	if not seen then return nil end
	t.logout = run
	return t
end

-- The record's cached estimate, computing it the first time (see above). nil = none (exact data
-- covers the whole level, the level is still live or just closed, or there's no XP timeline).
local function estimateFor(r)
	local e = r.timeEst
	if type(e) == "table" and e.v == EST_VERSION then
		if e.none then return nil end
		return e
	end
	if not r.endPlayed or type(r.startPlayed) ~= "number" then return nil end
	if playedNow() - r.endPlayed <= REBALANCE_WINDOW then return nil end -- its XP may still move
	local span, prefix = r.endPlayed - r.startPlayed, false
	local exact = type(r.time) == "table" and r.time or nil
	if exact then
		local from = tonumber(exact.from)
		if not from or from - r.startPlayed < EST_MIN_UNTRACKED then return nil end -- exact throughout
		span, prefix = min(from, r.endPlayed) - r.startPlayed, true
	end
	if span < 1 then return nil end
	local est = buildEstimate(r, span, prefix)
	if est then
		r.timeEst, r.estimated = est, true
	else
		r.timeEst, r.estimated = { v = EST_VERSION, none = true }, nil
	end
	return est
end
H.EstimateFor = estimateFor

---------------------------------------------------------------------------
-- Filter (account-wide): XP types / dead time hidden in the window, and the dead-time threshold
---------------------------------------------------------------------------
-- PathPackDB.ttlHistory = { exclude = { [kind] = true }, deadMinutes = 1..15 }
--   kind: "quests", "kills", "exploration", "other" (XP types; at least one stays on),
--         "rested" (the rested bonus part of kill XP), "dead" (dead time).
H.XP_TYPES = { "quests", "kills", "exploration", "other" }
H.FILTER_KINDS = { "quests", "kills", "exploration", "other", "rested", "dead" }
local XP_TYPE = { quests = true, kills = true, exploration = true, other = true }
local FILTER_KIND = { quests = true, kills = true, exploration = true, other = true, rested = true, dead = true }

local function filterDB()
	local db = ns:GetAccountDB()
	if not db then return nil end
	if type(db.ttlHistory) ~= "table" then db.ttlHistory = {} end
	local f = db.ttlHistory
	if type(f.exclude) ~= "table" then f.exclude = {} end
	return f
end

function H.IsExcluded(kind)
	local f = filterDB()
	return f ~= nil and f.exclude[kind] == true
end

-- True when any chip is off (the window's numbers aren't raw).
function H.IsFiltered()
	for _, kind in ipairs(H.FILTER_KINDS) do
		if H.IsExcluded(kind) then return true end
	end
	return false
end

-- True when the filter changes any played time (an XP type or dead time is off; rested doesn't).
function H.IsTimeFiltered()
	for _, kind in ipairs(H.FILTER_KINDS) do
		if kind ~= "rested" and H.IsExcluded(kind) then return true end
	end
	return false
end

-- H.CanExclude(kind) -> false for the last XP type still on.
function H.CanExclude(kind)
	if not XP_TYPE[kind] then return true end
	for _, other in ipairs(H.XP_TYPES) do
		if other ~= kind and not H.IsExcluded(other) then return true end
	end
	return false
end

-- H.SetExcluded(kind, excluded) -> true, or false when it would turn off the last XP type.
function H.SetExcluded(kind, excluded)
	local f = filterDB()
	if not (f and FILTER_KIND[kind]) then return false end
	if excluded and not H.CanExclude(kind) then return false end
	f.exclude[kind] = excluded and true or nil
	notify(false)
	return true
end

function H.ResetFilter()
	local f = filterDB()
	if not f then return end
	f.exclude = {}
	notify(false)
end

function H.GetDeadMinutes()
	local f = filterDB()
	local v = f and tonumber(f.deadMinutes)
	if not v then return DEAD_DEFAULT end
	return max(DEAD_MIN, min(DEAD_MAX, floor(v + 0.5)))
end

function H.SetDeadMinutes(minutes)
	local f = filterDB()
	if not f then return end
	minutes = max(DEAD_MIN, min(DEAD_MAX, floor((tonumber(minutes) or DEAD_DEFAULT) + 0.5)))
	f.deadMinutes = minutes ~= DEAD_DEFAULT and minutes or nil
	notify(false)
end

-- H.TimeBreakdown(record [, now]) -> nil when the record has no time data (saved before version 2
-- with no XP timeline to estimate from), else
-- { quests, kills, exploration, other, dead, open, untracked, duration, estimated } in played seconds.
--   open: the live level's current gap, not attributed yet (shorter than the threshold)
--   untracked: played time with no attribution (before tracking started)
--   estimated: true when some or all of it comes from the backfill estimate (record.timeEst)
function H.TimeBreakdown(r, now)
	local exact = type(r.time) == "table" and r.time or nil
	local est = estimateFor(r)
	if not (exact or est) then return nil end
	now = now or playedNow()
	local limit = H.GetDeadMinutes()
	local out = { quests = 0, kills = 0, exploration = 0, other = 0, dead = 0, open = 0, estimated = est ~= nil }
	for _, t in ipairs({ exact or false, est or false }) do
		if t then
			out.dead = out.dead + (tonumber(t.logout) or 0)
			for _, source in ipairs(SOURCES) do
				for bin, secs in pairs(type(t.bins) == "table" and t.bins[source] or {}) do
					if bin - 1 >= limit then out.dead = out.dead + secs else out[source] = out[source] + secs end
				end
				for _, secs in pairs(type(t.afkBins) == "table" and t.afkBins[source] or {}) do out.dead = out.dead + secs end
			end
		end
	end
	local t = exact or {}
	local p = t.pending
	if type(p) == "table" then
		local len, afk = p.len or 0, min(p.len or 0, p.afk or 0)
		if floor(len / 60) >= limit then
			out.dead = out.dead + len
		else
			out.other, out.dead = out.other + len - afk, out.dead + afk
		end
	end
	if exact and not r.endPlayed and t.cur then
		local len = max(0, now - t.cur)
		local afk = min(len, gapAFK(t, now))
		if floor(len / 60) >= limit then
			out.dead = out.dead + len
		else
			out.dead, out.open = out.dead + afk, len - afk
		end
	end
	out.duration = max(0, (r.endPlayed or now) - r.startPlayed)
	local known = out.quests + out.kills + out.exploration + out.other + out.dead + out.open
	out.untracked = max(0, out.duration - known)
	return out
end

-- H.Filtered(record [, now]) -> the record's numbers after the filter:
--   { xp = { quests, kills, exploration, other, rested }, xpTotal, excludedXP,
--     time = TimeBreakdown or nil, excludedTime, duration (played minus excluded time),
--     rawDuration, timeKnown = record has time data (exact or estimated), estimated }
-- Kill XP includes its rested bonus; "rested" off removes the bonus from Kills. Kills off removes both.
function H.Filtered(r, now)
	now = now or playedNow()
	local ex = {}
	for _, kind in ipairs(H.FILTER_KINDS) do ex[kind] = H.IsExcluded(kind) end
	local totals = r.totals or {}
	local rested = min(r.restedBonus or 0, totals.kills or 0)
	local xp = {
		quests = ex.quests and 0 or (totals.quests or 0),
		kills = ex.kills and 0 or ((totals.kills or 0) - (ex.rested and rested or 0)),
		exploration = ex.exploration and 0 or (totals.exploration or 0),
		other = ex.other and 0 or (totals.other or 0),
		rested = (ex.kills or ex.rested) and 0 or rested,
	}
	local xpTotal = xp.quests + xp.kills + xp.exploration + xp.other
	local rawDuration = max(0, (r.endPlayed or now) - r.startPlayed)
	local tb = H.TimeBreakdown(r, now)
	local excludedTime = 0
	if tb then
		for _, source in ipairs(SOURCES) do
			if ex[source] then excludedTime = excludedTime + tb[source] end
		end
		if ex.dead then excludedTime = excludedTime + tb.dead end
	end
	return {
		xp = xp, xpTotal = xpTotal, excludedXP = max(0, H.TotalOf(r) - xpTotal),
		time = tb, timeKnown = tb ~= nil, estimated = tb ~= nil and tb.estimated or false, excludedTime = excludedTime,
		duration = max(0, rawDuration - excludedTime), rawDuration = rawDuration,
	}
end

local function claim(r, source, xp, played, rested)
	if xp <= 0 then return end
	attributeGap(r, source, played)
	claimedSinceSettle = true
	r.totals[source] = r.totals[source] + xp
	local b, minute = bucketAt(r, played)
	if b then b[SLOT[source]] = b[SLOT[source]] + xp end
	if rested and rested > 0 then
		r.restedBonus = r.restedBonus + rested
		if b then b[5] = b[5] + rested end
	end
	r.lastClaim = { src = source, xp = xp, m = minute }
	r.unsettled = (r.unsettled or 0) + xp -- claimed since the last settle
end

local function moveClaim(from, to, amount, toPlayed)
	local c = from.lastClaim
	if not c or amount <= 0 then return end
	local source = c.src
	amount = min(amount, c.xp, from.totals[source])
	if amount <= 0 then return end
	from.totals[source] = from.totals[source] - amount
	local b = from.buckets and c.m and from.buckets[c.m]
	if b then b[SLOT[source]] = max(0, b[SLOT[source]] - amount) end
	c.xp = c.xp - amount
	to.totals[source] = to.totals[source] + amount
	local tb = bucketAt(to, toPlayed)
	if tb then tb[SLOT[source]] = tb[SLOT[source]] + amount end
	counters.moved = counters.moved + amount
end

local function finishRun(r)
	local run = r.run
	r.run = nil
	if run and run.l - run.s >= GRIND_MIN and #r.runs < MAX_RUNS then r.runs[#r.runs + 1] = run end
end

-- H.DetectSessions(record [, nowPlayed]) -> { { kind = "grind", zone, duration, xp, kills }, { kind = "burst", count, duration, start }, ... }
function H.DetectSessions(r)
	if r.sessions and r.endPlayed then return r.sessions end
	local list = {}
	local runs = {}
	for _, run in ipairs(r.runs or {}) do runs[#runs + 1] = run end
	if r.run and r.run.l - r.run.s >= GRIND_MIN then runs[#runs + 1] = r.run end
	for _, run in ipairs(runs) do
		list[#list + 1] = { kind = "grind", zone = run.z, duration = run.l - run.s, xp = run.x, kills = run.k, start = run.s }
	end
	local quests = {}
	for _, q in ipairs(r.quests and r.quests.list or {}) do quests[#quests + 1] = q end
	table.sort(quests, function(a, b) return a.t < b.t end)
	local i = 1
	while i <= #quests do
		local j = i
		while j + 1 <= #quests and quests[j + 1].t - quests[i].t <= BURST_WINDOW do j = j + 1 end
		if j - i + 1 >= BURST_MIN then
			local xp = 0
			for k = i, j do xp = xp + (quests[k].x or 0) end
			list[#list + 1] = { kind = "burst", count = j - i + 1, duration = quests[j].t - quests[i].t, xp = xp, start = quests[i].t }
			i = j + 1
		else
			i = i + 1
		end
	end
	table.sort(list, function(a, b) return a.start < b.start end)
	return list
end

-- nextRecord (optional): the level that starts now. A claim made after the last settle that is
-- bigger than the XP the level still needed (the kill/quest that dinged) moves its overflow there.
local function closeRecord(r, endPlayed, gap, nextRecord)
	endPlayed = max(endPlayed, r.startPlayed)
	if nextRecord and not gap and r.xpToLevel and r.curXP then
		local room = max(0, r.xpToLevel - r.curXP)
		local overflow = (r.unsettled or 0) - room
		if overflow > 0 then moveClaim(r, nextRecord, overflow, nextRecord.startPlayed) end
	end
	r.unsettled = nil
	local real
	if r.xpToLevel and not gap then
		real = r.xpToLevel - (r.startXP or 0)
	else
		real = max((r.curXP or 0) - (r.startXP or 0), claimsOf(r) + r.totals.other)
	end
	applyOther(r, real, endPlayed - 0.5)
	-- The gap still open at the level-up waits for the new level's first XP type (see the header).
	local t = type(r.time) == "table" and r.time
	if t then
		if t.cur and not gap and endPlayed > t.cur then
			t.pending = { len = endPlayed - t.cur, afk = gapAFK(t, endPlayed) }
		end
		t.cur, t.afk, t.brk = nil, 0, nil
	end
	r.endPlayed = endPlayed
	r.endWall = time()
	if gap then r.gap = true end
	finishRun(r)
	r.sessions = nil
	r.sessions = H.DetectSessions(r)
	if pendingQuest and pendingQuest.record == r then pendingQuest = nil end
end

-- H.Bars(record [, nowPlayed, projectedSpan]) -> bars, span, pastBars
--   bars[i] = { quests, kills, exploration, other, rested } for 45 equal slices of the level.
--   span = seconds the 45 bars cover; pastBars = bars that are already played (live rows).
function H.Bars(r, nowPlayed, projectedSpan)
	if r.bars then return r.bars, r.barSpan or 0, BARS end
	local bars = {}
	for i = 1, BARS do bars[i] = { 0, 0, 0, 0, 0 } end
	local finish = r.endPlayed or nowPlayed or playedNow()
	local elapsed = max(1, finish - r.startPlayed)
	local span = elapsed
	if not r.endPlayed and projectedSpan and projectedSpan > elapsed then span = projectedSpan end
	local slice = span / BARS
	for minute, b in pairs(r.buckets or {}) do
		local t0 = minute * 60
		local t1 = min(t0 + 60, elapsed)
		if t1 <= t0 then t1 = t0 + 1 end
		if slice >= 60 then
			local i = min(BARS, max(1, floor(((t0 + t1) / 2) / slice) + 1))
			for k = 1, 5 do bars[i][k] = bars[i][k] + b[k] end
		else
			local first = min(BARS, max(1, floor(t0 / slice) + 1))
			local last = min(BARS, max(1, floor((t1 - 0.001) / slice) + 1))
			for i = first, last do
				local lo, hi = max(t0, (i - 1) * slice), min(t1, i * slice)
				local share = (hi - lo) / (t1 - t0)
				if share > 0 then
					for k = 1, 5 do bars[i][k] = bars[i][k] + b[k] * share end
				end
			end
		end
	end
	local past = BARS
	if not r.endPlayed then past = min(BARS, max(1, math.ceil(elapsed / slice))) end
	return bars, span, past
end

local function compact(r)
	if not r.buckets or not r.endPlayed then return end
	local bars, span = H.Bars(r)
	-- Integer bars with the same per-source sums (largest remainder), so totals don't drift.
	for k = 1, 5 do
		local exact, sum, order = 0, 0, {}
		for i = 1, BARS do
			local v = bars[i][k]
			exact = exact + v
			bars[i][k] = floor(v)
			sum = sum + bars[i][k]
			order[i] = { i = i, rem = v - floor(v) }
		end
		table.sort(order, function(a, b) return a.rem > b.rem end)
		for j = 1, min(BARS, floor(exact + 0.5) - sum) do
			local i = order[j].i
			bars[i][k] = bars[i][k] + 1
		end
	end
	r.bars, r.barSpan, r.buckets = bars, span, nil
	r.lastClaim, r.curXP = nil, nil
end

local function enforceLimits()
	local records = H.GetRecords()
	while #records > MAX_RECORDS do table.remove(records, 1) end
	for i = 1, #records - KEEP_BUCKETS do compact(records[i]) end
end

-- Opens a record for the current level, partial unless it starts at a level-up.
local function openRecord(level, startPlayed, startXP, partial, maxXP)
	local r = newRecord(level, startPlayed, startXP, partial)
	if partial and syncedLevel and syncedLevel.level == level and syncedLevel.start <= startPlayed then
		r.startPlayed = syncedLevel.start
		r.levelStartKnown = true
	elseif partial then
		r.needsLevelStart = true
	end
	if maxXP and maxXP > 0 then r.xpToLevel = maxXP end
	r.curXP = startXP
	table.insert(H.GetRecords(), r)
	enforceLimits()
	return r
end

---------------------------------------------------------------------------
-- Settle: Other and the cross-level-up fix
---------------------------------------------------------------------------
local function rebalance(r)
	local records = H.GetRecords()
	local prev = records[#records - 1]
	if not (prev and prev.endPlayed and not prev.gap and prev.level == r.level - 1 and prev.xpToLevel) then return end
	if playedNow() - prev.endPlayed > REBALANCE_WINDOW then return end
	local prevReal = prev.xpToLevel - (prev.startXP or 0)
	-- The ding kill/quest was claimed by the old level but partly belongs to this one.
	local excess = claimsOf(prev) - prevReal
	if excess > 0 then moveClaim(prev, r, excess, r.startPlayed) end
	-- It arrived after the level-up but belongs (partly) to the old level.
	local liveReal = (r.curXP or 0) - (r.startXP or 0)
	excess = claimsOf(r) - liveReal
	local deficit = prevReal - claimsOf(prev)
	if excess > 0 and deficit > 0 then moveClaim(r, prev, min(excess, deficit), prev.endPlayed - 0.5) end
	applyOther(prev, prevReal, prev.endPlayed - 0.5)
end

local function settle()
	settlePending = false
	if not active then return end
	local r = liveRecord()
	if not r then return end
	local level = readLevel()
	local xp, maxXP = readXP()
	if not (level and xp) or level ~= r.level then return end
	-- XP never drops within a level: a lower value is a level-up wrap whose event hasn't arrived.
	if r.curXP and xp < r.curXP then return end
	if maxXP > 0 then r.xpToLevel = maxXP end
	r.curXP = xp
	counters.settles = counters.settles + 1
	rebalance(r)
	local now = playedNow()
	local delta = applyOther(r, max(0, xp - (r.startXP or 0)), now)
	if delta and delta > 0 and not claimedSinceSettle then
		attributeGap(r, "other", min(now, lastXPAt or now))
	end
	claimedSinceSettle = false
	resolvePending(nil, now)
	r.unsettled = 0
	notify(false)
end

local function scheduleSettle()
	if settlePending then return end
	settlePending = true
	if C_Timer and C_Timer.After then
		C_Timer.After(SETTLE_DELAY, function() ns.SafeCall(settle) end)
	else
		settle()
	end
end

---------------------------------------------------------------------------
-- Event handlers
---------------------------------------------------------------------------
local function onKill(r, xp, rested)
	local played = playedNow()
	claim(r, "kills", xp, played, rested)
	r.kills.count = r.kills.count + 1
	local zone = zoneName()
	r.kills.zones[zone] = (r.kills.zones[zone] or 0) + xp
	local run = r.run
	if run and run.z == zone and played - run.l < GRIND_GAP then
		run.l, run.x, run.k = played, run.x + xp, run.k + 1
	else
		finishRun(r)
		r.run = { z = zone, s = played, l = played, x = xp, k = 1 }
	end
	counters.kills = counters.kills + 1
	counters.killXP = counters.killXP + xp
	counters.rested = counters.rested + (rested or 0)
end

local function setBiggest(r, name, xp)
	local big = r.quests.biggest
	if xp > 0 and (not big or xp > (big.xp or 0)) then r.quests.biggest = { name = name, xp = xp } end
end

local function fillPendingQuest(xp)
	local p = pendingQuest
	pendingQuest = nil
	if not p or p.record ~= liveRecord() then return false end
	p.entry.x = xp
	claim(p.record, "quests", xp, p.entry.t)
	setBiggest(p.record, p.entry.n, xp)
	counters.questXP = counters.questXP + xp
	counters.unnamedPaired = counters.unnamedPaired + 1
	return true
end

local function onCombatXP(msg)
	local r = liveRecord()
	if not r then return end
	local kind, xp, rested = parseXPLine(msg)
	if kind == "kill" then
		onKill(r, xp, rested)
	elseif kind == "unnamed" then
		counters.unnamed = counters.unnamed + 1
		counters.unnamedIgnored = counters.unnamedIgnored + 1
		if lastQuest and lastQuest.xp == xp and GetTime() - lastQuest.at <= QUEST_PAIR_WINDOW then
			lastQuest = nil -- the same quest reward, already counted from QUEST_TURNED_IN
		elseif pendingQuest and GetTime() - pendingQuest.at <= QUEST_PAIR_WINDOW then
			counters.unnamedIgnored = counters.unnamedIgnored - 1
			fillPendingQuest(xp)
		else
			-- A quest reward whose QUEST_TURNED_IN hasn't arrived yet, or other XP (settled into Other).
			lastUnnamed = { xp = xp, at = GetTime() }
		end
	else
		counters.unparsed = counters.unparsed + 1
	end
end

local function onSystem(msg)
	if not explorePattern then return end
	local caps = { msg:match(explorePattern.pattern) }
	local xp = #caps > 0 and tonumber(caps[explorePattern.xpCapture])
	if not xp then return end
	local r = liveRecord()
	if not r then return end
	claim(r, "exploration", xp, playedNow())
	counters.exploration = counters.exploration + 1
	counters.explorationXP = counters.explorationXP + xp
end

local function onQuestTurnedIn(questID, xpReward)
	local r = liveRecord()
	if not r then return end
	if IsSecret(questID) or IsSecret(xpReward) then
		counters.secret.QUEST_TURNED_IN = counters.secret.QUEST_TURNED_IN + 1
		questID, xpReward = nil, nil
	end
	local xp = type(xpReward) == "number" and xpReward > 0 and xpReward or 0
	local name = questTitle(type(questID) == "number" and questID or nil)
	local played = playedNow()
	local entry = { n = name, x = xp, t = played, id = type(questID) == "number" and questID or nil }
	r.quests.count = r.quests.count + 1
	if #r.quests.list < MAX_QUESTS then r.quests.list[#r.quests.list + 1] = entry end
	counters.quests = counters.quests + 1
	if xp > 0 then
		claim(r, "quests", xp, played)
		setBiggest(r, name, xp)
		counters.questXP = counters.questXP + xp
		if lastUnnamed and lastUnnamed.xp == xp and GetTime() - lastUnnamed.at <= QUEST_PAIR_WINDOW then
			lastUnnamed = nil -- its chat line came first; never counted on its own
		else
			lastQuest = { xp = xp, at = GetTime() }
		end
	else
		pendingQuest = { record = r, entry = entry, at = GetTime() }
		-- The unnamed XP line may have come first.
		if lastUnnamed and GetTime() - lastUnnamed.at <= QUEST_PAIR_WINDOW then
			local amount = lastUnnamed.xp
			lastUnnamed = nil
			counters.unnamedIgnored = max(0, counters.unnamedIgnored - 1)
			fillPendingQuest(amount)
		end
	end
	lastTitle = nil
end

local function onLevelUp(newLevel)
	local played = playedNow()
	local r = liveRecord()
	if IsSecret(newLevel) or type(newLevel) ~= "number" then newLevel = nil end
	newLevel = newLevel or (r and r.level + 1) or readLevel()
	if not newLevel then return end
	if r and r.level >= newLevel then return end -- already handled
	local fresh = newRecord(newLevel, played, 0, false)
	fresh.curXP = 0
	local _, maxXP = readXP()
	if maxXP and maxXP > 0 and readLevel() == newLevel then fresh.xpToLevel = maxXP end
	if r then closeRecord(r, played, r.level ~= newLevel - 1, fresh) end
	table.insert(H.GetRecords(), fresh)
	enforceLimits()
	notify(true)
end

-- Starts or continues the record for the current level.
local function syncWithCurrent()
	local level = readLevel()
	local xp, maxXP = readXP()
	if not (level and xp) then
		idleReason = "waiting for a readable level and XP"
		return
	end
	if (ns.TTL and ns.TTL.IsAtMax and ns.TTL.IsAtMax()) or maxXP <= 0 then
		idleReason = "at max level (nothing to record)"
		return
	end
	local played = playedNow()
	local r = liveRecord()
	if r and (r.level ~= level or (r.curXP and xp < r.curXP)) then
		-- The level changed while we weren't recording.
		closeRecord(r, played, true)
		r = nil
	end
	if not r then
		openRecord(level, played, xp, true, maxXP)
	else
		r.xpToLevel = maxXP
		resumeSession(r, played)
	end
	idleReason = nil
	scheduleSettle()
	notify(true)
end

eventFrame:SetScript("OnEvent", ns.Protect(function(_, event, ...)
	if not active then return end
	if event == "CHAT_MSG_COMBAT_XP_GAIN" or event == "CHAT_MSG_SYSTEM" then
		local msg = ...
		if IsSecret(msg) then
			counters.secret[event] = counters.secret[event] + 1
			scheduleSettle()
			return
		end
		if type(msg) ~= "string" then return end
		if event == "CHAT_MSG_COMBAT_XP_GAIN" then onCombatXP(msg) else onSystem(msg) end
		scheduleSettle()
	elseif event == "QUEST_TURNED_IN" then
		onQuestTurnedIn(...)
		scheduleSettle()
	elseif event == "QUEST_COMPLETE" then
		if type(GetTitleText) == "function" then
			local ok, title = pcall(GetTitleText)
			if ok and plainString(title) then lastTitle = { name = title, at = GetTime() } end
		end
	elseif event == "PLAYER_XP_UPDATE" then
		local unit = ...
		if unit and unit ~= "player" then return end
		lastXPAt = playedNow()
		if not liveRecord() then syncWithCurrent() end
		scheduleSettle()
	elseif event == "PLAYER_LEVEL_UP" then
		onLevelUp(...)
		scheduleSettle()
	elseif event == "PLAYER_FLAGS_CHANGED" then
		local unit = ...
		if unit and unit ~= "player" then return end
		updateAFK()
	elseif event == "PLAYER_LOGOUT" then
		breakSession(liveRecord(), playedNow())
	end
end))

local EVENTS = { "CHAT_MSG_COMBAT_XP_GAIN", "CHAT_MSG_SYSTEM", "QUEST_TURNED_IN", "QUEST_COMPLETE",
	"PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "PLAYER_FLAGS_CHANGED", "PLAYER_LOGOUT" }

---------------------------------------------------------------------------
-- Played clock
---------------------------------------------------------------------------
local function shiftRecord(r, delta)
	r.startPlayed = r.startPlayed + delta
	for _, q in ipairs(r.quests.list) do q.t = q.t + delta end
	for _, run in ipairs(r.runs) do run.s, run.l = run.s + delta, run.l + delta end
	if r.run then r.run.s, r.run.l = r.run.s + delta, r.run.l + delta end
	local t = type(r.time) == "table" and r.time
	if t then
		if t.cur then t.cur = t.cur + delta end
		if t.from then t.from = t.from + delta end
		if type(t.brk) == "table" then
			t.brk.cur, t.brk.at = (t.brk.cur or 0) + delta, (t.brk.at or 0) + delta
		end
	end
	if afkSince then afkSince = afkSince + delta end
	if lastXPAt then lastXPAt = lastXPAt + delta end
end

Played.OnRebase(function(delta)
	if not active then return end
	local r = liveRecord()
	if r then shiftRecord(r, delta) end
end)

-- Moves a partial record's start back to the level's real start; buckets keep their absolute time.
local function moveStart(r, newStart)
	local shift = r.startPlayed - newStart
	if shift <= 0 then return end
	local old = r.buckets or {}
	r.buckets = {}
	for minute, b in pairs(old) do
		local key = floor((minute * 60 + 30 + shift) / 60)
		local into = r.buckets[key]
		if into then
			for k = 1, 5 do into[k] = into[k] + b[k] end
		else
			r.buckets[key] = b
		end
	end
	if r.lastClaim and r.lastClaim.m then r.lastClaim.m = floor((r.lastClaim.m * 60 + 30 + shift) / 60) end
	r.startPlayed = newStart
end

Played.OnSync(function(total, levelTime)
	local level = readLevel()
	if levelTime and level then syncedLevel = { level = level, start = total - levelTime } end
	local r = active and liveRecord()
	if r and r.needsLevelStart and syncedLevel and r.level == syncedLevel.level then
		r.needsLevelStart = nil
		if syncedLevel.start <= r.startPlayed then
			moveStart(r, syncedLevel.start)
			r.levelStartKnown = true
		end
		notify(false)
	end
end)

---------------------------------------------------------------------------
-- Lifecycle (called by Time To Level)
---------------------------------------------------------------------------
function H.Start()
	if active then return end
	if not (ns.TTL and ns.TTL.IsRunning()) then idleReason = "Time To Level is off" return end
	if not H.IsTracking() then idleReason = "\"Track level history\" is off" return end
	if not historyDB() then idleReason = "saved variables not loaded" return end
	active = true
	buildPatterns()
	for _, event in ipairs(EVENTS) do PathPack.SafeRegisterEvent(eventFrame, event) end
	afkSince = readAFK() and playedNow() or nil
	syncWithCurrent()
	enforceLimits()
end

function H.Stop(reason)
	if active then
		settle()
		breakSession(liveRecord(), playedNow())
		active = false
		eventFrame:UnregisterAllEvents()
	end
	afkSince = nil
	idleReason = reason or (not H.IsTracking() and "\"Track level history\" is off") or "Time To Level is off"
	pendingQuest, lastUnnamed, lastQuest = nil, nil, nil
	notify(true)
end

function H.SetTracking(on)
	ns:SetOption(MODULE_ID, FEATURE_ID, OPTION_KEY, on and true or false)
	if on then H.Start() else H.Stop() end
	notify(true)
end

-- Deletes every record for this character. Recording (if on) continues from the current level.
function H.Clear()
	if not ns.dbLoaded or type(PathPackCharDB) ~= "table" then return end
	local n = #H.GetRecords()
	PathPackCharDB.ttlHistory = { version = HISTORY_VERSION, records = {} }
	pendingQuest, lastUnnamed = nil, nil
	PathPack:Print(("Leveling history cleared (%d level%s)."):format(n, n == 1 and "" or "s"), MODULE_ID)
	if active then syncWithCurrent() end
	notify(true)
end

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
local function estimateSize(value, seen)
	local t = type(value)
	if t == "number" then return 8 end
	if t == "string" then return #value + 3 end
	if t == "boolean" then return 5 end
	if t ~= "table" then return 4 end
	seen = seen or {}
	if seen[value] then return 0 end
	seen[value] = true
	local size = 4
	for k, v in pairs(value) do
		size = size + (type(k) == "string" and (#k + 4) or 8) + estimateSize(v, seen)
	end
	return size
end

local function n(x) return ns.TTL and ns.TTL.FormatNumber(x or 0) or tostring(floor(x or 0)) end

function H.StatusLines()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
	local records = H.GetRecords()
	if active then
		add("Leveling history: recording%s", idleReason and (" (" .. idleReason .. ")") or "")
	else
		add("Leveling history: not recording (%s)", tostring(idleReason))
	end
	local compacted = 0
	for _, r in ipairs(records) do if r.bars then compacted = compacted + 1 end end
	add("Records: %d of max %d (%d compacted to %d bars, the newest %d keep per-minute buckets)",
		#records, MAX_RECORDS, compacted, BARS, KEEP_BUCKETS)
	local r = liveRecord()
	if r then
		local flags = {}
		if r.partial then flags[#flags + 1] = "partial: started mid-level" end
		if r.levelStartKnown then flags[#flags + 1] = "level start from the server" end
		if r.needsLevelStart then flags[#flags + 1] = "waiting for the level start" end
		add("Current record: level %d%s, %s played so far, XP: quests %s, kills %s (rested %s), exploration %s, other %s",
			r.level, #flags > 0 and (" (" .. table.concat(flags, "; ") .. ")") or "",
			Played.FormatDuration(playedNow() - r.startPlayed), n(r.totals.quests), n(r.totals.kills), n(r.restedBonus),
			n(r.totals.exploration), n(r.totals.other))
		add("Current record: %d turn-ins, %d kills, %d quests listed", r.quests.count, r.kills.count, #r.quests.list)
		local tb = H.TimeBreakdown(r)
		if tb then
			local D = Played.FormatDuration
			add("Current record time: quests %s, kills %s, exploration %s, other %s, dead %s, open gap %s, not attributed %s%s",
				D(tb.quests), D(tb.kills), D(tb.exploration), D(tb.other), D(tb.dead), D(tb.open), D(tb.untracked),
				afkSince and " (AFK now)" or "")
		else
			add("Current record time: no time data yet")
		end
	else
		add("Current record: none")
	end
	local exactCount, estimatedCount, noTime = 0, 0, 0
	for _, rec in ipairs(records) do
		if rec.endPlayed then
			local est = estimateFor(rec)
			if est then estimatedCount = estimatedCount + 1 end
			if type(rec.time) == "table" and not est then exactCount = exactCount + 1 end
			if type(rec.time) ~= "table" and not est then noTime = noTime + 1 end
		end
	end
	add("Closed levels' time breakdown: %d exact, %d estimated from the XP timeline (backfill), %d none",
		exactCount, estimatedCount, noTime)
	local off = {}
	for _, kind in ipairs(H.FILTER_KINDS) do if H.IsExcluded(kind) then off[#off + 1] = kind end end
	add("Window filter: %s; dead-time threshold %d min (account-wide)", #off > 0 and ("excluding " .. table.concat(off, ", ")) or "none", H.GetDeadMinutes())
	add("Attribution this session: kills %d (%s XP, rested %s), quests %d (%s XP), exploration %d (%s XP)",
		counters.kills, n(counters.killXP), n(counters.rested), counters.quests, n(counters.questXP),
		counters.exploration, n(counters.explorationXP))
	add("Unnamed XP lines: %d (%d filled a 0-XP turn-in, %d not counted: quest duplicates or other XP); unparsed XP lines: %d",
		counters.unnamed, counters.unnamedPaired, counters.unnamedIgnored, counters.unparsed)
	add("Unattributed (Other) XP this session: %s; moved across a level-up: %s XP; settles: %d",
		n(counters.otherXP), n(counters.moved), counters.settles)
	local sc = counters.secret
	local secretTotal = sc.CHAT_MSG_COMBAT_XP_GAIN + sc.CHAT_MSG_SYSTEM + sc.QUEST_TURNED_IN
	if secretTotal > 0 then
		add("Secret chat values: |cffff4040%d|r (CHAT_MSG_COMBAT_XP_GAIN %d, CHAT_MSG_SYSTEM %d, QUEST_TURNED_IN %d); that XP went to Other",
			secretTotal, sc.CHAT_MSG_COMBAT_XP_GAIN, sc.CHAT_MSG_SYSTEM, sc.QUEST_TURNED_IN)
	else
		add("Secret chat values: none seen")
	end
	if xpPatterns then
		add("XP formats: %d COMBATLOG_XPGAIN_* patterns (%d unnamed); exploration (ERR_ZONE_EXPLORED_XP): %s",
			patternInfo.xp, patternInfo.unnamed, patternInfo.explore and "ok" or "|cffff4040missing|r")
	end
	local db = PathPackCharDB
	if type(db) == "table" then
		add("Saved size (estimate): ttlHistory %.1f KB, ttlRate + played %.1f KB",
			estimateSize(db.ttlHistory) / 1024, (estimateSize(db.ttlRate) + estimateSize(db.played)) / 1024)
	end
	return lines
end
