-- PathPack General: Time To Level (TTL) window.
--
-- A small movable window with one line, "TTL: 1h 23m". Hover it for XP/hour, XP remaining,
-- level progress and rested XP. Purely informational: a plain (non-secure) frame.
--
-- Rate model
--   XP/hour is a time-weighted exponential moving average with a 10 minute half-life, on the
--   played-time clock (Features/PlayedTime.lua, 0.5.0), so time spent logged out doesn't count:
--     rate(now) = ln2/H * sum(gain_i * 2^(-(now - t_i)/H)) / (1 - 2^(-tracked/H))
--   It is kept incrementally: `acc` is the XP gained, decayed to `accTime`. The divisor corrects
--   for a short tracking time: early on the rate is close to a plain average (XP / seconds
--   tracked), and later on old gains fade out. Idle time lowers the rate slowly, because `acc`
--   keeps decaying while the divisor approaches 1.
--   A single gain moves the rate by at most gain * ln2/H per second.
--
-- Persistence (0.5.0)
--   The rate state (acc, its played timestamp, the tracking start, gains, level) is saved to
--   PathPackCharDB.ttlRate on PLAYER_LOGOUT (also on /reload), every 60 seconds and when the feature
--   is switched off, and restored when it starts. All its timestamps are played seconds, so the
--   estimate simply pauses while you're offline. It starts over only if the saved state is more than
--   1 level away from your current level, or more than 7 days old (real time).
--
-- Display
--   TTL = XP remaining / rate. The text is redrawn by a 5 second ticker only, never from an
--   XP event. Between redraws, the shown TTL counts down with real time and eases toward the
--   newly computed value (1 minute half-life). It counts down smoothly between kills, and big
--   gains move it gradually. It snaps to the new value the first time it is shown and after a level-up.
--   "--" is shown until there are at least 2 gains and 60 seconds of tracking.
--
-- Level-ups
--   XP wraps to 0 on a level-up. The leftover XP of the old level is added to the gain, so a
--   level-up is neither lost nor counted as negative. PLAYER_LEVEL_UP and the XP wrap can
--   arrive in either order; both orders are handled.
--
-- Click (0.5.0)
--   A left click on the box (mouse up without a drag) opens or closes the TTL History window.
--
-- Secret values
--   Every UnitXP/UnitXPMax read is checked with PathPack.IsSecret (issecretvalue/canaccessvalue,
--   when present). A secret read is never compared or stored; TTL shows "--" and status reports it.
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme

local MODULE_ID = ns.GENERAL_MODULE_ID
local FEATURE_ID = "timeToLevel"

local HALF_LIFE = 600              -- seconds; rate model
local DISPLAY_HALF_LIFE = 60       -- seconds; how fast the shown TTL eases toward the computed one
local REDRAW_INTERVAL = 5          -- seconds between text redraws
local MIN_GAINS = 2
local MIN_TRACKED = 60             -- seconds
local LEVELUP_GRACE = 3            -- an XP drop this soon before PLAYER_LEVEL_UP is the wrap
local LEVELUP_PENDING_TIMEOUT = 10 -- a pending level-up with no wrap is dropped after this long
local MAX_TTL = 999 * 3600         -- longer than this shows "--"
local SAVE_INTERVAL = 60           -- seconds between rate-state saves
local MAX_SAVED_AGE = 7 * 86400    -- real seconds; an older saved rate starts over
local MAX_LEVEL_DISTANCE = 1       -- a saved rate from further away than this starts over
local CLICK_SLOP = 4               -- px of cursor movement still counted as a click
local LN2 = math.log(2)

local PADDING_X, PADDING_Y = 8, 4
local MIN_WIDTH = 84
local DEFAULT_POINT = { "TOP", "TOP", 0, -140 }

local EVENTS = {
	"PLAYER_XP_UPDATE",
	"PLAYER_LEVEL_UP",
	"PLAYER_ENTERING_WORLD",
	"UPDATE_EXHAUSTION",
	"ENABLE_XP_GAIN",
	"DISABLE_XP_GAIN",
	"PLAYER_LOGOUT",
}

local floor, max, ceil = math.floor, math.max, math.ceil

local eventFrame = CreateFrame("Frame")
local window, ticker
local running = false
local s = {} -- session state, see resetSession
local persist = { state = "not loaded yet", lastSave = nil, saves = 0 } -- rate persistence, for status

local Played = ns.Played
local function playedNow() return Played.Now() end

local function isSecret(value)
	return PathPack.IsSecret(value)
end

---------------------------------------------------------------------------
-- Session state. trackStart and accTime are played seconds; the rest of the timing is GetTime().
---------------------------------------------------------------------------
local function resetSession()
	local now = GetTime()
	local played = playedNow()
	s.trackStart = played
	s.acc, s.accTime = 0, played
	s.gains, s.levelUps = 0, 0
	s.lastXP, s.lastMax, s.lastLevel = nil, nil, nil
	s.curXP, s.curMax = nil, nil
	s.levelUpPendingAt, s.lastWrapAt, s.lastDrop = nil, nil, nil
	s.displayTTL, s.snap, s.lastTick = nil, true, now
	s.text = "--"
	s.reads, s.secretReads, s.secretWhat = 0, 0, nil
	s.readState = "not read yet"
	s.reportedRead = false
	s.atMax, s.maxInfo = false, "not checked"
end

---------------------------------------------------------------------------
-- Reading XP
---------------------------------------------------------------------------
-- Returns xp, maxXP as plain numbers, or nil when unavailable or secret.
local function readXP()
	s.reads = s.reads + 1
	local okXP, xp = pcall(UnitXP, "player")
	local okMax, maxXP = pcall(UnitXPMax, "player")
	if not (okXP and okMax) then
		s.readState = "error (UnitXP/UnitXPMax missing or failed)"
		return nil
	end
	local secretXP, secretMax = isSecret(xp), isSecret(maxXP)
	if secretXP or secretMax then
		s.secretReads = s.secretReads + 1
		s.secretWhat = (secretXP and secretMax) and "UnitXP and UnitXPMax" or (secretXP and "UnitXP" or "UnitXPMax")
		s.readState = "secret"
		if not s.reportedRead then
			s.reportedRead = true
			PathPack:Debug("Time To Level: " .. s.secretWhat .. " returned a secret value; TTL shows --.", MODULE_ID)
		end
		return nil
	end
	if type(xp) ~= "number" or type(maxXP) ~= "number" then
		s.readState = "unavailable (not numbers)"
		return nil
	end
	s.readState = "ok"
	if not s.reportedRead then
		s.reportedRead = true
		PathPack:Debug(("Time To Level: XP readable, not secret (%d / %d)."):format(xp, maxXP), MODULE_ID)
	end
	return xp, maxXP
end

local function readLevel()
	local ok, level = pcall(UnitLevel, "player")
	if ok and not isSecret(level) and type(level) == "number" then return level end
	return nil
end

local function readRested()
	if type(GetXPExhaustion) ~= "function" then return nil end
	local ok, rested = pcall(GetXPExhaustion)
	if ok and not isSecret(rested) and type(rested) == "number" and rested > 0 then return rested end
	return nil
end

---------------------------------------------------------------------------
-- Max level (guarded; first API that says yes wins, like ElvUI's XPIsLevelMax)
---------------------------------------------------------------------------
local function callFlag(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, value = pcall(fn, ...)
	if ok and not isSecret(value) then return value end
	return nil
end

local function maxLevelNumber()
	local getters = {
		{ "GameRulesUtil.GetEffectiveMaxLevelForPlayer", GameRulesUtil and GameRulesUtil.GetEffectiveMaxLevelForPlayer },
		{ "GetMaxLevelForPlayerExpansion", _G.GetMaxLevelForPlayerExpansion },
		{ "GetMaxPlayerLevel", _G.GetMaxPlayerLevel },
	}
	for _, getter in ipairs(getters) do
		local value = callFlag(getter[2])
		if type(value) == "number" and value > 0 then return value, getter[1] end
	end
	if type(MAX_PLAYER_LEVEL) == "number" and MAX_PLAYER_LEVEL > 0 then return MAX_PLAYER_LEVEL, "MAX_PLAYER_LEVEL" end
	return nil
end

-- Returns atMax, description.
local function checkMaxLevel()
	if callFlag(_G.IsXPUserDisabled) == true then return true, "XP gain is turned off (IsXPUserDisabled)" end
	local flags = {
		{ "GameRulesUtil.IsPlayerAtEffectiveMaxLevel", GameRulesUtil and GameRulesUtil.IsPlayerAtEffectiveMaxLevel },
		{ "IsPlayerAtEffectiveMaxLevel", _G.IsPlayerAtEffectiveMaxLevel },
	}
	for _, flag in ipairs(flags) do
		if callFlag(flag[2]) == true then return true, "at max level (" .. flag[1] .. ")" end
	end
	local level = readLevel()
	local maxLevel, source = maxLevelNumber()
	if level and maxLevel then
		local atMax = level >= maxLevel
		return atMax, ("level %d of %d (%s)%s"):format(level, maxLevel, source, atMax and ", at max level" or "")
	end
	return false, "max level unknown (no API answered); window stays shown"
end

---------------------------------------------------------------------------
-- Rate model
---------------------------------------------------------------------------
local function decayTo(now)
	local dt = now - s.accTime
	if dt > 0 then
		s.acc = s.acc * 2 ^ (-dt / HALF_LIFE)
		s.accTime = now
	end
end

local function addGain(amount, now)
	if amount <= 0 then return end
	decayTo(now)
	s.acc = s.acc + amount
	s.gains = s.gains + 1
end

-- Smoothed XP per second.
local function ratePerSecond(now)
	decayTo(now)
	local tracked = now - s.trackStart
	if tracked <= 0 then return 0 end
	local norm = 1 - 2 ^ (-tracked / HALF_LIFE)
	if norm <= 0 then return 0 end
	return s.acc * LN2 / HALF_LIFE / norm
end

local function hasEnoughData(now)
	return s.gains >= MIN_GAINS and (now - s.trackStart) >= MIN_TRACKED
end

---------------------------------------------------------------------------
-- Rate persistence (played time)
---------------------------------------------------------------------------
local function saveRate()
	if not ns.dbLoaded or type(PathPackCharDB) ~= "table" or not s.trackStart then return end
	local played = playedNow()
	decayTo(played)
	local tracked = max(0, played - s.trackStart)
	local level = readLevel() or s.lastLevel
	PathPackCharDB.ttlRate = {
		version = 1,
		acc = s.acc,                   -- XP, decayed to accTime
		accTime = s.accTime,           -- played seconds
		trackStart = s.trackStart,     -- played seconds
		norm = 1 - 2 ^ (-tracked / HALF_LIFE),
		rate = ratePerSecond(played) * 3600, -- XP/hour at save time (for status and readers)
		gains = s.gains,
		levelUps = s.levelUps,
		level = level,
		savedPlayed = played,
		savedWall = time(),
	}
	persist.lastSave = GetTime()
	persist.saves = persist.saves + 1
end

-- Restores the saved rate into the fresh session state, or explains why not (persist.state).
local function restoreRate()
	local saved = ns.dbLoaded and type(PathPackCharDB) == "table" and PathPackCharDB.ttlRate
	if type(saved) ~= "table" or type(saved.acc) ~= "number" or type(saved.accTime) ~= "number"
		or type(saved.trackStart) ~= "number" then
		persist.state = "new (nothing saved yet)"
		return false
	end
	local level = readLevel()
	local age = time() - (tonumber(saved.savedWall) or 0)
	if age > MAX_SAVED_AGE then
		persist.state = ("started over: the saved rate is %.1f days old (limit 7)"):format(age / 86400)
		return false
	end
	if level and type(saved.level) == "number" and math.abs(level - saved.level) > MAX_LEVEL_DISTANCE then
		persist.state = ("started over: saved at level %d, now level %d"):format(saved.level, level)
		return false
	end
	local played = playedNow()
	-- Timestamps can't be in the future; clamp in case the clocks disagree slightly.
	s.acc = max(0, saved.acc)
	s.accTime = math.min(saved.accTime, played)
	s.trackStart = math.min(saved.trackStart, s.accTime)
	s.gains = tonumber(saved.gains) or 0
	s.levelUps = tonumber(saved.levelUps) or 0
	s.snap = true
	persist.state = ("restored: saved at level %s, %s ago (real time), %s played tracked, %s XP/h then"):format(
		tostring(saved.level), Played.FormatDuration(age), Played.FormatDuration(played - s.trackStart),
		tostring(floor(tonumber(saved.rate) or 0)))
	PathPack:Debug("Time To Level: " .. persist.state .. ".", MODULE_ID)
	return true
end

-- The played clock jumped (first server sync): shift our played timestamps along with it.
Played.OnRebase(function(delta)
	if not s.trackStart then return end
	s.trackStart = s.trackStart + delta
	s.accTime = s.accTime + delta
end)

---------------------------------------------------------------------------
-- XP tracking
---------------------------------------------------------------------------
local function creditLevelUp(fromMax, fromXP, toXP, now)
	local leftover = (fromMax and fromXP and fromMax > fromXP) and (fromMax - fromXP) or 0
	addGain(leftover + (toXP or 0), playedNow())
	s.levelUps = s.levelUps + 1
	s.levelUpPendingAt = nil
	s.lastWrapAt = now
	s.snap = true
end

local function updateXP()
	local now = GetTime()
	local xp, maxXP = readXP()
	if not xp then
		s.curXP, s.curMax = nil, nil
		return
	end
	local level = readLevel()

	if s.levelUpPendingAt and now - s.levelUpPendingAt > LEVELUP_PENDING_TIMEOUT then
		s.levelUpPendingAt = nil
	end
	-- UnitLevel went up but the wrap hasn't been credited yet: expect it.
	if level and s.lastLevel and level > s.lastLevel and not s.levelUpPendingAt
		and not (s.lastWrapAt and now - s.lastWrapAt <= LEVELUP_PENDING_TIMEOUT) then
		s.levelUpPendingAt = now
	end

	if s.lastXP then
		if xp > s.lastXP then
			addGain(xp - s.lastXP, playedNow())
		elseif xp < s.lastXP then
			if s.levelUpPendingAt then
				creditLevelUp(s.lastMax, s.lastXP, xp, now)
			else
				-- Not (yet) known to be a level-up: no gain. PLAYER_LEVEL_UP may still claim it.
				s.lastDrop = { at = now, fromXP = s.lastXP, fromMax = s.lastMax, toXP = xp }
			end
		end
	end

	s.lastXP = xp
	-- Keep the old level's max until its wrap has been credited.
	if not s.levelUpPendingAt then s.lastMax = maxXP end
	if level then s.lastLevel = level end
	s.curXP, s.curMax = xp, maxXP
end

local function onLevelUp()
	local now = GetTime()
	local drop = s.lastDrop
	s.lastDrop = nil
	if drop and now - drop.at <= LEVELUP_GRACE then
		-- XP wrapped just before the event arrived.
		creditLevelUp(drop.fromMax, drop.fromXP, drop.toXP, now)
	elseif not (s.lastWrapAt and now - s.lastWrapAt <= LEVELUP_GRACE) then
		s.levelUpPendingAt = now
	end
	updateXP()
end

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------
local function formatTTL(seconds)
	if not seconds or seconds ~= seconds or seconds < 0 or seconds > MAX_TTL then return "--" end
	seconds = floor(seconds + 0.5)
	if seconds >= 3600 then
		return ("%dh %dm"):format(floor(seconds / 3600), floor((seconds % 3600) / 60))
	end
	return ("%dm %ds"):format(floor(seconds / 60), seconds % 60)
end

local function formatNumber(n)
	n = floor(n + 0.5)
	if BreakUpLargeNumbers then
		local ok, text = pcall(BreakUpLargeNumbers, n)
		if ok and type(text) == "string" then return text end
	end
	local text = tostring(n)
	local k
	repeat
		text, k = text:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
	until k == 0
	return text
end

local function colorEscape(r, g, b, a)
	local function byte(v) return floor(max(0, math.min(1, v or 1)) * 255 + 0.5) end
	return ("|c%02x%02x%02x%02x"):format(byte(a), byte(r), byte(g), byte(b))
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function render()
	if not window then return end
	local text = window.text
	text:SetText(colorEscape(Theme:Get("text.secondary")) .. "TTL:|r " .. s.text)
	local width = max(MIN_WIDTH, ceil((text:GetStringWidth() or 0) + PADDING_X * 2))
	local height = ceil((text:GetStringHeight() or 12) + PADDING_Y * 2)
	window:SetSize(width, height)
end

local function applyTheme()
	if not window then return end
	window:ApplyTheme()
	Theme:ApplyFont(window.text, "font.primary")
	window.text:SetTextColor(Theme:Get("text.primary"))
	render()
end

local function addLine(label, value)
	local sr, sg, sb = Theme:Get("text.secondary")
	local pr, pg, pb = Theme:Get("text.primary")
	GameTooltip:AddDoubleLine(label, value, sr, sg, sb, pr, pg, pb)
end

local function fillTooltip(owner)
	if not owner:TooltipsEnabled() then return end -- the window's Tooltips switch (settings > Windows)
	local now = playedNow()
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	local _, centerY = owner:GetCenter()
	local screenHeight = UIParent:GetHeight()
	if centerY and screenHeight and centerY > screenHeight / 2 then
		GameTooltip:SetPoint("TOP", owner, "BOTTOM", 0, -4)
	else
		GameTooltip:SetPoint("BOTTOM", owner, "TOP", 0, 4)
	end

	local pr, pg, pb = Theme:Get("text.primary")
	local sr, sg, sb = Theme:Get("text.secondary")
	GameTooltip:SetText("Time To Level", pr, pg, pb)

	local enough = hasEnoughData(now)
	if enough then
		addLine("XP per hour (smoothed)", formatNumber(ratePerSecond(now) * 3600))
	else
		addLine("XP per hour (smoothed)", "--")
	end
	if s.curXP and s.curMax and s.curMax > 0 then
		addLine("XP remaining", formatNumber(max(0, s.curMax - s.curXP)))
		addLine("Level progress", ("%.1f%%"):format(s.curXP / s.curMax * 100))
	else
		addLine("XP remaining", "--")
		addLine("Level progress", "--")
	end
	local rested = readRested()
	if rested then addLine("Rested", formatNumber(rested)) end

	if s.readState == "secret" then
		GameTooltip:AddLine("Your XP is hidden from addons right now (secret value).", sr, sg, sb, true)
	elseif not enough then
		GameTooltip:AddLine(("Collecting data: %d/%d XP gains, %d/%ds."):format(
			math.min(s.gains, MIN_GAINS), MIN_GAINS, math.min(floor(now - s.trackStart), MIN_TRACKED), MIN_TRACKED), sr, sg, sb, true)
	end
	GameTooltip:AddLine("Drag to move.", sr, sg, sb)
	GameTooltip:AddLine("Click: leveling history", sr, sg, sb)
	GameTooltip:Show()
end

local function refreshTooltip()
	if window and GameTooltip:IsOwned(window) then fillTooltip(window) end
end

local function createWindow()
	-- Background, border, drag, clamp and saved position come from the shared Panel helper.
	local f = ns.Panel:Create({
		key = FEATURE_ID,
		name = "PathPackTimeToLevelFrame",
		defaultPoint = DEFAULT_POINT,
		strata = "MEDIUM",
	})
	f:SetScript("OnEnter", fillTooltip)
	f:SetScript("OnLeave", function() GameTooltip:Hide() end)

	-- Click (mouse up with no drag) toggles the TTL History window; dragging still moves the box.
	f:SetScript("OnMouseDown", function(self, button)
		if button ~= "LeftButton" then return end
		self.clickDragged = false
		self.clickX, self.clickY = GetCursorPosition()
	end)
	f:HookScript("OnDragStart", function(self) self.clickDragged = true end)
	f:SetScript("OnMouseUp", function(self, button)
		if button ~= "LeftButton" or self.clickDragged or not self.clickX then return end
		local x, y = GetCursorPosition()
		local scale = self:GetEffectiveScale() or 1
		local moved = math.abs(x - self.clickX) / scale + math.abs(y - self.clickY) / scale
		self.clickX = nil
		if moved <= CLICK_SLOP and self:IsMouseOver() and ns.TTLHistoryWindow then
			ns.SafeCall(ns.TTLHistoryWindow.Toggle)
		end
	end)

	f.text = f:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.text, "font.primary") -- a FontString needs a font before any SetText
	f.text:SetPoint("CENTER", f, "CENTER", 0, 0)
	f.text:SetJustifyH("CENTER")

	return f
end

local function updateVisibility()
	if not window then return end
	s.atMax, s.maxInfo = checkMaxLevel()
	if running and not s.atMax then
		window:Show()
	else
		if GameTooltip:IsOwned(window) then GameTooltip:Hide() end
		window:Hide()
	end
end

---------------------------------------------------------------------------
-- Ticker: the only place the text is redrawn
---------------------------------------------------------------------------
local function tick()
	if not running then return end
	local now = GetTime()
	local dt = max(0, now - (s.lastTick or now))
	s.lastTick = now
	updateVisibility()
	if not persist.lastSave or now - persist.lastSave >= SAVE_INTERVAL then
		saveRate()
		Played.Save()
	end

	local target
	local played = playedNow()
	if s.curXP and s.curMax and s.curMax > 0 and hasEnoughData(played) then
		local rate = ratePerSecond(played)
		if rate > 0 then target = max(0, s.curMax - s.curXP) / rate end
	end

	if not target then
		s.displayTTL = nil
	elseif not s.displayTTL or s.snap then
		s.displayTTL = target
		s.snap = false
	else
		-- Count down with real time, then ease toward the freshly computed value.
		local shown = max(0, s.displayTTL - dt)
		s.displayTTL = shown + (target - shown) * (1 - 2 ^ (-dt / DISPLAY_HALF_LIFE))
	end

	s.text = formatTTL(s.displayTTL)
	render()
	refreshTooltip()
end

local function safeTick()
	ns.SafeCall(tick)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
eventFrame:SetScript("OnEvent", ns.Protect(function(_, event, unit)
	if not running then return end
	if event == "PLAYER_XP_UPDATE" then
		if unit and unit ~= "player" then return end
		updateXP()
		updateVisibility()
	elseif event == "PLAYER_LEVEL_UP" then
		onLevelUp()
		updateVisibility()
		-- UnitLevel can lag behind the event; check max level again shortly.
		if C_Timer and C_Timer.After then
			C_Timer.After(1, function() if running then ns.SafeCall(updateVisibility) end end)
		end
	elseif event == "PLAYER_ENTERING_WORLD" then
		updateXP()
		updateVisibility()
	elseif event == "ENABLE_XP_GAIN" or event == "DISABLE_XP_GAIN" then
		updateVisibility()
	elseif event == "UPDATE_EXHAUSTION" then
		refreshTooltip()
	elseif event == "PLAYER_LOGOUT" then
		saveRate() -- also runs on /reload
	end
end))

Theme:OnChanged(function()
	if window then applyTheme() end
end)

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
local function getStatus()
	local now = playedNow()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end

	local function addAll(list)
		for _, line in ipairs(list or {}) do lines[#lines + 1] = line end
	end

	if not running then
		add("Window: hidden (feature off)")
		add("Rate state: %s", persist.state)
		addAll(Played.StatusLines())
		if ns.TTLHistory then addAll(ns.TTLHistory.StatusLines()) end
		return lines
	end

	if window and window:IsShown() then
		add("Window: shown")
	else
		add("Window: hidden (%s)", s.atMax and s.maxInfo or "not created")
	end
	add("Max level check: %s", tostring(s.maxInfo))

	local state = ns:GetFrameState(FEATURE_ID)
	if state and state.point then
		add("Position: saved (%s, %.0f, %.0f)", tostring(state.point), state.x or 0, state.y or 0)
	else
		add("Position: default (not moved yet)")
	end

	if s.curXP and s.curMax then
		add("XP: %s / %s", formatNumber(s.curXP), formatNumber(s.curMax))
	else
		add("XP: %s", s.readState)
	end
	add("Smoothed XP/hour: %s%s", formatNumber(ratePerSecond(now) * 3600), hasEnoughData(now) and "" or " (still collecting)")
	add("Samples (XP gains): %d (need %d), level-ups counted: %d", s.gains, MIN_GAINS, s.levelUps)
	add("Played seconds tracked: %d (need %d)", floor(now - s.trackStart), MIN_TRACKED)
	add("Rate state: %s", persist.state)
	if persist.lastSave then
		add("Rate state saved: %d times, last %ds ago (PathPackCharDB.ttlRate)", persist.saves, floor(GetTime() - persist.lastSave))
	end
	add("TTL text: %s", s.text)

	local api = type(issecretvalue) == "function" and "issecretvalue present" or "issecretvalue missing"
	if s.secretReads > 0 then
		add("XP values secret: |cffff4040yes|r, %d of %d reads (%s; %s)", s.secretReads, s.reads, tostring(s.secretWhat), api)
	else
		add("XP values secret: no, %d reads checked (%s)", s.reads, api)
	end
	addAll(Played.StatusLines())
	if ns.TTLHistory then addAll(ns.TTLHistory.StatusLines()) end
	return lines
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local function onEnable()
	running = true
	resetSession()
	restoreRate()
	Played.Want() -- one RequestTimePlayed() per UI session, chat printout suppressed
	if not window then window = createWindow() end
	window:RestorePosition()
	applyTheme()

	for _, event in ipairs(EVENTS) do
		PathPack.SafeRegisterEvent(eventFrame, event)
	end

	updateXP() -- baseline; gains are counted from here
	updateVisibility()
	render()

	if ticker then ticker:Cancel() end
	if C_Timer and C_Timer.NewTicker then
		ticker = C_Timer.NewTicker(REDRAW_INTERVAL, safeTick)
	else
		-- Fallback for clients without C_Timer.NewTicker: same interval via OnUpdate.
		local elapsed = 0
		eventFrame:SetScript("OnUpdate", function(_, delta)
			elapsed = elapsed + delta
			if elapsed >= REDRAW_INTERVAL then
				elapsed = 0
				safeTick()
			end
		end)
		ticker = { Cancel = function() eventFrame:SetScript("OnUpdate", nil) end }
	end
	if ns.TTLHistory then ns.TTLHistory.Start() end
end

local function onDisable()
	saveRate()
	running = false
	if ns.TTLHistory then ns.TTLHistory.Stop() end
	eventFrame:UnregisterAllEvents()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
	if window then
		if GameTooltip:IsOwned(window) then GameTooltip:Hide() end
		window:Hide()
	end
end

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Time To Level",
	description = "A small movable window showing how long until your next level, based on your recent XP rate (played time, kept across sessions). Hover it for XP per hour, XP remaining and rested XP. Drag it to move it; click it for your leveling history. Hidden at max level.",
	defaultEnabled = true,
	-- Settings page: the LEVELING HISTORY section (built by Features/TTLHistoryWindow.lua).
	pageExtra = function(page, kit)
		if ns.TTLHistorySettings then return ns.TTLHistorySettings(page, kit) end
	end,
	OnEnable = onEnable,
	OnDisable = onDisable,
	GetStatus = getStatus,
})

ns.Panel:Describe(FEATURE_ID, {
	title = "Time To Level",
	order = 20,
	isShown = function() return PathPack:IsFeatureEnabled(MODULE_ID, FEATURE_ID) end,
	setShown = function(show) PathPack:SetFeatureEnabled(MODULE_ID, FEATURE_ID, show) end,
})

---------------------------------------------------------------------------
-- Read-only view for the TTL History window (0.5.0, internal)
---------------------------------------------------------------------------
ns.TTL = {
	IsRunning = function() return running end,
	IsAtMax = function() return s.atMax == true end,
	-- Smoothed XP/hour, or nil while there isn't enough data.
	GetRatePerHour = function()
		if not running or not s.trackStart then return nil end
		local played = playedNow()
		if not hasEnoughData(played) then return nil end
		return ratePerSecond(played) * 3600
	end,
	-- Shown TTL in seconds (nil while "--") and its text.
	GetTTL = function() return running and s.displayTTL or nil, running and s.text or "--" end,
	GetXP = function() return s.curXP, s.curMax end,
	GetLevel = readLevel,
	FormatTTL = formatTTL,
	FormatNumber = formatNumber,
}
