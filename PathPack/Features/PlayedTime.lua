-- PathPack General: played-time clock (0.5.0). Used by Time To Level (rate model) and the TTL
-- History recorder. Not a feature of its own.
--
-- Clock
--   Played seconds = the last known played total + GetTime() elapsed since it was known.
--   Played time only advances while logged in, so a timestamp in played seconds doesn't move
--   while you're offline. That is what makes the TTL estimate pause instead of decaying.
--   Until the server answers (TIME_PLAYED_MSG), the clock runs from the value saved at the last
--   logout/reload (PathPackCharDB.played), which is the same timeline: offline time adds nothing.
--   With nothing saved (first run), it starts at 0. When the real total arrives, the clock jumps
--   to it, and listeners registered with OnRebase(fn(delta)) shift any played timestamps they
--   stored while the clock was provisional, so durations stay right.
--
-- Request and /played suppression
--   On the first PLAYER_ENTERING_WORLD of a UI session (login or reload), RequestTimePlayed() is
--   called once. Just before that, TIME_PLAYED_MSG is unregistered from every chat frame that has
--   it registered (ChatFrame1..N and CHAT_FRAMES), and re-registered one frame after the reply
--   arrives (or after 10 seconds). Only frame methods are called: no Blizzard function or variable
--   is replaced or written, so Blizzard's chat code isn't tainted. A /played the player types
--   later prints normally. If no chat frame has the event registered (a client whose chat code
--   works differently), nothing is suppressed and the reply prints; status says so.
--
-- Secret values: every TIME_PLAYED_MSG argument is checked with PathPack.IsSecret first.
local _, ns = ...
local PathPack = ns.PathPack

local MODULE_ID = ns.GENERAL_MODULE_ID
local EVENT = "TIME_PLAYED_MSG"
local REQUEST_DELAY = 2        -- seconds after the first PLAYER_ENTERING_WORLD
local RESTORE_TIMEOUT = 10     -- re-register chat frames after this long without a reply
local RESYNC_THRESHOLD = 5     -- later replies (/played) rebase only when the clock is off by more

local Played = {}
ns.Played = Played

local frame = CreateFrame("Frame")
local base, baseAt = nil, nil  -- played total and the GetTime() it was valid at
local source = "none"          -- "none", "saved", "server"
local synced = false
local syncInfo = nil           -- { total, levelTime, at = GetTime(), wall = time(), correction }
local levelStart = nil         -- played timestamp when the current level started (server)
local rebaseListeners, syncListeners = {}, {}

local request = {
	wanted = false,       -- some feature asked for the clock
	requested = false,    -- RequestTimePlayed() was called this session
	pending = false,      -- waiting for our reply
	frames = {},          -- chat frames we unregistered
	unregistered = 0, restored = 0, framesChecked = 0,
	replyWhileSuppressed = false,
	replies = 0, secretReplies = 0,
	err = nil,
}

local function now() return GetTime() end

---------------------------------------------------------------------------
-- Clock
---------------------------------------------------------------------------
-- Played.Now() -> played seconds (provisional until synced; see the header).
function Played.Now()
	if not base then
		if not ns.dbLoaded then return 0 end -- SavedVariables not loaded yet; don't latch a base
		local db = PathPackCharDB
		local saved = type(db) == "table" and type(db.played) == "table" and db.played.total
		if type(saved) == "number" and saved >= 0 then
			base, baseAt, source = saved, now(), "saved"
		else
			base, baseAt, source = 0, now(), "none"
		end
	end
	return base + (now() - baseAt)
end

function Played.IsSynced() return synced end
function Played.GetSource() return source end

-- Played timestamp of the current level's start, from the server's levelTime (nil until synced).
function Played.GetLevelStart() return levelStart end

-- fn(delta): the clock jumped by delta seconds; shift stored played timestamps by delta.
function Played.OnRebase(fn)
	if type(fn) == "function" then rebaseListeners[#rebaseListeners + 1] = fn end
end

-- fn(total, levelTime): the server's played time arrived (each reply, including /played).
function Played.OnSync(fn)
	if type(fn) == "function" then syncListeners[#syncListeners + 1] = fn end
end

-- Saves the clock to PathPackCharDB.played (logout, reload and periodically).
function Played.Save()
	if not ns.dbLoaded or type(PathPackCharDB) ~= "table" then return end
	PathPackCharDB.played = { total = math.floor(Played.Now()), wall = time(), synced = synced or nil }
end

---------------------------------------------------------------------------
-- Chat suppression for our one request
---------------------------------------------------------------------------
local function chatFrames()
	local list, seen = {}, {}
	local function add(f)
		if type(f) == "table" and not seen[f] and f.IsEventRegistered then
			seen[f] = true
			list[#list + 1] = f
		end
	end
	local n = type(NUM_CHAT_WINDOWS) == "number" and NUM_CHAT_WINDOWS or 10
	for i = 1, n do add(_G["ChatFrame" .. i]) end
	if type(CHAT_FRAMES) == "table" then
		for _, name in ipairs(CHAT_FRAMES) do
			if type(name) == "string" then add(_G[name]) end
		end
	end
	return list
end

local function suppress()
	request.frames = {}
	local list = chatFrames()
	request.framesChecked = #list
	for _, f in ipairs(list) do
		local ok, registered = pcall(f.IsEventRegistered, f, EVENT)
		if ok and registered == true and pcall(f.UnregisterEvent, f, EVENT) then
			request.frames[#request.frames + 1] = f
		end
	end
	request.unregistered = #request.frames
end

local function restore()
	local frames = request.frames
	request.frames = {}
	for _, f in ipairs(frames) do
		local ok, registered = pcall(f.IsEventRegistered, f, EVENT)
		if ok and not registered and pcall(f.RegisterEvent, f, EVENT) then
			request.restored = request.restored + 1
		end
	end
end

local function finishRequest()
	if not request.pending then return end
	request.pending = false
	restore()
end

local function doRequest()
	if request.requested then return end
	if type(RequestTimePlayed) ~= "function" then
		request.err = "RequestTimePlayed is missing"
		return
	end
	request.requested, request.pending = true, true
	suppress()
	local ok, err = pcall(RequestTimePlayed)
	if not ok then
		request.err = tostring(err)
		finishRequest()
		return
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(RESTORE_TIMEOUT, function()
			if request.pending then
				request.err = "no reply within " .. RESTORE_TIMEOUT .. "s"
				ns.SafeCall(finishRequest)
			end
		end)
	end
end

-- Played.Want(): a feature needs the server's played time; requests it once per UI session (at
-- the first PLAYER_ENTERING_WORLD, or now if that already happened).
local enteredWorld = false
function Played.Want()
	request.wanted = true
	if enteredWorld and not request.requested then
		if C_Timer and C_Timer.After then
			C_Timer.After(0, function() ns.SafeCall(doRequest) end)
		else
			doRequest()
		end
	end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function onTimePlayed(total, levelTime)
	request.replies = request.replies + 1
	local wasPending = request.pending
	if wasPending then
		request.replyWhileSuppressed = request.unregistered > 0
		-- Put the chat frames back one frame later, after this event has been dispatched.
		if C_Timer and C_Timer.After then
			C_Timer.After(0, function() ns.SafeCall(finishRequest) end)
		else
			finishRequest()
		end
	end
	if PathPack.IsSecret(total) or PathPack.IsSecret(levelTime) or type(total) ~= "number" then
		request.secretReplies = request.secretReplies + 1
		return
	end
	if type(levelTime) ~= "number" or levelTime < 0 or levelTime > total then levelTime = nil end

	local before = Played.Now()
	local delta = total - before
	local first = not synced
	base, baseAt = total, now()
	local oldSource = source
	source, synced = "server", true
	levelStart = levelTime and (total - levelTime) or levelStart
	syncInfo = { total = total, levelTime = levelTime, at = now(), wall = time(), correction = delta, from = oldSource }
	if first or math.abs(delta) > RESYNC_THRESHOLD then
		for i = 1, #rebaseListeners do ns.SafeCall(rebaseListeners[i], delta) end
	end
	for i = 1, #syncListeners do ns.SafeCall(syncListeners[i], total, levelTime) end
	if first then
		PathPack:Debug(("Played time: %ds from TIME_PLAYED_MSG (level %ss); clock corrected by %+.0fs (was %s)."):format(
			total, tostring(levelTime), delta, oldSource), MODULE_ID)
	end
	Played.Save()
end

frame:SetScript("OnEvent", ns.Protect(function(_, event, ...)
	if event == EVENT then
		onTimePlayed(...)
	elseif event == "PLAYER_ENTERING_WORLD" then
		if enteredWorld then return end
		enteredWorld = true
		Played.Now() -- start the clock from the saved value
		if request.wanted and C_Timer and C_Timer.After then
			C_Timer.After(REQUEST_DELAY, function() ns.SafeCall(doRequest) end)
		elseif request.wanted then
			doRequest()
		end
	elseif event == "PLAYER_LOGOUT" then
		if request.pending then finishRequest() end
		Played.Save()
	end
end))
PathPack.SafeRegisterEvent(frame, EVENT)
PathPack.SafeRegisterEvent(frame, "PLAYER_ENTERING_WORLD")
PathPack.SafeRegisterEvent(frame, "PLAYER_LOGOUT")

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
local function duration(seconds)
	seconds = math.floor(seconds or 0)
	local d, h, m = math.floor(seconds / 86400), math.floor(seconds % 86400 / 3600), math.floor(seconds % 3600 / 60)
	if d > 0 then return ("%dd %dh %dm"):format(d, h, m) end
	if h > 0 then return ("%dh %dm"):format(h, m) end
	return ("%dm %ds"):format(m, seconds % 60)
end
Played.FormatDuration = duration

function Played.StatusLines()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
	if synced and syncInfo then
		add("Played time: %s total, from TIME_PLAYED_MSG %ds ago (clock corrected by %+.0fs from %s value)",
			duration(Played.Now()), math.floor(now() - syncInfo.at), syncInfo.correction or 0, tostring(syncInfo.from))
		if levelStart then add("Played this level: %s (level start from the server's levelTime)", duration(Played.Now() - levelStart)) end
	else
		add("Played time: %s, provisional (%s), waiting for TIME_PLAYED_MSG", duration(Played.Now()),
			source == "saved" and "running from the saved clock" or "nothing saved yet")
	end
	if not request.wanted then
		add("Played request: not needed (Time To Level is off)")
	elseif not request.requested then
		add("Played request: not sent yet%s", request.err and (" (" .. request.err .. ")") or "")
	else
		local how
		if request.unregistered == 0 then
			how = ("not suppressed: none of %d chat frames had %s registered, so it printed"):format(request.framesChecked, EVENT)
		elseif request.pending then
			how = ("suppressing: %d chat frame(s) unregistered, waiting for the reply"):format(request.unregistered)
		elseif request.replyWhileSuppressed then
			how = ("suppressed: %d chat frame(s) unregistered, reply arrived, %d re-registered (taint-free: frame methods only)"):format(
				request.unregistered, request.restored)
		else
			how = ("no reply while suppressed; %d of %d chat frame(s) re-registered"):format(request.restored, request.unregistered)
		end
		add("Played request: sent once this session; chat printout %s%s", how, request.err and ("; " .. request.err) or "")
	end
	add("TIME_PLAYED_MSG replies this session: %d%s", request.replies,
		request.secretReplies > 0 and (" (|cffff4040" .. request.secretReplies .. " secret|r)") or "")
	return lines
end
