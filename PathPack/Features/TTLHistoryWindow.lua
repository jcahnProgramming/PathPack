-- PathPack General: TTL History window (0.5.0) and the LEVELING HISTORY section of the Time To
-- Level settings page. Data comes from Features/TTLHistory.lua.
--
-- Layout (520 x 380, a Panel with key "ttlHistory"; drag it by its 24px header; Escape closes it):
--   header   24px: round "PP" mark, "TTL History", "<Race> <Class> · this character", close button
--   summary  46px: three columns with 1px dividers: level + TTL, average played per level (last 5
--                  completed levels), smoothed XP/hour
--   legend   22px: Quests, Kills, Exploration, Other, Rested bonus (xp.* theme tokens)
--   columns  18px: Level | Played | XP/h | XP over the level | Sources
--   list         : one 38px row per level, newest first, the live level on top. Mouse wheel or the
--                  slim scrollbar scrolls it. Rows are pooled: only the visible ones exist.
--     sparkline: 45 bars (3px + 1px gap), height = that slice's XP, color = its dominant source;
--                a live row shows the slots still to play as 1px stubs.
--     sources  : 8px stacked bar of quests / kills (rested bonus as its own segment) / exploration / other.
-- Hover a row for its breakdown and detected sessions, or a single bar for that slice.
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
local SOURCE_TOKEN = { quests = "xp.quests", kills = "xp.kills", exploration = "xp.exploration", other = "xp.other", rested = "xp.rested" }
local SOURCE_NAME = { quests = "Quests", kills = "Kills", exploration = "Exploration", other = "Other", rested = "Rested bonus" }

local floor, max, min = math.floor, math.max, math.min

local window
local rows = {}
local items = {}
local offset = 0
local ticker
local arrow = "->"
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

-- Average XP/hour over the level (played time), or nil when too short.
local function levelRate(r, now)
	local duration = (r.endPlayed or now) - r.startPlayed
	if duration < 60 then return nil end
	local xp
	if r.endPlayed and r.xpToLevel and not r.gap then
		xp = (r.partial and not r.levelStartKnown) and (r.xpToLevel - (r.startXP or 0)) or r.xpToLevel
	else
		xp = H.TotalOf(r) + ((r.partial and r.levelStartKnown) and (r.startXP or 0) or 0)
	end
	return xp / duration * 3600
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
	GameTooltip:SetText("Level " .. levelLabel(r), pr, pg, pb)
	local duration = (r.endPlayed or now) - r.startPlayed
	local rate = levelRate(r, now)
	secondaryLine(("%s played%s · %s XP/h"):format(fmtPlayed(duration), r.endPlayed and "" or " so far", rate and fmtK(rate) or "--"))
	if r.partial then
		secondaryLine(r.levelStartKnown and "Partial: started mid-level (played time covers the whole level)"
			or "Partial: started mid-level")
	end
	if r.gap then secondaryLine("Closed without seeing the level-up (not recording at the time)") end

	addDivider()
	local total = H.TotalOf(r)
	if total <= 0 then
		secondaryLine("No XP recorded yet.")
	else
		local function pct(v) return floor(v / total * 100 + 0.5) end
		local q = r.quests or {}
		local extra = ""
		if (q.count or 0) > 0 then
			extra = (" (%d turn-in%s"):format(q.count, q.count == 1 and "" or "s")
			if q.biggest then extra = extra .. (", biggest: '%s' +%s"):format(tostring(q.biggest.name), fmtNum(q.biggest.xp)) end
			extra = extra .. ")"
		end
		primaryLine(("%sQuests %d%%%s"):format(swatch("xp.quests"), pct(r.totals.quests), extra))
		local kills = r.kills or {}
		extra = ""
		if (kills.count or 0) > 0 then
			local zone = topZone(r)
			extra = (" (%d kill%s%s)"):format(kills.count, kills.count == 1 and "" or "s", zone and (", mostly " .. zone) or "")
		end
		primaryLine(("%sKills %d%%%s"):format(swatch("xp.kills"), pct(r.totals.kills), extra))
		primaryLine(("%sExploration %d%%"):format(swatch("xp.exploration"), pct(r.totals.exploration)))
		primaryLine(("%sOther %d%%"):format(swatch("xp.other"), pct(r.totals.other)))
		primaryLine(("%sRested bonus +%s"):format(swatch("xp.rested"), fmtNum(r.restedBonus or 0)))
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
	local total = b and (b[1] + b[2] + b[3] + b[4]) or 0
	if total <= 0 then
		secondaryLine("No XP in this slice.")
		showTooltip()
		return
	end
	for _, source in ipairs(SOURCE_ORDER) do
		local value = b[H.SLOT[source]] or 0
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
	local share = b[1] / total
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
	row.played:SetPoint("LEFT", row, "LEFT", X_PLAYED, 0)
	row.played:SetWidth(52)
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
	src:SetHeight(8)
	src:SetPoint("LEFT", row, "LEFT", X_SOURCES, 0)
	src:SetPoint("RIGHT", row, "RIGHT", -PAD, 0)
	src.bg = colorTex(src:CreateTexture(nil, "BACKGROUND"), "field")
	src.bg:SetAllPoints(src)
	src.segs = {}
	for i = 1, #SOURCE_ORDER do
		local t = src:CreateTexture(nil, "ARTWORK")
		t:SetHeight(8)
		t:Hide()
		src.segs[i] = t
	end
	row.src = src

	row:SetScript("OnEnter", function(self)
		setHover(self, true)
		rowTooltip(self)
	end)
	row:SetScript("OnLeave", function(self)
		if not self:IsMouseOver() then setHover(self, false) end
		if not self.spark:IsMouseOver() then hideTooltip() end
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

	local duration = (r.endPlayed or now) - r.startPlayed
	row.played:SetText(isLive and (fmtPlayed(duration) .. " so far") or fmtPlayed(duration))
	setTextSize(row.played, isLive and 11 or 12)
	local rate = levelRate(r, now)
	row.xph:SetText(rate and fmtK(rate) or "--")

	-- Sparkline
	local bars, span, past = H.Bars(r, now, isLive and projectedSpan(r, now) or nil)
	row.bars, row.span, row.past = bars, span, past
	local peak = 0
	for i = 1, BARS do
		local b = bars[i]
		peak = max(peak, b[1] + b[2] + b[3] + b[4])
	end
	for i = 1, BARS do
		local t, b = row.barTex[i], bars[i]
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

	-- Sources bar: quests, kills without rested, rested, exploration, other
	local total = H.TotalOf(r)
	local width = row.src:GetWidth() or 0
	if width <= 0 then width = (WIDTH - 2 - SCROLL_W - 6) - X_SOURCES - PAD end
	local rested = min(r.restedBonus or 0, r.totals.kills)
	local parts = {
		{ "xp.quests", r.totals.quests }, { "xp.kills", r.totals.kills - rested }, { "xp.rested", rested },
		{ "xp.exploration", r.totals.exploration }, { "xp.other", r.totals.other },
	}
	local x = 0
	for i, part in ipairs(parts) do
		local seg = row.src.segs[i]
		local w = total > 0 and floor(part[2] / total * width + 0.5) or 0
		if i == #parts and total > 0 then w = max(0, floor(width - x + 0.5)) end
		if w >= 1 and part[2] > 0 then
			seg:SetColorTexture(Theme:Get(part[1]))
			seg:ClearAllPoints()
			seg:SetPoint("LEFT", row.src, "LEFT", x, 0)
			seg:SetWidth(w)
			seg:Show()
			x = x + w
		else
			seg:Hide()
		end
	end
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
	local _, ttlText = nil, "--"
	if ns.TTL then _, ttlText = ns.TTL.GetTTL() end
	s[1].value:SetText("TTL " .. tostring(ttlText or "--"))

	-- Average played per level over the last 5 completed levels with an exact duration.
	local records = H.GetRecords()
	local sum, count = 0, 0
	for i = #records, 1, -1 do
		local r = records[i]
		if r.endPlayed and not r.gap and (not r.partial or r.levelStartKnown) then
			sum, count = sum + (r.endPlayed - r.startPlayed), count + 1
			if count == 5 then break end
		end
	end
	s[2].value:SetText(count > 0 and fmtPlayed(sum / count) or "--")
	local rate = ns.TTL and ns.TTL.GetRatePerHour()
	s[3].value:SetText(rate and fmtK(rate) or "--")
end

refresh = function(scrollOnly)
	if not (window and window:IsShown()) then return end
	local now = playedNow()
	if not scrollOnly then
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
local function pickArrow(fs)
	fs:SetText("\226\134\146") -- U+2192 RIGHTWARDS ARROW
	local w = fs:GetStringWidth() or 0
	arrow = w >= 3 and "\226\134\146" or "->"
end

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

	-- Legend
	local legend = CreateFrame("Frame", nil, f)
	legend:SetPoint("TOPLEFT", strip, "BOTTOMLEFT", 0, 0)
	legend:SetPoint("TOPRIGHT", strip, "BOTTOMRIGHT", 0, 0)
	legend:SetHeight(LEGEND_H)
	local previous
	for _, source in ipairs(SOURCE_ORDER) do
		local sw = colorTex(legend:CreateTexture(nil, "ARTWORK"), SOURCE_TOKEN[source])
		sw:SetSize(8, 8)
		if previous then
			sw:SetPoint("LEFT", previous, "RIGHT", 14, 0)
		else
			sw:SetPoint("LEFT", legend, "LEFT", PAD, 0)
		end
		local label = newText(legend, 11, "text.secondary")
		label:SetPoint("LEFT", sw, "RIGHT", 5, 0)
		label:SetText(SOURCE_NAME[source])
		previous = label
	end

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

	pickArrow(head.sub)
	head.sub:SetText(strtrim(race .. " " .. class) .. " · this character")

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
local SECTION_H = 136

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

	-- Buttons row
	local actions = CreateFrame("Frame", nil, sec)
	actions:SetHeight(44)
	actions:SetPoint("TOPLEFT", sec.track, "BOTTOMLEFT", 0, -8)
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
	confirm:SetPoint("TOPLEFT", sec.track, "BOTTOMLEFT", 0, -8)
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
