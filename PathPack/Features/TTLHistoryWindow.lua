-- PathPack General: TTL History window (0.5.0) and the LEVELING HISTORY section of the Time To
-- Level settings page. Data comes from Features/TTLHistory.lua.
--
-- Layout (520 x 380, a Panel with key "ttlHistory"; drag it by its 24px header; Escape closes it):
--   header   24px: round "PP" mark, "TTL History", "<Race> <Class> · this character", close button
--   summary  46px: three columns with 1px dividers: level + TTL, average played per level (last 5
--                  completed levels), smoothed XP/hour
--   legend   22px: toggle chips Quests, Kills, Exploration, Other, Rested bonus, Dead time (xp.* theme
--                  tokens) and a "Reset" link while any chip is off. A chip that's off is dimmed and
--                  struck through, and its type is left out of everything in the window: each row's
--                  Played and XP/h, the sparkline bars, the Sources bars and the summary strip (which
--                  then shows a FILTERED tag). Saved account-wide (PathPackDB.ttlHistory.exclude, see
--                  TTLHistory.lua). At least one of the four XP types stays on.
--   columns  18px: Level | Played | XP/h | XP over the level | Sources
--   list         : one 38px row per level, newest first, the live level on top. Mouse wheel or the
--                  slim scrollbar scrolls it. Rows are pooled: only the visible ones exist.
--     sparkline: 45 bars (3px + 1px gap), height = that slice's XP, color = its dominant source;
--                a live row shows the slots still to play as 1px stubs.
--     sources  : a 6px XP-share bar (quests / kills, rested bonus as its own segment / exploration /
--                other) over a 3px TIME-share bar (played time per type, dead time in xp.dead gray;
--                time not attributed yet stays empty). Levels recorded before time tracking use the
--                breakdown estimated from their XP timeline (TTLHistory.lua, "Backfill"), which works
--                like recorded data everywhere (Played, XP/h, chips, threshold, summary); their Played
--                value gets a small "est." tag. Only a level with no XP timeline at all has no time
--                bar ("—"). Hover it for XP, % of XP, time and % of time per type.
-- Hover a row for its breakdown and detected sessions, or a single bar for that slice.
-- The level column reads "58 › 59": U+203A is in Expressway, U+2192 (→) isn't.
-- Plain frames only (never secure), so it can be opened, moved and closed in combat.
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme
local Panel = ns.Panel
local H = ns.TTLHistory
local Played = ns.Played

local KEY = "ttlHistory"
local FRAME_NAME = "PathPackTTLHistoryFrame"
local WIDTH, HEIGHT = 520, 380
local HEADER_H, SUMMARY_H, LEGEND_H, COLHEAD_H = 24, 46, 22, 18
local ROW_H = 38
local PAD = 10
local SCROLL_W = 3
local BARS = H.BARS
local BAR_W, BAR_STEP, BAR_MAX_H = 3, 4, 24
local SPARK_W = BARS * BAR_STEP
local X_LEVEL, X_PLAYED, X_XPH, X_SPARK = PAD, PAD + 70, PAD + 70 + 52 + 6, PAD + 70 + 52 + 6 + 46 + 8
local X_SOURCES = X_SPARK + SPARK_W + 12
local LIST_TOP = HEADER_H + SUMMARY_H + LEGEND_H + COLHEAD_H
local REFRESH_INTERVAL = 5
local MEDIA = "Interface\\AddOns\\PathPack\\Media\\"
local WHITE = "Interface\\Buttons\\WHITE8X8"

local SOURCE_ORDER = { "quests", "kills", "exploration", "other", "rested" }
local CHIP_ORDER = { "quests", "kills", "exploration", "other", "rested", "dead" }
local TIME_ORDER = { "quests", "kills", "exploration", "other", "dead" }
local SOURCE_TOKEN = { quests = "xp.quests", kills = "xp.kills", exploration = "xp.exploration", other = "xp.other", rested = "xp.rested", dead = "xp.dead" }
local SOURCE_NAME = { quests = "Quests", kills = "Kills", exploration = "Exploration", other = "Other", rested = "Rested bonus", dead = "Dead time" }
local CHIP_GAP = 12
local XP_BAR_H, TIME_BAR_H = 6, 3

local floor, max, min = math.floor, math.max, math.min

local window
local rows = {}
local items = {}
local offset = 0
local ticker
local arrow = "\226\128\186" -- U+203A SINGLE RIGHT-POINTING ANGLE QUOTATION MARK (Expressway has it; it lacks U+2192)
local ex = {} -- [kind] = true while that chip is off (copied from the saved filter on every refresh)
local texts, textures = {}, {}
local refresh -- forward

---------------------------------------------------------------------------
-- Styling (re-run on theme change)
---------------------------------------------------------------------------
local function styleText(fs)
	local _, size = Theme:Get("font.primary")
	Theme:ApplyFont(fs, "font.primary", fs.ppSize - (type(size) == "number" and size or 12))
	local r, g, b, a = Theme:Get(fs.ppToken)
	fs:SetTextColor(r, g, b, a)
	if fs.ppBold then
		fs:SetShadowColor(r, g, b, 0.75) -- faux semibold, like the settings window
		fs:SetShadowOffset(1, 0)
	else
		fs:SetShadowColor(0, 0, 0, 0)
		fs:SetShadowOffset(0, 0)
	end
end

local function newText(parent, px, token, bold)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	fs.ppSize, fs.ppToken, fs.ppBold = px, token or "text.primary", bold and true or false
	styleText(fs)
	fs:SetJustifyH("LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	texts[#texts + 1] = fs
	return fs
end

local function colorTex(tex, token)
	tex.ppToken = token
	tex:SetColorTexture(Theme:Get(token))
	textures[#textures + 1] = tex
	return tex
end

local function restyle()
	for _, fs in ipairs(texts) do styleText(fs) end
	for _, tex in ipairs(textures) do
		if tex.ppTint then
			tex:SetVertexColor(Theme:Get(tex.ppToken))
		else
			tex:SetColorTexture(Theme:Get(tex.ppToken))
		end
	end
end

local function hexOf(token)
	local r, g, b = Theme:Get(token)
	return ("|cff%02x%02x%02x"):format(floor((r or 1) * 255 + 0.5), floor((g or 1) * 255 + 0.5), floor((b or 1) * 255 + 0.5))
end

local function swatch(token)
	local r, g, b = Theme:Get(token)
	return ("|T%s:8:8:0:0:8:8:0:8:0:8:%d:%d:%d|t "):format(WHITE, floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
end

---------------------------------------------------------------------------
-- Formatting
---------------------------------------------------------------------------
local function fmtPlayed(seconds)
	seconds = floor((seconds or 0) + 0.5)
	if seconds >= 3600 then return ("%dh %02dm"):format(floor(seconds / 3600), floor(seconds % 3600 / 60)) end
	if seconds >= 60 then return ("%dm"):format(floor(seconds / 60)) end
	return "<1m"
end

local function fmtK(n)
	n = n or 0
	if n < 1000 then return tostring(floor(n + 0.5)) end
	local v = n / 1000
	if v >= 100 then return ("%dk"):format(floor(v + 0.5)) end
	local text = ("%.1f"):format(v):gsub("%.0$", "")
	return text .. "k"
end

local function fmtNum(n)
	return ns.TTL and ns.TTL.FormatNumber(n or 0) or tostring(floor((n or 0) + 0.5))
end

local function clockText(seconds)
	seconds = floor(seconds or 0)
	return ("%d:%02d"):format(floor(seconds / 3600), floor(seconds % 3600 / 60))
end

local function playedNow() return Played.Now() end

local function levelLabel(r)
	return ("%d %s %d"):format(r.level, arrow, r.level + 1)
end

local function updateExclusions()
	ex = {}
	for _, kind in ipairs(CHIP_ORDER) do ex[kind] = H.IsExcluded(kind) or nil end
end

-- Played seconds shown for a record: minus excluded time when it has time data.
local function shownDuration(f)
	return f.timeKnown and f.duration or f.rawDuration
end

-- Average XP/hour over the level (played time, after the filter), or nil when too short.
local function levelRate(r, now, f)
	f = f or H.Filtered(r, now)
	local duration = shownDuration(f)
	if duration < 60 then return nil end
	local xp
	if r.endPlayed and r.xpToLevel and not r.gap then
		xp = (r.partial and not r.levelStartKnown) and (r.xpToLevel - (r.startXP or 0)) or r.xpToLevel
	else
		xp = H.TotalOf(r) + ((r.partial and r.levelStartKnown) and (r.startXP or 0) or 0)
	end
	return max(0, xp - f.excludedXP) / duration * 3600
end

-- A bar's (or bucket's) XP per source after the filter: quests, kills, exploration, other.
local function includedParts(b)
	local q = ex.quests and 0 or b[1]
	local k = ex.kills and 0 or (b[2] - (ex.rested and (b[5] or 0) or 0))
	local e = ex.exploration and 0 or b[3]
	local o = ex.other and 0 or b[4]
	return max(0, q), max(0, k), max(0, e), max(0, o)
end

local function topZone(r)
	local best, bestXP
	for zone, xp in pairs(r.kills and r.kills.zones or {}) do
		if not bestXP or xp > bestXP then best, bestXP = zone, xp end
	end
	return best
end

local function sessionText(sess)
	if sess.kind == "grind" then
		local rate = sess.duration > 0 and sess.xp / sess.duration * 3600 or 0
		return ("Grinding session: %s in %s, %s XP/h"):format(fmtPlayed(sess.duration), tostring(sess.zone), fmtK(rate))
	end
	return ("Quest turn-in burst: %d quests in %s"):format(sess.count, fmtPlayed(sess.duration))
end

-- Projected played span of the live level (elapsed + TTL), for the future stubs.
local function projectedSpan(r, now)
	local ttl = ns.TTL and ns.TTL.GetTTL()
	if type(ttl) == "number" and ttl > 0 then return (now - r.startPlayed) + ttl end
	return nil
end

---------------------------------------------------------------------------
-- Tooltip dividers (1px lines drawn on GameTooltip spacer lines; hidden on leave)
---------------------------------------------------------------------------
local dividers, dividerLines = {}, {}

local function hideDividers()
	for _, tex in ipairs(dividers) do tex:Hide() end
	dividerLines = {}
end

local function addDivider()
	GameTooltip:AddLine(" ")
	dividerLines[#dividerLines + 1] = GameTooltip:NumLines()
end

local function showTooltip()
	GameTooltip:Show()
	for i, line in ipairs(dividerLines) do
		local fs = _G["GameTooltipTextLeft" .. line]
		if fs then
			local tex = dividers[i]
			if not tex then
				tex = GameTooltip:CreateTexture(nil, "ARTWORK")
				tex:SetHeight(1)
				dividers[i] = tex
			end
			tex:SetColorTexture(1, 1, 1, 0.14)
			tex:ClearAllPoints()
			tex:SetPoint("LEFT", fs, "LEFT", 0, 0)
			tex:SetPoint("RIGHT", GameTooltip, "RIGHT", -10, 0)
			tex:Show()
		end
	end
end

local function hideTooltip()
	hideDividers()
	GameTooltip:Hide()
end

local function tooltipsOn() return Panel:TooltipsEnabled(KEY) end

local function secondaryLine(text)
	local r, g, b = Theme:Get("text.secondary")
	GameTooltip:AddLine(text, r, g, b, true)
end

local function primaryLine(text)
	local r, g, b = Theme:Get("text.primary")
	GameTooltip:AddLine(text, r, g, b, true)
end

---------------------------------------------------------------------------
-- Row tooltip
---------------------------------------------------------------------------
local function rowTooltip(row)
	local r = row.record
	if not (r and tooltipsOn()) then return end
	local now = playedNow()
	hideDividers()
	GameTooltip:SetOwner(row, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", 10, 0)
	local pr, pg, pb = Theme:Get("text.primary")
	-- The tooltip font may not be Expressway, so no special arrow glyph here.
	GameTooltip:SetText(("Level %d to %d"):format(r.level, r.level + 1), pr, pg, pb)
	local f = H.Filtered(r, now)
	local rate = levelRate(r, now, f)
	local filtered = H.IsFiltered()
	secondaryLine(("%s played%s · %s XP/h%s"):format(fmtPlayed(shownDuration(f)), r.endPlayed and "" or " so far",
		rate and fmtK(rate) or "--", filtered and " (filtered)" or ""))
	if filtered and H.IsTimeFiltered() and not f.timeKnown then
		secondaryLine("No time breakdown for this level (recorded before time tracking, with no XP timeline), so its played time isn't filtered.")
	end
	if r.partial then
		secondaryLine(r.levelStartKnown and "Partial: started mid-level (played time covers the whole level)"
			or "Partial: started mid-level")
	end
	if r.gap then secondaryLine("Closed without seeing the level-up (not recording at the time)") end

	addDivider()
	local total = f.xpTotal
	if H.TotalOf(r) <= 0 then
		secondaryLine("No XP recorded yet.")
	else
		local function pct(v) return total > 0 and floor(v / total * 100 + 0.5) or 0 end
		local function excludedLine(source)
			secondaryLine(("%s%s: excluded"):format(swatch(SOURCE_TOKEN[source]), SOURCE_NAME[source]))
		end
		local q = r.quests or {}
		local extra = ""
		if (q.count or 0) > 0 then
			extra = (" (%d turn-in%s"):format(q.count, q.count == 1 and "" or "s")
			if q.biggest then extra = extra .. (", biggest: '%s' +%s"):format(tostring(q.biggest.name), fmtNum(q.biggest.xp)) end
			extra = extra .. ")"
		end
		if ex.quests then excludedLine("quests") else
			primaryLine(("%sQuests %d%%%s"):format(swatch("xp.quests"), pct(f.xp.quests), extra))
		end
		local kills = r.kills or {}
		extra = ""
		if (kills.count or 0) > 0 then
			local zone = topZone(r)
			extra = (" (%d kill%s%s)"):format(kills.count, kills.count == 1 and "" or "s", zone and (", mostly " .. zone) or "")
		end
		if ex.kills then excludedLine("kills") else
			primaryLine(("%sKills %d%%%s"):format(swatch("xp.kills"), pct(f.xp.kills), extra))
		end
		if ex.exploration then excludedLine("exploration") else
			primaryLine(("%sExploration %d%%"):format(swatch("xp.exploration"), pct(f.xp.exploration)))
		end
		if ex.other then excludedLine("other") else
			primaryLine(("%sOther %d%%"):format(swatch("xp.other"), pct(f.xp.other)))
		end
		if ex.rested or ex.kills then excludedLine("rested") else
			primaryLine(("%sRested bonus +%s"):format(swatch("xp.rested"), fmtNum(f.xp.rested)))
		end
	end

	addDivider()
	secondaryLine("DETECTED SESSIONS")
	local sessions = H.DetectSessions(r)
	if #sessions == 0 then
		secondaryLine("None yet (grinding: 10+ min of kills in one zone; burst: 3+ turn-ins within 5 min)")
	else
		for _, sess in ipairs(sessions) do primaryLine(sessionText(sess)) end
	end
	showTooltip()
end

---------------------------------------------------------------------------
-- Bar tooltip
---------------------------------------------------------------------------
local function barTooltip(row, index)
	local r = row.record
	if not (r and tooltipsOn()) then return end
	local slice = (row.span or 0) / BARS
	local t0 = (index - 1) * slice
	local b = row.bars and row.bars[index]
	hideDividers()
	GameTooltip:SetOwner(row.spark, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("BOTTOMLEFT", row.spark, "TOPLEFT", (index - 1) * BAR_STEP - 8, 6)
	local widthText = slice >= 60 and ("%d min"):format(floor(slice / 60 + 0.5)) or ("%d s"):format(floor(slice + 0.5))
	local pr, pg, pb = Theme:Get("text.primary")
	GameTooltip:SetText(("Bucket at %s into the level (%s)"):format(clockText(t0), widthText), pr, pg, pb)
	if index > (row.past or BARS) then
		secondaryLine("Not played yet.")
		showTooltip()
		return
	end
	local q, k, e, o = 0, 0, 0, 0
	if b then q, k, e, o = includedParts(b) end
	local total = q + k + e + o
	if total <= 0 then
		secondaryLine(H.IsFiltered() and "No XP of the included types in this slice." or "No XP in this slice.")
		showTooltip()
		return
	end
	local values = { quests = q, kills = k, exploration = e, other = o,
		rested = (ex.rested or ex.kills) and 0 or (b[5] or 0) }
	for _, source in ipairs(SOURCE_ORDER) do
		local value = values[source] or 0
		if value >= 0.5 then
			primaryLine(("%s%s +%s"):format(swatch(SOURCE_TOKEN[source]), SOURCE_NAME[source], fmtNum(value)))
		end
	end
	-- Quests turned in during this slice.
	local quests = {}
	local t1 = t0 + slice
	for _, q in ipairs(r.quests and r.quests.list or {}) do
		local at = q.t - r.startPlayed
		if at >= t0 and (at < t1 or (index == BARS and at <= t1)) then quests[#quests + 1] = q end
	end
	local share = q / total
	if #quests > 0 and share >= 0.4 then
		addDivider()
		local first, last, biggest = quests[1].t, quests[1].t, quests[1]
		for _, q in ipairs(quests) do
			first, last = min(first, q.t), max(last, q.t)
			if (q.x or 0) > (biggest.x or 0) then biggest = q end
		end
		if #quests == 1 then
			primaryLine(("+%s XP · 1 quest"):format(fmtNum(total)))
		else
			primaryLine(("+%s XP · %d quests in %s"):format(fmtNum(total), #quests, fmtPlayed(last - first)))
		end
		primaryLine(("Biggest: '%s' +%s"):format(tostring(biggest.n), fmtNum(biggest.x or 0)))
		secondaryLine(("Quest XP is %d%% of this bucket"):format(floor(share * 100 + 0.5)))
	else
		secondaryLine(("+%s XP"):format(fmtNum(total)))
	end
	showTooltip()
end

---------------------------------------------------------------------------
-- Sources tooltip: XP, % of XP, time, % of time per type
---------------------------------------------------------------------------
local function sourcesTooltip(row)
	local r = row.record
	if not (r and tooltipsOn()) then return end
	local now = playedNow()
	local f = H.Filtered(r, now)
	local tb = f.time
	hideDividers()
	GameTooltip:SetOwner(row.src, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	GameTooltip:SetPoint("TOPLEFT", row, "TOPRIGHT", 10, 0)
	local pr, pg, pb = Theme:Get("text.primary")
	GameTooltip:SetText(("Sources, level %d to %d"):format(r.level, r.level + 1), pr, pg, pb)
	local played = shownDuration(f)
	secondaryLine(("XP (share of %s XP) · played time (share of %s)%s"):format(fmtNum(f.xpTotal), fmtPlayed(played),
		H.IsFiltered() and ", filtered" or ""))
	addDivider()
	local function xpPart(v)
		return ("%s XP (%d%%)"):format(fmtNum(v), f.xpTotal > 0 and floor(v / f.xpTotal * 100 + 0.5) or 0)
	end
	local function timePart(v)
		if not tb then return "\226\128\148" end -- em dash: no time data for this record
		return ("%s (%d%%)"):format(fmtPlayed(v), played > 0 and floor(v / played * 100 + 0.5) or 0)
	end
	for _, source in ipairs(H.XP_TYPES) do
		local name = swatch(SOURCE_TOKEN[source]) .. SOURCE_NAME[source]
		if ex[source] then
			secondaryLine(name .. ": excluded")
		else
			primaryLine(("%s: %s · %s"):format(name, xpPart(f.xp[source]), timePart(tb and tb[source] or 0)))
		end
	end
	local restedName = swatch(SOURCE_TOKEN.rested) .. SOURCE_NAME.rested
	if ex.rested or ex.kills then
		secondaryLine(restedName .. ": excluded")
	else
		primaryLine(("%s: %s, part of Kills (no time of its own)"):format(restedName, xpPart(f.xp.rested)))
	end
	local deadName = swatch(SOURCE_TOKEN.dead) .. SOURCE_NAME.dead
	if ex.dead then
		secondaryLine(deadName .. ": excluded")
	else
		primaryLine(("%s: %s"):format(deadName, timePart(tb and tb.dead or 0)))
	end
	addDivider()
	if not tb then
		secondaryLine("No time breakdown: this level was recorded before time tracking and has no XP timeline.")
	else
		if tb.estimated then
			-- U+00B1 is in every client font (Latin-1); the tooltip font may not be Expressway.
			secondaryLine("Time breakdown estimated from the level's XP timeline (\194\177" .. "1 slice)")
		end
		if tb.open > 0 then secondaryLine(("Current gap: %s, not attributed yet."):format(fmtPlayed(tb.open))) end
		if tb.untracked >= 30 then
			secondaryLine(("Not attributed: %s (before %s started)."):format(fmtPlayed(tb.untracked),
				tb.estimated and "recording" or "time tracking"))
		end
		secondaryLine(("Dead time: gaps of %d+ min between XP, time flagged AFK, and time from the last XP to logout."):format(H.GetDeadMinutes()))
	end
	showTooltip()
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function setHover(row, on)
	row.hovered = on
	row.hover:SetShown(on)
	if on then
		row.edge:SetAlpha(1)
		row.edge:Show()
	elseif row.isLive then
		row.edge:SetAlpha(0.35)
		row.edge:Show()
	else
		row.edge:Hide()
	end
end

local function scrollBy(delta)
	offset = offset - delta * ROW_H
	refresh(true)
end

local function placeOutline(row, index)
	local o = row.outline
	if not index then
		for _, t in ipairs(o) do t:Hide() end
		return
	end
	local bar = row.barTex[index]
	local h = max(1, bar:IsShown() and bar:GetHeight() or 1)
	local x = (index - 1) * BAR_STEP
	-- top, bottom, left, right
	o[1]:SetPoint("BOTTOMLEFT", row.spark, "BOTTOMLEFT", x - 1, 1 + h); o[1]:SetSize(BAR_W + 2, 1)
	o[2]:SetPoint("BOTTOMLEFT", row.spark, "BOTTOMLEFT", x - 1, 0); o[2]:SetSize(BAR_W + 2, 1)
	o[3]:SetPoint("BOTTOMLEFT", row.spark, "BOTTOMLEFT", x - 1, 0); o[3]:SetSize(1, h + 2)
	o[4]:SetPoint("BOTTOMLEFT", row.spark, "BOTTOMLEFT", x + BAR_W, 0); o[4]:SetSize(1, h + 2)
	for _, t in ipairs(o) do t:Show() end
end

local function sparkUpdate(spark)
	local row = spark.row
	local left = spark:GetLeft()
	if not left then return end
	local x = GetCursorPosition() / (spark:GetEffectiveScale() or 1) - left
	local index = min(BARS, max(1, floor(x / BAR_STEP) + 1))
	if index ~= spark.hoverIndex then
		spark.hoverIndex = index
		placeOutline(row, index)
		barTooltip(row, index)
	end
end

local function createRow(list)
	local row = CreateFrame("Button", nil, list)
	row:SetHeight(ROW_H)
	row:EnableMouseWheel(true)
	row:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)

	row.hover = colorTex(row:CreateTexture(nil, "BACKGROUND"), "accent.soft")
	row.hover:SetAllPoints(row)
	row.hover:Hide()
	row.edge = colorTex(row:CreateTexture(nil, "ARTWORK"), "accent")
	row.edge:SetPoint("TOPLEFT"); row.edge:SetPoint("BOTTOMLEFT"); row.edge:SetWidth(2)
	row.edge:Hide()
	row.line = colorTex(row:CreateTexture(nil, "BACKGROUND", nil, 1), "row.line")
	row.line:SetPoint("BOTTOMLEFT"); row.line:SetPoint("BOTTOMRIGHT"); row.line:SetHeight(1)

	row.level = newText(row, 12, "text.primary", true)
	row.liveDot = row:CreateTexture(nil, "OVERLAY")
	row.liveDot:SetTexture(MEDIA .. "Circle")
	row.liveDot:SetSize(5, 5)
	row.liveDot.ppTint, row.liveDot.ppToken = true, "accent"
	row.liveDot:SetVertexColor(Theme:Get("accent"))
	textures[#textures + 1] = row.liveDot
	row.liveText = newText(row, 9, "accent", true)
	row.liveText:SetText("LIVE")
	row.liveText:SetPoint("LEFT", row.liveDot, "RIGHT", 3, 0)
	row.partialText = newText(row, 10, "text.secondary")

	row.played = newText(row, 12, "text.primary")
	row.played:SetWidth(52)
	-- "est.": the level's time breakdown is estimated (shown under Played, like "(partial)" under Level)
	row.estTag = newText(row, 9, "text.secondary")
	row.estTag:SetText("est.")
	row.estTag:SetPoint("TOPLEFT", row, "TOPLEFT", X_PLAYED, -22)
	row.estTag:Hide()
	row.xph = newText(row, 12, "text.primary")
	row.xph:SetPoint("LEFT", row, "LEFT", X_XPH, 0)
	row.xph:SetWidth(46)

	-- Sparkline
	local spark = CreateFrame("Frame", nil, row)
	spark:SetSize(SPARK_W, BAR_MAX_H + 2)
	spark:SetPoint("LEFT", row, "LEFT", X_SPARK, 0)
	spark:EnableMouse(true)
	spark:EnableMouseWheel(true)
	spark:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
	spark.row = row
	spark.base = colorTex(spark:CreateTexture(nil, "BORDER"), "row.line")
	spark.base:SetPoint("BOTTOMLEFT"); spark.base:SetPoint("BOTTOMRIGHT"); spark.base:SetHeight(1)
	row.barTex = {}
	for i = 1, BARS do
		local t = spark:CreateTexture(nil, "ARTWORK")
		t:SetWidth(BAR_W)
		t:SetPoint("BOTTOMLEFT", spark, "BOTTOMLEFT", (i - 1) * BAR_STEP, 1)
		t:Hide()
		row.barTex[i] = t
	end
	row.outline = {}
	for i = 1, 4 do
		local t = spark:CreateTexture(nil, "OVERLAY")
		t:SetColorTexture(1, 1, 1, 1)
		t:Hide()
		row.outline[i] = t
	end
	spark:SetScript("OnEnter", function(self)
		setHover(row, true)
		self.hoverIndex = nil
		self:SetScript("OnUpdate", sparkUpdate)
	end)
	spark:SetScript("OnLeave", function(self)
		self:SetScript("OnUpdate", nil)
		self.hoverIndex = nil
		placeOutline(row, nil)
		hideTooltip()
		if row:IsMouseOver() then
			rowTooltip(row)
		else
			setHover(row, false)
		end
	end)
	row.spark = spark

	-- Sources bar
	local src = CreateFrame("Frame", nil, row)
	src:SetHeight(XP_BAR_H + 1 + TIME_BAR_H)
	src:SetPoint("LEFT", row, "LEFT", X_SOURCES, 0)
	src:SetPoint("RIGHT", row, "RIGHT", -PAD, 0)
	src:EnableMouse(true)
	src:EnableMouseWheel(true)
	src:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
	src.bg = colorTex(src:CreateTexture(nil, "BACKGROUND"), "field")
	src.bg:SetPoint("TOPLEFT"); src.bg:SetPoint("TOPRIGHT"); src.bg:SetHeight(XP_BAR_H)
	src.timeBg = colorTex(src:CreateTexture(nil, "BACKGROUND"), "field")
	src.timeBg:SetPoint("BOTTOMLEFT"); src.timeBg:SetPoint("BOTTOMRIGHT"); src.timeBg:SetHeight(TIME_BAR_H)
	src.segs = {}
	for i = 1, #SOURCE_ORDER do
		local t = src:CreateTexture(nil, "ARTWORK")
		t:SetHeight(XP_BAR_H)
		t:Hide()
		src.segs[i] = t
	end
	src.timeSegs = {}
	for i = 1, #TIME_ORDER do
		local t = src:CreateTexture(nil, "ARTWORK")
		t:SetHeight(TIME_BAR_H)
		t:Hide()
		src.timeSegs[i] = t
	end
	src:SetScript("OnEnter", function()
		setHover(row, true)
		sourcesTooltip(row)
	end)
	src:SetScript("OnLeave", function()
		hideTooltip()
		if row:IsMouseOver() then
			rowTooltip(row)
		else
			setHover(row, false)
		end
	end)
	row.src = src

	row:SetScript("OnEnter", function(self)
		setHover(self, true)
		rowTooltip(self)
	end)
	row:SetScript("OnLeave", function(self)
		if not self:IsMouseOver() then setHover(self, false) end
		if not (self.spark:IsMouseOver() or self.src:IsMouseOver()) then hideTooltip() end
	end)
	return row
end

-- Text size change without re-registering (rows reuse their FontStrings).
local function setTextSize(fs, px)
	if fs.ppSize ~= px then
		fs.ppSize = px
		styleText(fs)
	end
end

local function dominant(b)
	local best, bestValue = "other", -1
	for i, source in ipairs(H.SOURCES) do
		if b[i] > bestValue then best, bestValue = source, b[i] end
	end
	return best
end

local function fillRow(row, r, isLive, now)
	row.record, row.isLive = r, isLive
	row.level:SetText(levelLabel(r))
	row.level:ClearAllPoints()
	row.liveDot:ClearAllPoints()
	row.partialText:ClearAllPoints()
	local tagged = isLive or r.partial or r.gap
	if tagged then
		row.level:SetPoint("TOPLEFT", row, "TOPLEFT", X_LEVEL, -7)
	else
		row.level:SetPoint("LEFT", row, "LEFT", X_LEVEL, 0)
	end
	row.liveDot:SetShown(isLive)
	row.liveText:SetShown(isLive)
	local note = r.partial and "(partial)" or (r.gap and "(incomplete)") or nil
	if isLive then
		row.liveDot:SetPoint("TOPLEFT", row, "TOPLEFT", X_LEVEL + 1, -25)
		row.partialText:SetPoint("LEFT", row.liveText, "RIGHT", 5, 0)
	else
		row.partialText:SetPoint("TOPLEFT", row, "TOPLEFT", X_LEVEL, -22)
	end
	row.partialText:SetText(note or "")
	row.partialText:SetShown(note ~= nil)

	local f = H.Filtered(r, now)
	local duration = shownDuration(f)
	row.played:SetText(isLive and (fmtPlayed(duration) .. " so far") or fmtPlayed(duration))
	local estimated = f.estimated and true or false
	row.played:ClearAllPoints()
	if estimated then
		row.played:SetPoint("TOPLEFT", row, "TOPLEFT", X_PLAYED, -7)
	else
		row.played:SetPoint("LEFT", row, "LEFT", X_PLAYED, 0)
	end
	row.estTag:SetShown(estimated)
	setTextSize(row.played, isLive and 11 or 12)
	local rate = levelRate(r, now, f)
	row.xph:SetText(rate and fmtK(rate) or "--")

	-- Sparkline
	local bars, span, past = H.Bars(r, now, isLive and projectedSpan(r, now) or nil)
	row.bars, row.span, row.past = bars, span, past
	-- Excluded types are left out: bar height and color use the included XP only.
	local peak = 0
	local included = {}
	for i = 1, BARS do
		local q, k, e, o = includedParts(bars[i])
		included[i] = { q, k, e, o }
		peak = max(peak, q + k + e + o)
	end
	for i = 1, BARS do
		local t, b = row.barTex[i], included[i]
		local total = b[1] + b[2] + b[3] + b[4]
		if i > past then
			local sr, sg, sb = Theme:Get("text.secondary")
			t:SetColorTexture(sr, sg, sb, 0.25)
			t:SetHeight(1)
			t:Show()
		elseif total > 0 and peak > 0 then
			t:SetColorTexture(Theme:Get(SOURCE_TOKEN[dominant(b)]))
			t:SetHeight(max(1, floor(total / peak * BAR_MAX_H + 0.5)))
			t:Show()
		else
			t:Hide()
		end
	end

	-- Sources: XP-share bar (quests, kills without rested, rested, exploration, other) after the filter.
	local total = f.xpTotal
	local width = row.src:GetWidth() or 0
	if width <= 0 then width = (WIDTH - 2 - SCROLL_W - 6) - X_SOURCES - PAD end
	local parts = {
		{ "xp.quests", f.xp.quests }, { "xp.kills", f.xp.kills - f.xp.rested }, { "xp.rested", f.xp.rested },
		{ "xp.exploration", f.xp.exploration }, { "xp.other", f.xp.other },
	}
	local lastIndex = 0
	for i, part in ipairs(parts) do if part[2] > 0 then lastIndex = i end end
	local x = 0
	for i, part in ipairs(parts) do
		local seg = row.src.segs[i]
		local w = total > 0 and floor(part[2] / total * width + 0.5) or 0
		if i == lastIndex and total > 0 then w = max(0, floor(width - x + 0.5)) end
		if w >= 1 and part[2] > 0 then
			seg:SetColorTexture(Theme:Get(part[1]))
			seg:ClearAllPoints()
			seg:SetPoint("TOPLEFT", row.src, "TOPLEFT", x, 0)
			seg:SetWidth(w)
			seg:Show()
			x = x + w
		else
			seg:Hide()
		end
	end
	-- Time-share bar: played time per type (dead time gray), as a share of the shown played time.
	-- Time not attributed yet (current gap, before tracking started) stays empty.
	local tb = f.time
	local played = shownDuration(f)
	x = 0
	for i, kind in ipairs(TIME_ORDER) do
		local seg = row.src.timeSegs[i]
		local value = (tb and not ex[kind]) and (tb[kind] or 0) or 0
		local w = played > 0 and floor(value / played * width + 0.5) or 0
		w = min(w, floor(width - x))
		if w >= 1 then
			seg:SetColorTexture(Theme:Get(SOURCE_TOKEN[kind]))
			seg:ClearAllPoints()
			seg:SetPoint("BOTTOMLEFT", row.src, "BOTTOMLEFT", x, 0)
			seg:SetWidth(w)
			seg:Show()
			x = x + w
		else
			seg:Hide()
		end
	end
	row.src.timeBg:SetAlpha(tb and 1 or 0.4)
	setHover(row, row.hovered and row:IsMouseOver() or false)
end

---------------------------------------------------------------------------
-- List, scrollbar, summary
---------------------------------------------------------------------------
local clips = false

local function listHeight()
	return window.list:GetHeight() or (HEIGHT - LIST_TOP - 6)
end

local function maxOffset()
	return max(0, #items * ROW_H - listHeight())
end

local function updateScrollbar()
	local bar = window.scrollbar
	local total = #items * ROW_H
	local visible = listHeight()
	if total <= visible then
		bar:Hide()
		return
	end
	bar:Show()
	local trackH = bar:GetHeight() or visible
	local thumbH = max(20, floor(trackH * visible / total))
	bar.thumb:SetHeight(thumbH)
	local room = trackH - thumbH
	local y = maxOffset() > 0 and floor(offset / maxOffset() * room + 0.5) or 0
	bar.thumb:ClearAllPoints()
	bar.thumb:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, -y)
	bar.thumb:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, -y)
	bar.room = room
end

local function layoutRows(now)
	local list = window.list
	offset = min(max(0, offset), maxOffset())
	if not clips then offset = floor(offset / ROW_H + 0.5) * ROW_H end
	local first = floor(offset / ROW_H)
	local live = H.GetLive()
	local visible = listHeight()
	for k, row in ipairs(rows) do
		local index = first + k
		local r = items[index]
		local y = (index - 1) * ROW_H - offset
		if r and (clips or y + ROW_H <= visible + 0.5) and y < visible then
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", list, "TOPLEFT", 0, -y)
			row:SetPoint("RIGHT", list, "RIGHT", 0, 0)
			fillRow(row, r, r == live, now)
			row:Show()
		else
			row.record = nil
			row:Hide()
		end
	end
	window.empty:SetShown(#items == 0)
	updateScrollbar()
end

local function updateSummary(now)
	local s = window.summary
	local level = ns.TTL and ns.TTL.GetLevel()
	local xp, maxXP = nil, nil
	if ns.TTL then xp, maxXP = ns.TTL.GetXP() end
	if level and xp and maxXP and maxXP > 0 then
		s[1].label:SetText(("LEVEL %d · %d%%"):format(level, floor(xp / maxXP * 100)))
	elseif level then
		s[1].label:SetText(("LEVEL %d"):format(level))
	else
		s[1].label:SetText("LEVEL")
	end
	local filtered = H.IsFiltered()
	local timeFiltered = H.IsTimeFiltered()
	local records = H.GetRecords()

	-- XP/hour: the smoothed rate, or with a filter, the filtered XP / filtered played time over this
	-- level and the 2 before it (time not attributed doesn't count; records without time data are
	-- skipped while time is filtered).
	local rate
	if filtered then
		local xpSum, timeSum, used = 0, 0, 0
		for i = #records, 1, -1 do
			local f = H.Filtered(records[i], now)
			if f.timeKnown or not timeFiltered then
				local d = shownDuration(f)
				if f.timeKnown then d = d - f.time.untracked - f.time.open end
				xpSum, timeSum, used = xpSum + f.xpTotal, timeSum + max(0, d), used + 1
				if used == 3 then break end
			end
		end
		if timeSum >= 60 then rate = xpSum / timeSum * 3600 end
		s[3].label:SetText("XP / HOUR (FILTERED)")
	else
		rate = ns.TTL and ns.TTL.GetRatePerHour()
		s[3].label:SetText("XP / HOUR (SMOOTHED)")
	end
	s[3].value:SetText(rate and fmtK(rate) or "--")

	-- TTL: the TTL window's estimate, or XP still needed / the filtered rate.
	local ttlText = "--"
	if filtered then
		if rate and rate > 0 and xp and maxXP and maxXP > 0 and ns.TTL then
			ttlText = ns.TTL.FormatTTL((maxXP - xp) / rate * 3600)
		end
	elseif ns.TTL then
		local _, text = ns.TTL.GetTTL()
		ttlText = text or "--"
	end
	s[1].value:SetText("TTL " .. tostring(ttlText))

	-- Average played per level over the last 5 completed levels with an exact duration (after the
	-- filter; while time is filtered, levels without time data are skipped).
	local sum, count = 0, 0
	for i = #records, 1, -1 do
		local r = records[i]
		if r.endPlayed and not r.gap and (not r.partial or r.levelStartKnown) then
			local f = H.Filtered(r, now)
			if f.timeKnown or not timeFiltered then
				sum, count = sum + shownDuration(f), count + 1
				if count == 5 then break end
			end
		end
	end
	s[2].value:SetText(count > 0 and fmtPlayed(sum / count) or "--")
	window.filteredTag:SetShown(filtered)
end

---------------------------------------------------------------------------
-- Legend chips
---------------------------------------------------------------------------
local function chipTooltip(chip, blocked)
	if not (blocked or tooltipsOn()) then return end
	hideDividers()
	GameTooltip:SetOwner(chip, "ANCHOR_BOTTOM")
	local pr, pg, pb = Theme:Get("text.primary")
	local name = SOURCE_NAME[chip.kind]
	if blocked then
		GameTooltip:SetText("At least one XP type must stay on.", pr, pg, pb)
	else
		GameTooltip:SetText((ex[chip.kind] and "Click to include " or "Click to exclude ") .. name, pr, pg, pb)
		if chip.kind == "dead" then
			secondaryLine(("Dead time: gaps of %d+ min between XP, time flagged AFK, and time from the last XP to logout. Excluding it shows active time only."):format(H.GetDeadMinutes()))
		elseif chip.kind == "rested" then
			secondaryLine("The rested bonus part of kill XP. Excluding it removes that XP only (it has no time of its own).")
		else
			secondaryLine("Excluding it removes its XP and the played time attributed to it.")
		end
	end
	showTooltip()
end

local function layoutChips()
	local legend = window.legend
	local previous
	for _, chip in ipairs(legend.chips) do
		chip:SetWidth(8 + 5 + math.ceil(chip.label:GetStringWidth() or 40))
		chip:ClearAllPoints()
		if previous then
			chip:SetPoint("LEFT", previous, "RIGHT", CHIP_GAP, 0)
		else
			chip:SetPoint("LEFT", legend, "LEFT", PAD, 0)
		end
		previous = chip
	end
	local reset = legend.reset
	reset:SetWidth(math.ceil(reset.text:GetStringWidth() or 30) + 4)
	reset:ClearAllPoints()
	reset:SetPoint("LEFT", previous, "RIGHT", CHIP_GAP + 2, 0)
end

local function updateChips()
	local legend = window.legend
	for _, chip in ipairs(legend.chips) do
		local off = ex[chip.kind] and true or false
		chip.swatch:SetAlpha(off and 0.25 or 1)
		chip.label:SetAlpha(off and 0.45 or 1)
		chip.strike:SetShown(off)
	end
	legend.reset:SetShown(H.IsFiltered())
end

local function createChip(legend, kind)
	local chip = CreateFrame("Button", nil, legend)
	chip:SetHeight(LEGEND_H)
	chip.kind = kind
	chip.swatch = colorTex(chip:CreateTexture(nil, "ARTWORK"), SOURCE_TOKEN[kind])
	chip.swatch:SetSize(8, 8)
	chip.swatch:SetPoint("LEFT", chip, "LEFT", 0, 0)
	chip.label = newText(chip, 11, "text.secondary")
	chip.label:SetPoint("LEFT", chip.swatch, "RIGHT", 5, 0)
	chip.label:SetText(SOURCE_NAME[kind])
	chip.strike = colorTex(chip:CreateTexture(nil, "OVERLAY"), "text.secondary")
	chip.strike:SetHeight(1)
	chip.strike:SetPoint("LEFT", chip.label, "LEFT", -1, 0)
	chip.strike:SetPoint("RIGHT", chip.label, "RIGHT", 1, 0)
	chip.strike:Hide()
	chip:SetScript("OnClick", function(self)
		local off = H.IsExcluded(self.kind)
		if not off and not H.CanExclude(self.kind) then
			chipTooltip(self, true)
			return
		end
		H.SetExcluded(self.kind, not off)
		if PlaySound and SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then
			pcall(PlaySound, off and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF)
		end
		refresh()
		if self:IsMouseOver() then chipTooltip(self) end
	end)
	chip:SetScript("OnEnter", function(self)
		self.label.ppToken = "text.primary"
		styleText(self.label)
		chipTooltip(self)
	end)
	chip:SetScript("OnLeave", function(self)
		self.label.ppToken = "text.secondary"
		styleText(self.label)
		hideTooltip()
	end)
	return chip
end

refresh = function(scrollOnly)
	if not (window and window:IsShown()) then return end
	local now = playedNow()
	updateExclusions()
	if not scrollOnly then
		updateChips()
		items = {}
		local records = H.GetRecords()
		for i = #records, 1, -1 do items[#items + 1] = records[i] end
		updateSummary(now)
	end
	layoutRows(now)
	-- Keep an open row tooltip current.
	for _, row in ipairs(rows) do
		if row:IsShown() and row.record and GameTooltip:IsOwned(row) then rowTooltip(row) end
	end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function createWindow()
	local f = Panel:Create({
		key = KEY,
		name = FRAME_NAME,
		defaultPoint = { "CENTER", "CENTER", 0, 60 },
		strata = "DIALOG", -- same as the settings window; Open() raises it above it
	})
	f:SetSize(WIDTH, HEIGHT)
	f:SetToplevel(true)
	f:EnableMouse(true)
	window = f

	-- Header
	local head = CreateFrame("Frame", nil, f)
	head:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
	head:SetHeight(HEADER_H - 1)
	head.bg = colorTex(head:CreateTexture(nil, "BACKGROUND"), "panel.head")
	head.bg:SetAllPoints(head)
	head.line = colorTex(head:CreateTexture(nil, "BORDER"), "panel.border")
	head.line:SetPoint("BOTTOMLEFT"); head.line:SetPoint("BOTTOMRIGHT"); head.line:SetHeight(1)
	f:SetDragHandle(head)

	head.ring = head:CreateTexture(nil, "ARTWORK")
	head.ring:SetTexture(MEDIA .. "Ring")
	head.ring:SetSize(16, 16)
	head.ring:SetPoint("LEFT", head, "LEFT", 8, 0)
	head.ring.ppTint, head.ring.ppToken = true, "accent"
	head.ring:SetVertexColor(Theme:Get("accent"))
	textures[#textures + 1] = head.ring
	head.mark = newText(head, 7, "accent", true)
	head.mark:SetPoint("CENTER", head.ring, "CENTER", 0, 0)
	head.mark:SetText("PP")
	head.title = newText(head, 13, "text.primary", true)
	head.title:SetPoint("LEFT", head.ring, "RIGHT", 7, 0)
	head.title:SetText("TTL History")
	head.sub = newText(head, 11, "text.secondary")
	head.sub:SetPoint("LEFT", head.title, "RIGHT", 8, 0)
	local okRace, race = pcall(UnitRace, "player")
	local okClass, class = pcall(UnitClass, "player")
	race = okRace and type(race) == "string" and not PathPack.IsSecret(race) and race or ""
	class = okClass and type(class) == "string" and not PathPack.IsSecret(class) and class or ""
	head.sub:SetText(strtrim(race .. " " .. class) .. " · this character")

	head.close = CreateFrame("Button", nil, head)
	head.close:SetSize(20, 20)
	head.close:SetPoint("RIGHT", head, "RIGHT", -3, 0)
	head.close.text = newText(head.close, 13, "text.secondary")
	head.close.text:SetPoint("CENTER", head.close, "CENTER", 0, 1)
	head.close.text:SetText("x")
	head.close:SetScript("OnClick", function() f:Hide() end)
	head.close:SetScript("OnEnter", function(self) self.text.ppToken = "text.primary"; styleText(self.text) end)
	head.close:SetScript("OnLeave", function(self) self.text.ppToken = "text.secondary"; styleText(self.text) end)
	f.head = head

	-- Summary strip
	local strip = CreateFrame("Frame", nil, f)
	strip:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -HEADER_H)
	strip:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -HEADER_H)
	strip:SetHeight(SUMMARY_H)
	strip.line = colorTex(strip:CreateTexture(nil, "BORDER"), "row.line")
	strip.line:SetPoint("BOTTOMLEFT"); strip.line:SetPoint("BOTTOMRIGHT"); strip.line:SetHeight(1)
	local colW = (WIDTH - 2) / 3
	f.summary = {}
	local labels = { "LEVEL", "AVG / LEVEL (LAST 5)", "XP / HOUR (SMOOTHED)" }
	for i = 1, 3 do
		local col = {}
		col.label = newText(strip, 10, "text.secondary")
		col.label:SetPoint("TOPLEFT", strip, "TOPLEFT", (i - 1) * colW + PAD, -8)
		col.label:SetText(labels[i])
		col.value = newText(strip, 15, "text.primary", true)
		col.value:SetPoint("TOPLEFT", col.label, "BOTTOMLEFT", 0, -5)
		col.value:SetText("--")
		if i > 1 then
			local div = colorTex(strip:CreateTexture(nil, "BORDER"), "panel.border")
			div:SetWidth(1)
			div:SetPoint("TOPLEFT", strip, "TOPLEFT", floor((i - 1) * colW), -7)
			div:SetPoint("BOTTOMLEFT", strip, "BOTTOMLEFT", floor((i - 1) * colW), 7)
		end
		f.summary[i] = col
	end
	-- "FILTERED" tag: shown while any legend chip is off, so the numbers aren't mistaken for raw ones.
	local tag = CreateFrame("Frame", nil, strip)
	tag:SetHeight(13)
	tag:SetPoint("TOPRIGHT", strip, "TOPRIGHT", -PAD, -7)
	tag.bg = colorTex(tag:CreateTexture(nil, "ARTWORK"), "accent")
	tag.bg:SetAllPoints(tag)
	tag.text = newText(tag, 9, "accent.on", true)
	tag.text:SetPoint("CENTER", tag, "CENTER", 0, 0)
	tag.text:SetText("FILTERED")
	tag:SetWidth(math.ceil(tag.text:GetStringWidth() or 44) + 10)
	tag:Hide()
	f.filteredTag = tag

	-- Legend
	local legend = CreateFrame("Frame", nil, f)
	legend:SetPoint("TOPLEFT", strip, "BOTTOMLEFT", 0, 0)
	legend:SetPoint("TOPRIGHT", strip, "BOTTOMRIGHT", 0, 0)
	legend:SetHeight(LEGEND_H)
	legend.chips = {}
	for _, kind in ipairs(CHIP_ORDER) do legend.chips[#legend.chips + 1] = createChip(legend, kind) end
	local reset = CreateFrame("Button", nil, legend)
	reset:SetHeight(LEGEND_H)
	reset.text = newText(reset, 11, "accent")
	reset.text:SetPoint("LEFT", reset, "LEFT", 0, 0)
	reset.text:SetText("Reset")
	reset.line = colorTex(reset:CreateTexture(nil, "ARTWORK"), "accent")
	reset.line:SetHeight(1)
	reset.line:SetPoint("TOPLEFT", reset.text, "BOTTOMLEFT", 0, -1)
	reset.line:SetPoint("TOPRIGHT", reset.text, "BOTTOMRIGHT", 0, -1)
	reset.line:Hide()
	reset:SetScript("OnClick", function()
		H.ResetFilter()
		refresh()
	end)
	reset:SetScript("OnEnter", function(self)
		self.line:Show()
		if tooltipsOn() then
			GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
			GameTooltip:SetText("Include every type again", Theme:Get("text.primary"))
			GameTooltip:Show()
		end
	end)
	reset:SetScript("OnLeave", function(self)
		self.line:Hide()
		hideTooltip()
	end)
	reset:Hide()
	legend.reset = reset
	f.legend = legend
	layoutChips()

	-- Column headers
	local cols = CreateFrame("Frame", nil, f)
	cols:SetPoint("TOPLEFT", legend, "BOTTOMLEFT", 0, 0)
	cols:SetPoint("TOPRIGHT", legend, "BOTTOMRIGHT", 0, 0)
	cols:SetHeight(COLHEAD_H)
	cols.line = colorTex(cols:CreateTexture(nil, "BORDER"), "row.line")
	cols.line:SetPoint("BOTTOMLEFT"); cols.line:SetPoint("BOTTOMRIGHT"); cols.line:SetHeight(1)
	for _, c in ipairs({ { "LEVEL", X_LEVEL }, { "PLAYED", X_PLAYED }, { "XP/H", X_XPH },
		{ "XP OVER THE LEVEL", X_SPARK }, { "SOURCES", X_SOURCES } }) do
		local fs = newText(cols, 10, "text.secondary")
		fs:SetPoint("LEFT", cols, "LEFT", c[2], 0)
		fs:SetText(c[1])
	end

	-- List
	local list = CreateFrame("Frame", nil, f)
	list:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -LIST_TOP)
	list:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -(SCROLL_W + 6), 5)
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", function(_, delta) scrollBy(delta) end)
	if list.SetClipsChildren then clips = pcall(list.SetClipsChildren, list, true) end
	f.list = list

	f.empty = newText(list, 12, "text.secondary")
	f.empty:SetPoint("CENTER", list, "CENTER", 0, 10)
	f.empty:SetText("No levels recorded yet. History starts from your current level.")
	f.empty:Hide()

	local pool = math.ceil((HEIGHT - LIST_TOP - 6) / ROW_H) + 1
	for i = 1, pool do rows[i] = createRow(list) end

	-- Slim scrollbar
	local bar = CreateFrame("Frame", nil, f)
	bar:SetWidth(SCROLL_W)
	bar:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -(LIST_TOP + 3))
	bar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -4, 8)
	bar.track = colorTex(bar:CreateTexture(nil, "BACKGROUND"), "row.line")
	bar.track:SetAllPoints(bar)
	bar.thumb = CreateFrame("Frame", nil, bar)
	bar.thumb:EnableMouse(true)
	bar.thumb.tex = colorTex(bar.thumb:CreateTexture(nil, "ARTWORK"), "text.secondary")
	bar.thumb.tex:SetAllPoints(bar.thumb)
	bar.thumb.tex:SetAlpha(0.6)
	bar.thumb:SetScript("OnMouseDown", function(self)
		local _, y = GetCursorPosition()
		self.dragY, self.dragOffset = y / (self:GetEffectiveScale() or 1), offset
		self:SetScript("OnUpdate", function(thumb)
			local _, cy = GetCursorPosition()
			cy = cy / (thumb:GetEffectiveScale() or 1)
			local room = bar.room or 1
			if room > 0 then
				offset = thumb.dragOffset + (thumb.dragY - cy) * maxOffset() / room
				refresh(true)
			end
		end)
	end)
	bar.thumb:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
	bar:Hide()
	f.scrollbar = bar

	f:SetScript("OnShow", function()
		refresh()
		if ticker then ticker:Cancel() end
		if C_Timer and C_Timer.NewTicker then
			ticker = C_Timer.NewTicker(REFRESH_INTERVAL, function() ns.SafeCall(refresh) end)
		end
	end)
	f:HookScript("OnHide", function()
		if ticker then ticker:Cancel() ticker = nil end
		if bar.thumb:GetScript("OnUpdate") then bar.thumb:SetScript("OnUpdate", nil) end
		for _, row in ipairs(rows) do
			if GameTooltip:IsOwned(row) or GameTooltip:IsOwned(row.spark) then hideTooltip() end
		end
	end)

	if UISpecialFrames then table.insert(UISpecialFrames, FRAME_NAME) end -- Escape closes it
	f:RestorePosition()
	return f
end

local Window = {}
ns.TTLHistoryWindow = Window

function Window.Open()
	if not window then createWindow() end
	window:Show()
	window:Raise()
	refresh()
end

function Window.Close()
	if window then window:Hide() end
end

function Window.Toggle()
	if window and window:IsShown() then window:Hide() else Window.Open() end
end

function Window.IsShown() return window ~= nil and window:IsShown() end

-- Record changes: redraw at most twice a second while shown.
local pendingRefresh = false
H.OnChanged(function()
	if not (window and window:IsShown()) or pendingRefresh then return end
	pendingRefresh = true
	if C_Timer and C_Timer.After then
		C_Timer.After(0.5, function()
			pendingRefresh = false
			ns.SafeCall(refresh)
		end)
	else
		pendingRefresh = false
		refresh()
	end
end)

Theme:OnChanged(function()
	if not window then return end
	restyle()
	layoutChips()
	refresh()
end)

Panel:Describe(KEY, {
	title = "TTL History",
	order = 25,
	isShown = function() return window ~= nil and window:IsShown() end,
	setShown = function(show) if show then Window.Open() else Window.Close() end end,
})

---------------------------------------------------------------------------
-- Settings page section (Time To Level page, below Enabled)
---------------------------------------------------------------------------
local SECTION_H = 176

function ns.TTLHistorySettings(page, kit)
	local sec = CreateFrame("Frame", nil, page)
	sec:SetHeight(SECTION_H)

	sec.label = kit.newText(sec, 10, "text.secondary")
	sec.label:SetPoint("TOPLEFT", sec, "TOPLEFT", 0, -18)
	sec.label:SetText("LEVELING HISTORY")

	sec.track = kit.newSwitchRow(sec, "Track level history", "Saved per character", function(on)
		H.SetTracking(on)
	end)
	sec.track:SetPoint("TOPLEFT", sec.label, "BOTTOMLEFT", 0, -4)
	sec.track:SetPoint("RIGHT", sec, "RIGHT", 0, 0)

	-- Dead-time threshold (account-wide): a gap between XP events this long counts as dead time.
	local dead = CreateFrame("Frame", nil, sec)
	dead:SetHeight(40)
	dead:SetPoint("TOPLEFT", sec.track, "BOTTOMLEFT", 0, 0)
	dead:SetPoint("RIGHT", sec, "RIGHT", 0, 0)
	dead.label = kit.newText(dead, 12, "text.primary")
	dead.label:SetPoint("TOPLEFT", dead, "TOPLEFT", 0, -6)
	dead.label:SetText("Dead time threshold")
	dead.sub = kit.newText(dead, 11, "text.secondary")
	dead.sub:SetPoint("TOPLEFT", dead.label, "BOTTOMLEFT", 0, -4)
	dead.sub:SetText("Gaps between XP this long count as dead time")
	dead.value = kit.newText(dead, 12, "text.primary")
	dead.value:SetJustifyH("RIGHT")
	dead.value:SetWidth(44)
	dead.value:SetPoint("RIGHT", dead, "RIGHT", 0, 0)
	if kit.createSlider then
		dead.slider = kit.createSlider(dead, 110, H.DEAD_MIN, H.DEAD_MAX, 1, function(value)
			H.SetDeadMinutes(value)
			dead.value:SetText(("%d min"):format(H.GetDeadMinutes()))
		end)
		dead.slider:SetPoint("RIGHT", dead.value, "LEFT", -8, 0)
		dead.slider:SetScript("OnEnter", function(self)
			kit.showTooltip(self, "Dead time threshold", ("%d min. Saved account-wide; applies to all recorded levels at once."):format(H.GetDeadMinutes()))
		end)
		dead.slider:SetScript("OnLeave", function() kit.hideTooltip() end)
	end
	dead.line = kit.colorTex(dead:CreateTexture(nil, "BACKGROUND"), "row.line")
	dead.line:SetPoint("BOTTOMLEFT"); dead.line:SetPoint("BOTTOMRIGHT"); dead.line:SetHeight(1)
	sec.dead = dead

	-- Buttons row
	local actions = CreateFrame("Frame", nil, sec)
	actions:SetHeight(44)
	actions:SetPoint("TOPLEFT", sec.dead, "BOTTOMLEFT", 0, -8)
	actions:SetPoint("RIGHT", sec, "RIGHT", 0, 0)
	actions.open = kit.createButton(actions, "Open history", 110, 20, {
		tooltip = { "Open history", "Opens the TTL History window. You can also click the TTL box." },
	})
	actions.open:SetPoint("TOPLEFT", actions, "TOPLEFT", 0, 0)
	actions.open:SetScript("OnClick", function() Window.Open() end)
	actions.clear = kit.createButton(actions, "Clear history for this character", 200, 20, { textToken = "danger" })
	actions.clear:SetPoint("LEFT", actions.open, "RIGHT", 8, 0)
	actions.clear:SetScript("OnClick", function()
		if #H.GetRecords() == 0 then return end
		sec.confirming = true
		sec:Refresh(sec.available, sec.enabled)
	end)
	sec.actions = actions

	-- Inline confirm strip (replaces the buttons)
	local confirm = CreateFrame("Frame", nil, sec)
	confirm:SetHeight(44)
	confirm:SetPoint("TOPLEFT", sec.dead, "BOTTOMLEFT", 0, -8)
	confirm:SetPoint("RIGHT", sec, "RIGHT", 0, 0)
	confirm.bg = kit.colorTex(confirm:CreateTexture(nil, "BACKGROUND"), "danger.soft")
	confirm.bg:SetAllPoints(confirm)
	kit.addBorder(confirm, "danger")
	confirm.clear = kit.createButton(confirm, "Clear", 56, 20, { textToken = "danger" })
	confirm.clear:SetPoint("RIGHT", confirm, "RIGHT", -10, 0)
	confirm.cancel = kit.createButton(confirm, "Cancel", 60, 20)
	confirm.cancel:SetPoint("RIGHT", confirm.clear, "LEFT", -6, 0)
	confirm.text = kit.newText(confirm, 11, "text.primary")
	confirm.text:SetPoint("LEFT", confirm, "LEFT", 10, 0)
	confirm.text:SetPoint("RIGHT", confirm.cancel, "LEFT", -10, 0)
	if confirm.text.SetWordWrap then confirm.text:SetWordWrap(true) end
	confirm.cancel:SetScript("OnClick", function()
		sec.confirming = false
		sec:Refresh(sec.available, sec.enabled)
	end)
	confirm.clear:SetScript("OnClick", function()
		sec.confirming = false
		H.Clear()
		if kit.playToggleSound then kit.playToggleSound(false) end
		sec:Refresh(sec.available, sec.enabled)
	end)
	confirm:Hide()
	sec.confirm = confirm

	sec:SetScript("OnHide", function(self) self.confirming = false end)

	sec.Refresh = function(self, available, enabled)
		self.available, self.enabled = available, enabled
		local on = available and enabled
		self.track.switch:SetChecked(H.IsTracking())
		self.track.switch:SetSwitchEnabled(on)
		self.track:SetAlpha(on and 1 or 0.6)
		local minutes = H.GetDeadMinutes()
		if self.dead.slider then self.dead.slider:SetValueSilently(minutes) end
		self.dead.value:SetText(("%d min"):format(minutes))
		local count = #H.GetRecords()
		if count == 0 then self.confirming = false end
		self.actions.clear:SetAlpha(count > 0 and 1 or 0.5)
		self.confirm.text:SetText(("Delete all %d recorded level%s for this character? This can't be undone."):format(
			count, count == 1 and "" or "s"))
		self.actions:SetShown(not self.confirming)
		self.confirm:SetShown(self.confirming and true or false)
	end
	return sec
end
