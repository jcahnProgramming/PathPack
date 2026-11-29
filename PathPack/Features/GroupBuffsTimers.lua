-- PathPack General: Group Buffs: Timers.
--
-- A small display-only window (no casting, no secure frames): one row per player in the same
-- Self / Party / Raid group order as the buff menu, one small cell per active buff definition,
-- with a row of spell icons on top as column headers. Self-only buffs only have a cell on the
-- Self row. Drag it with the left mouse button; its position is saved per character.
--
-- Cells
--   time left: "24m" (whole minutes) or "45s"; color by remaining / duration:
--     buff.good > 25%, buff.warn 5-25%, buff.critical < 5%
--   "-" on buff.missing: doesn't have the buff
--   "?" on buff.unknown: the aura data is secret, so the state isn't known
--   permanent auras (no duration) show "on" in buff.good
--
-- Secret timing
--   When duration/expirationTime are secret, the engine keeps the client's duration object
--   (C_UnitAuras.GetAuraDuration). Nothing is read from it in Lua; it is evaluated by the client:
--     color   = durationObject:EvaluateRemainingPercent(step color curve built from the tokens)
--     minutes = SetFormattedText("%dm", durationObject:EvaluateRemainingDuration(linear curve s -> min))
--     seconds = SetFormattedText("%ds", durationObject:GetRemainingDuration())
--     which of the two shows = SetAlpha(durationObject:EvaluateRemainingDuration(step alpha curve))
--   This is the approach ElvUI's aura module uses on Forever (curves + duration objects). If any
--   step fails, the cell falls back to a Cooldown frame (SetCooldownFromDurationObject) whose
--   countdown numbers the client draws, on the neutral color. If there is no duration object at
--   all, the cell shows "on" in the neutral color.
--
-- Combat (0.3.2): when timing is secret, cells count down from the engine's snapshot of the last
-- readable expirationTime ("estimated": dimmed text + buff.estimated corner dot). A snapshot that
-- reaches 0 shows gray. The widget path above is self-checked (the client must actually have set
-- the text, or the Cooldown countdown CVar must be on); when it works it is preferred over the
-- snapshot, when it fails the reason is logged once per session and the snapshot is used.
--
-- 0.4.0: the widget path is only used out of combat (Buffs.InCombat() false); in combat the
-- engine has no duration objects (GetAuraDuration is never called there) and cells use snapshots.
-- This is the "Show timer grid" switch on the Group Buffs settings page (a child feature of
-- groupBuffsMenu: it only runs while Group Buffs is enabled). Hover tooltips follow the window's
-- Tooltips switch on the settings Windows page.
--
-- The countdown is redrawn by a 1 second ticker only (never more often).
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme
local Buffs = ns.Buffs

local MODULE_ID = ns.GENERAL_MODULE_ID
local FEATURE_ID = "groupBuffsTimers"

local PADDING = 4
local NAME_WIDTH = 72
local CELL_WIDTH = 30
local CELL_HEIGHT = 14
local CELL_GAP = 2
local ROW_GAP = 1
local HEADER_HEIGHT = 12
local ICON_ROW_HEIGHT = 14
local TICK_INTERVAL = 1
local WARN_FRACTION = 0.25
local CRITICAL_FRACTION = 0.05
local WHITE = "Interface\\Buttons\\WHITE8X8"

local running = false
local window, ticker
local columns = {}
local rows, rowPool, headerPool, iconPool = {}, {}, {}, {}
local curves, curveError
local renderStats = {}
local sourceStats = {}  -- [buff name] = { [source] = cells } from the last redraw
local fallbackError
local widget = { state = "untested", reason = "no secret timing seen yet" }

---------------------------------------------------------------------------
-- Curves (client-side evaluation of secret durations)
---------------------------------------------------------------------------
local function makeColor(r, g, b, a)
	if CreateColor then return CreateColor(r, g, b, a) end
	return { r = r, g = g, b = b, a = a }
end

local function buildCurves()
	curves, curveError = nil, nil
	if not (C_CurveUtil and C_CurveUtil.CreateColorCurve and C_CurveUtil.CreateCurve) then
		curveError = "C_CurveUtil missing"
		return
	end
	local curveType = Enum and Enum.LuaCurveType
	if not (curveType and curveType.Step and curveType.Linear) then
		curveError = "Enum.LuaCurveType missing"
		return
	end
	local ok, err = pcall(function()
		local c = {}
		c.color = C_CurveUtil.CreateColorCurve()
		c.color:SetType(curveType.Step)
		c.color:AddPoint(0, makeColor(Theme:Get("buff.critical")))
		c.color:AddPoint(CRITICAL_FRACTION, makeColor(Theme:Get("buff.warn")))
		c.color:AddPoint(WARN_FRACTION, makeColor(Theme:Get("buff.good")))

		c.minutes = C_CurveUtil.CreateCurve()
		c.minutes:SetType(curveType.Linear)
		c.minutes:AddPoint(0, 0)
		c.minutes:AddPoint(6000, 100)

		c.showMinutes = C_CurveUtil.CreateCurve()
		c.showMinutes:SetType(curveType.Step)
		c.showMinutes:AddPoint(0, 0)
		c.showMinutes:AddPoint(60, 1)

		c.showSeconds = C_CurveUtil.CreateCurve()
		c.showSeconds:SetType(curveType.Step)
		c.showSeconds:AddPoint(0, 1)
		c.showSeconds:AddPoint(60, 0)
		curves = c
	end)
	if not ok then curveError = tostring(err) end
end

---------------------------------------------------------------------------
-- Widgets
---------------------------------------------------------------------------
local function applyFont(fontString, delta)
	Theme:ApplyFont(fontString, "font.primary", delta)
end


local function formatLeft(seconds)
	if not seconds then return nil end
	if seconds >= 60 then return ("%dm"):format(math.floor(seconds / 60)) end
	return ("%ds"):format(math.floor(seconds))
end

local function cellOnEnter(self)
	local unit, def = self.unit, self.def
	if not (unit and def) then return end
	if not (window and window:TooltipsEnabled()) then return end
	local entry = Buffs:GetEntry(unit, def)
	local member = Buffs:GetMember(unit)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local pr, pg, pb = Theme:Get("text.primary")
	local sr, sg, sb = Theme:Get("text.secondary")
	GameTooltip:SetText(def.displayName, pr, pg, pb)
	GameTooltip:AddLine(member and member.name or unit, sr, sg, sb)
	if entry.state == "missing" then
		GameTooltip:AddLine(entry.why and ("Missing (" .. entry.why .. ")") or "Missing", sr, sg, sb, true)
	elseif entry.state == "unknown" then
		GameTooltip:AddLine("Unknown: " .. tostring(entry.why or "aura data is secret"), sr, sg, sb, true)
	else
		local parts = {}
		if def.display == "charges" then
			local c = entry.charges or entry.lastCharges
			if entry.chargesSecret and not entry.charges then
				parts[#parts + 1] = (c and (c .. " charges (last known; live count shown in the cell)")) or "charges hidden"
			elseif c then
				parts[#parts + 1] = c .. " charges" .. (entry.chargeMax and (" of " .. entry.chargeMax) or "")
			end
		end
		local left = formatLeft(Buffs.Remaining(entry))
		if left then
			parts[#parts + 1] = left .. " left"
		elseif entry.timing == "permanent" then
			parts[#parts + 1] = "no duration"
		else
			parts[#parts + 1] = "time left hidden"
		end
		GameTooltip:AddLine(table.concat(parts, ", "), pr, pg, pb)
		if entry.estimated then GameTooltip:AddLine("Estimated from the last real value (combat).", sr, sg, sb, true) end
	end
	GameTooltip:Show()
end

local function createCell(parent)
	local cell = CreateFrame("Frame", nil, parent)
	cell:SetSize(CELL_WIDTH, CELL_HEIGHT)
	cell.bg = cell:CreateTexture(nil, "BACKGROUND")
	cell.bg:SetAllPoints(cell)
	cell.bg:SetTexture(WHITE)
	cell.text = cell:CreateFontString(nil, "OVERLAY")
	cell.text:SetPoint("CENTER")
	cell.minText = cell:CreateFontString(nil, "OVERLAY")
	cell.minText:SetPoint("CENTER")
	cell.secText = cell:CreateFontString(nil, "OVERLAY")
	cell.secText:SetPoint("CENTER")
	for _, fs in ipairs({ cell.text, cell.minText, cell.secText }) do applyFont(fs, -3) end
	-- "estimated" marker: a small corner dot (theme token buff.estimated), plus dimmed text.
	cell.dot = cell:CreateTexture(nil, "OVERLAY")
	cell.dot:SetSize(3, 3)
	cell.dot:SetPoint("TOPRIGHT", -1, -1)
	cell.dot:Hide()
	-- "present, time unknown" marker: a thin stripe on the left edge.
	cell.stripe = cell:CreateTexture(nil, "ARTWORK")
	cell.stripe:SetWidth(2)
	cell.stripe:SetPoint("TOPLEFT")
	cell.stripe:SetPoint("BOTTOMLEFT")
	cell.stripe:Hide()
	-- Hover tooltip without stealing clicks/drags from the window (when the client supports it).
	if cell.SetMouseMotionEnabled and cell.SetMouseClickEnabled then
		cell:SetMouseMotionEnabled(true)
		cell:SetMouseClickEnabled(false)
		cell:SetScript("OnEnter", cellOnEnter)
		cell:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	return cell
end

local function getCooldown(cell)
	if cell.cooldown then return cell.cooldown end
	local cd = CreateFrame("Cooldown", nil, cell, "CooldownFrameTemplate")
	cd:SetAllPoints(cell)
	if cd.SetDrawSwipe then cd:SetDrawSwipe(false) end
	if cd.SetDrawEdge then cd:SetDrawEdge(false) end
	if cd.SetDrawBling then cd:SetDrawBling(false) end
	if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(false) end
	if cd.SetCountdownFont then pcall(cd.SetCountdownFont, cd, "GameFontHighlightSmall") end
	cell.cooldown = cd
	return cd
end

local function getRow(index)
	local row = rowPool[index]
	if row then return row end
	row = { cells = {} }
	row.name = window:CreateFontString(nil, "OVERLAY")
	row.name:SetJustifyH("LEFT")
	row.name:SetWidth(NAME_WIDTH)
	if row.name.SetWordWrap then row.name:SetWordWrap(false) end
	applyFont(row.name, -2)
	rowPool[index] = row
	return row
end

local function getCell(row, col)
	local cell = row.cells[col]
	if not cell then
		cell = createCell(window)
		row.cells[col] = cell
	end
	return cell
end

local function getHeader(index)
	local header = headerPool[index]
	if header then return header end
	header = window:CreateFontString(nil, "OVERLAY")
	header:SetJustifyH("LEFT")
	applyFont(header, -3)
	headerPool[index] = header
	return header
end

local function getColumnIcon(index)
	local icon = iconPool[index]
	if icon then return icon end
	icon = window:CreateTexture(nil, "ARTWORK")
	icon:SetSize(ICON_ROW_HEIGHT - 2, ICON_ROW_HEIGHT - 2)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	iconPool[index] = icon
	return icon
end

local function shortTitle(section)
	local g = section.key:match("^raid(%d+)$")
	if g then return g == "0" and "Raid ?" or ("Group " .. g) end
	return section.title
end

---------------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------------
local function setText(cell, text)
	cell.minText:Hide()
	cell.secText:Hide()
	if cell.cooldown then cell.cooldown:Hide() end
	cell.text:SetText(text)
	cell.text:Show()
end

local function count(method, def, source)
	renderStats[method] = (renderStats[method] or 0) + 1
	if def and source then
		local per = sourceStats[def.displayName]
		if not per then
			per = {}
			sourceStats[def.displayName] = per
		end
		per[source] = (per[source] or 0) + 1
	end
end

-- Records the widget path's state and logs the reason once per session (core output: chat with
-- debug on, and /pathpack log in dev builds).
local function setWidgetState(state, reason)
	if widget.state == state and widget.reason == reason then return end
	widget.state, widget.reason = state, reason
	ns:Diagnose("widgetPath:" .. state, ("Group Buffs timers: secret-timing widget path %s: %s"):format(state, reason), MODULE_ID)
end

-- True when a FontString got text from the client (secret text counts; it can't be read).
local function hasText(fontString)
	local ok, text = pcall(fontString.GetText, fontString)
	if not ok then return false end
	if PathPack.IsSecret(text) then return true end
	return type(text) == "string" and text ~= ""
end

local function countdownNumbersOn()
	local getter = (C_CVar and C_CVar.GetCVarBool) or GetCVarBool
	if type(getter) ~= "function" then return nil end
	local ok, on = pcall(getter, "countdownForCooldowns")
	if ok and not PathPack.IsSecret(on) then return on and true or false end
	return nil
end

-- Renders a duration object through client widgets. Returns true if something visible was drawn.
local function renderWidget(cell, object)
	if widget.state == "failed" then return false end
	if curves then
		local ok, err = pcall(function()
			local color = object:EvaluateRemainingPercent(curves.color)
			cell.bg:SetVertexColor(color.r, color.g, color.b, color.a)
			cell.minText:SetFormattedText("%dm", object:EvaluateRemainingDuration(curves.minutes))
			cell.minText:SetAlpha(object:EvaluateRemainingDuration(curves.showMinutes))
			cell.secText:SetFormattedText("%ds", object:GetRemainingDuration())
			cell.secText:SetAlpha(object:EvaluateRemainingDuration(curves.showSeconds))
		end)
		if ok and hasText(cell.minText) and hasText(cell.secText) then
			cell.text:Hide()
			if cell.cooldown then cell.cooldown:Hide() end
			cell.minText:Show()
			cell.secText:Show()
			setWidgetState("works", "duration object + curves (EvaluateRemainingPercent / EvaluateRemainingDuration) drew the text")
			return true
		end
		curveError = ok and "SetFormattedText left the text empty" or ("evaluation failed: " .. tostring(err))
		curves = nil -- don't retry every second; a theme change rebuilds them
	end
	-- Cooldown frame countdown: the client draws the numbers, but only with the
	-- countdownForCooldowns CVar on (otherwise the frame shows nothing at all).
	if countdownNumbersOn() == false then
		setWidgetState("failed", "curves unavailable (" .. tostring(curveError) .. ") and Cooldown countdown numbers are off (CVar countdownForCooldowns = 0), so the Cooldown fallback would draw nothing")
		return false
	end
	local cd = getCooldown(cell)
	local ok, err = pcall(cd.SetCooldownFromDurationObject, cd, object)
	if not ok then
		fallbackError = tostring(err)
		setWidgetState("failed", "curves unavailable (" .. tostring(curveError) .. ") and Cooldown:SetCooldownFromDurationObject failed (" .. fallbackError .. ")")
		return false
	end
	cell.bg:SetVertexColor(Theme:Get("buff.unknown"))
	cell.text:Hide()
	cell.minText:Hide()
	cell.secText:Hide()
	cd:Show()
	setWidgetState("works", "Cooldown frame countdown (curves unavailable: " .. tostring(curveError) .. ")")
	return true
end

local function setEstimated(cell, on)
	if on then
		local r, g, b, a = Theme:Get("buff.estimated")
		cell.dot:SetColorTexture(r, g, b, a)
		cell.dot:Show()
		cell.text:SetTextColor(r, g, b, a)
	else
		cell.dot:Hide()
	end
end

local function renderTime(cell, remaining, duration)
	local fraction = duration > 0 and remaining / duration or 0
	local token = (fraction > WARN_FRACTION and "buff.good") or (fraction >= CRITICAL_FRACTION and "buff.warn") or "buff.critical"
	cell.bg:SetVertexColor(Theme:Get(token))
	if remaining >= 60 then
		setText(cell, ("%dm"):format(math.floor(remaining / 60)))
	else
		setText(cell, ("%ds"):format(math.floor(remaining)))
	end
end

-- Present, but the time left is unknown: neutral "?" with a thin "present" stripe.
local function renderPresentUnknown(cell)
	cell.bg:SetVertexColor(Theme:Get("buff.unknown"))
	cell.stripe:SetColorTexture(Theme:Get("buff.good"))
	cell.stripe:Show()
	setText(cell, "?")
end


---------------------------------------------------------------------------
-- Charges (display = "charges", e.g. Inner Fire): the cell shows the charge count.
--   plain count   -> text = count, color by count / max (max unknown yet: neutral)
--   secret count  -> the secret goes straight to FontString:SetText, the way ElvUI shows secret
--                    stack counts on Forever: C_UnitAuras.GetAuraApplicationDisplayCount(unit,
--                    auraInstanceID, 1, 999) when it exists, else the raw value. The color can't be
--                    computed from a secret, so the last known color is kept, marked "estimated".
--                    If SetText rejects it, the last known count is shown, "estimated".
--   no count      -> last known count, "estimated"; none known: "?" present
-- Time is still tracked (and snapshot-estimated): when it runs out, the cell goes gray.
---------------------------------------------------------------------------
local chargeRender = {} -- [method] = count, this session

local function countCharge(method)
	if not chargeRender[method] then
		ns:Diagnose("charges:" .. method, "Group Buffs timers: charges rendered via " .. method .. " (" .. Buffs:GetSituation() .. ").", MODULE_ID)
	end
	chargeRender[method] = (chargeRender[method] or 0) + 1
end

local function chargeToken(current, max)
	if not (current and max and max > 0) then return "buff.unknown" end
	local fraction = current / max
	-- <= so that 1 of 20 charges (exactly 5%) is already critical.
	return (fraction > WARN_FRACTION and "buff.good") or (fraction > CRITICAL_FRACTION and "buff.warn") or "buff.critical"
end

local countBlocked = false -- GetAuraApplicationDisplayCount errored in combat: don't call it again in combat

local function setSecretCount(cell, unit, entry)
	local getCount = C_UnitAuras and C_UnitAuras.GetAuraApplicationDisplayCount
	local ok, err
	local id = entry.instanceRaw
	local lockdown = InCombatLockdown and InCombatLockdown()
	-- The instance ID may be secret: test IsSecret first, never compare it.
	if getCount and not (countBlocked and lockdown) and (PathPack.IsSecret(id) or id ~= nil) then
		ok, err = pcall(function() cell.text:SetText(getCount(unit, id, 1, 999)) end)
		if ok and hasText(cell.text) then return "SetText(GetAuraApplicationDisplayCount) with a secret count" end
		if not ok and lockdown then
			countBlocked = true
			ns:Diagnose("countBlocked", "Group Buffs timers: GetAuraApplicationDisplayCount is blocked in combat (" .. tostring(err) .. "); charge counts show the last known value, estimated.", MODULE_ID)
		end
	end
	if PathPack.IsSecret(entry.chargesRaw) then
		ok = pcall(cell.text.SetText, cell.text, entry.chargesRaw)
		if ok and hasText(cell.text) then return "SetText(secret " .. tostring(entry.chargeField) .. ")" end
	end
	return nil
end

-- Returns true when the cell was drawn as a charge cell.
local function renderCharges(cell, unit, def, entry)
	if entry.timing == "estimated" and entry.expiration - GetTime() <= 0 then
		cell.bg:SetVertexColor(Theme:Get("buff.missing"))
		setText(cell, "-")
		count("snapshot expired", def, "snapshot (estimated)")
		return true
	end
	local timeSource = entry.estimated and "snapshot (estimated)" or "live"
	if entry.charges then
		cell.bg:SetVertexColor(Theme:Get(chargeToken(entry.charges, entry.chargeMax)))
		setText(cell, tostring(entry.charges))
		setEstimated(cell, entry.estimated == true)
		countCharge("plain count")
		count("charges: live count", def, timeSource)
		return true
	end
	cell.bg:SetVertexColor(Theme:Get(chargeToken(entry.lastCharges, entry.chargeMax)))
	if entry.chargesSecret then
		setText(cell, "")
		local method = setSecretCount(cell, unit, entry)
		if method then
			setEstimated(cell, true) -- live count, but the color is the last known one
			cell.text:SetTextColor(Theme:Get("text.primary"))
			countCharge(method)
			count("charges: secret count via SetText", def, "widget")
			return true
		end
		countCharge("last known count (the live count could not be shown)")
	end
	if entry.lastCharges then
		setText(cell, tostring(entry.lastCharges))
		setEstimated(cell, true)
		count("charges: last known (estimated)", def, "snapshot (estimated)")
		return true
	end
	renderPresentUnknown(cell)
	count("charges: unknown", def, "unknown")
	return true
end

-- Duration objects are only evaluated out of combat (0.4.0).
local function widgetAllowed()
	return not (Buffs.InCombat and Buffs.InCombat())
end

local function renderCell(cell, unit, def)
	local entry = Buffs:GetEntry(unit, def)
	local member = Buffs:GetMember(unit)
	cell.stripe:Hide()
	setEstimated(cell, false)
	if entry.state == "missing" then
		cell.bg:SetVertexColor(Theme:Get("buff.missing"))
		setText(cell, "-")
		count("missing", def, entry.source == "snapshot" and "snapshot (estimated)" or "live")
	elseif entry.state == "unknown" then
		cell.bg:SetVertexColor(Theme:Get("buff.unknown"))
		setText(cell, "?")
		count("unknown (secret)", def, "unknown")
	elseif def.display == "charges" and renderCharges(cell, unit, def, entry) then
		-- drawn as a charge count
	elseif entry.timing == "readable" then
		renderTime(cell, math.max(0, entry.expiration - GetTime()), entry.duration)
		count("live", def, "live")
	elseif entry.timing == "permanent" then
		cell.bg:SetVertexColor(Theme:Get("buff.good"))
		setText(cell, "on")
		setEstimated(cell, entry.estimated == true)
		count("permanent", def, entry.estimated and "snapshot (estimated)" or "live")
	elseif entry.timing == "estimated" then
		local remaining = entry.expiration - GetTime()
		if entry.durationObject and widgetAllowed() and widget.state ~= "failed" and renderWidget(cell, entry.durationObject) then
			count("widget (preferred over snapshot)", def, "widget")
		elseif remaining <= 0 then
			-- Snapshot ran out in combat: expired, never negative. The engine rescans to confirm.
			cell.bg:SetVertexColor(Theme:Get("buff.missing"))
			setText(cell, "-")
			count("snapshot expired", def, "snapshot (estimated)")
		else
			renderTime(cell, remaining, entry.duration)
			setEstimated(cell, true)
			count("snapshot (estimated)", def, "snapshot (estimated)")
		end
	elseif entry.durationObject and widgetAllowed() and renderWidget(cell, entry.durationObject) then
		count("widget", def, "widget")
	else
		renderPresentUnknown(cell)
		count("present, time unknown", def, "unknown")
	end
	local dim = member and not Buffs.IsCastable(member)
	cell:SetAlpha(dim and 0.5 or 1)
end

local function render()
	if not (running and window and window:IsShown()) then return end
	wipe(renderStats)
	wipe(sourceStats)
	local tr, tg, tb = Theme:Get("text.primary")
	for _, row in ipairs(rows) do
		local member = Buffs:GetMember(row.unit)
		row.name:SetText(member and member.name or row.unit)
		local r, g, b = Buffs.ClassColor(member and member.class)
		if member and not Buffs.IsCastable(member) then
			row.name:SetTextColor(0.5, 0.5, 0.5)
		else
			row.name:SetTextColor(r or tr, g or tg, b or tb)
		end
		for col, def in ipairs(columns) do
			local cell = row.cells[col]
			if cell and cell:IsShown() then
				cell.text:SetTextColor(tr, tg, tb)
				cell.minText:SetTextColor(tr, tg, tb)
				cell.secText:SetTextColor(tr, tg, tb)
				renderCell(cell, row.unit, def)
			end
		end
	end
end

---------------------------------------------------------------------------
-- Layout (non-secure: fine in combat)
---------------------------------------------------------------------------
local function layout()
	if not window then return end
	wipe(columns)
	local defs = Buffs:GetActiveDefinitions()
	for _, def in ipairs(defs) do if not def.selfOnly then columns[#columns + 1] = def end end
	for _, def in ipairs(defs) do if def.selfOnly then columns[#columns + 1] = def end end

	for _, row in ipairs(rowPool) do
		row.name:Hide()
		for _, cell in ipairs(row.cells) do cell:Hide() end
	end
	for _, header in ipairs(headerPool) do header:Hide() end
	for _, icon in ipairs(iconPool) do icon:Hide() end
	wipe(rows)

	local y = PADDING
	local x0 = PADDING + NAME_WIDTH + CELL_GAP
	for col, def in ipairs(columns) do
		local icon = getColumnIcon(col)
		icon:ClearAllPoints()
		icon:SetPoint("TOP", window, "TOPLEFT", x0 + (col - 1) * (CELL_WIDTH + CELL_GAP) + CELL_WIDTH / 2, -y)
		icon:SetTexture(def.icon)
		icon:Show()
	end
	y = y + ICON_ROW_HEIGHT + 2

	local rowIndex, headerIndex = 0, 0
	local sections = Buffs:GetSections()
	for _, section in ipairs(sections) do
		if #sections > 1 then
			headerIndex = headerIndex + 1
			local header = getHeader(headerIndex)
			header:ClearAllPoints()
			header:SetPoint("TOPLEFT", window, "TOPLEFT", PADDING, -y)
			header:SetText(shortTitle(section))
			header:SetTextColor(Theme:Get("text.secondary"))
			header:Show()
			y = y + HEADER_HEIGHT
		end
		for _, unit in ipairs(section.units) do
			rowIndex = rowIndex + 1
			local row = getRow(rowIndex)
			row.unit = unit
			row.name:ClearAllPoints()
			row.name:SetPoint("TOPLEFT", window, "TOPLEFT", PADDING, -(y + 1))
			row.name:SetHeight(CELL_HEIGHT)
			row.name:Show()
			for col, def in ipairs(columns) do
				local cell = getCell(row, col)
				cell.unit, cell.def = unit, def
				if Buffs.AppliesTo(def, unit) then
					cell:ClearAllPoints()
					cell:SetPoint("TOPLEFT", window, "TOPLEFT", x0 + (col - 1) * (CELL_WIDTH + CELL_GAP), -y)
					cell:Show()
				else
					cell:Hide()
				end
			end
			rows[#rows + 1] = row
			y = y + CELL_HEIGHT + ROW_GAP
		end
	end
	local width = x0 + #columns * (CELL_WIDTH + CELL_GAP) - CELL_GAP + PADDING
	window:SetSize(math.max(width, 90), y + PADDING - ROW_GAP)
	render()
end

local function updateVisibility()
	if not window then return end
	local show = running and #Buffs:GetActiveDefinitions() > 0
	if show and not window:IsShown() then
		window:Show()
		layout()
	elseif not show and window:IsShown() then
		if GameTooltip:IsOwned(window) then GameTooltip:Hide() end
		window:Hide()
	end
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function legendLine(token, text)
	local r, g, b = Theme:Get(token)
	GameTooltip:AddLine(text, r, g, b)
end

local function fillTooltip(owner)
	if not owner:TooltipsEnabled() then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local pr, pg, pb = Theme:Get("text.primary")
	local sr, sg, sb = Theme:Get("text.secondary")
	GameTooltip:SetText("Group Buff Timers", pr, pg, pb)
	legendLine("buff.good", "More than 25% left")
	legendLine("buff.warn", "5% to 25% left")
	legendLine("buff.critical", "Less than 5% left")
	legendLine("buff.missing", "- : doesn't have it")
	legendLine("buff.unknown", "? : hidden from addons right now")
	legendLine("buff.estimated", "Corner dot: estimated (combat), counted down from the last real value")
	legendLine("buff.good", "Green edge + ? : present, time left unknown")
	GameTooltip:AddLine("Drag to move. Cast buffs from /pathpack buffs.", sr, sg, sb, true)
	GameTooltip:Show()
end

local function applyTheme()
	if not window then return end
	window:ApplyTheme()
	buildCurves()
	for _, row in ipairs(rowPool) do
		applyFont(row.name, -2)
		for _, cell in ipairs(row.cells) do
			for _, fs in ipairs({ cell.text, cell.minText, cell.secText }) do applyFont(fs, -3) end
		end
	end
	for _, header in ipairs(headerPool) do applyFont(header, -3) end
	if window:IsShown() then layout() end
end

local function createWindow()
	local f = ns.Panel:Create({
		key = FEATURE_ID,
		name = "PathPackBuffTimersFrame",
		defaultPoint = { "TOPLEFT", "TOPLEFT", 16, -220 },
		strata = "MEDIUM",
	})
	f:SetScript("OnEnter", fillTooltip)
	f:SetScript("OnLeave", function() GameTooltip:Hide() end)
	window = f
	buildCurves()
	return f
end

Buffs:OnChanged(function(reason)
	if not running then return end
	if reason == "defs" then
		updateVisibility()
		if window and window:IsShown() then layout() end
	elseif reason == "roster" then
		if window and window:IsShown() then layout() end
	end
	-- "auras" / "flags": the 1 second ticker redraws.
end)

Theme:OnChanged(function()
	if window then applyTheme() end
end)

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
local function getStatus()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
	if not running then
		add("Window: hidden (feature off)")
		return lines
	end
	local reason = Buffs:GetInactiveReason()
	if reason then
		add("Window: hidden (quiet: %s)", reason)
	else
		add("Window: %s, %d rows x %d buff columns", (window and window:IsShown()) and "shown" or "hidden", #rows, #columns)
	end
	local state = ns:GetFrameState(FEATURE_ID)
	if state and state.point then
		add("Position: saved (%s, %.0f, %.0f)", tostring(state.point), state.x or 0, state.y or 0)
	else
		add("Position: default (not moved yet)")
	end
	add("Secret-timer curves: %s", curves and "ready (C_CurveUtil)" or ("unavailable (" .. tostring(curveError) .. ")"))
	if fallbackError then add("Cooldown fallback error: %s", fallbackError) end
	local parts = {}
	for method, n in pairs(renderStats) do parts[#parts + 1] = ("%s %d"):format(method, n) end
	table.sort(parts)
	add("Last redraw: %s", #parts > 0 and table.concat(parts, "; ") or "nothing drawn yet")
	local defsParts = {}
	for name, per in pairs(sourceStats) do
		local p = {}
		for source, n in pairs(per) do p[#p + 1] = ("%s %d"):format(source, n) end
		table.sort(p)
		defsParts[#defsParts + 1] = name .. ": " .. table.concat(p, ", ")
	end
	table.sort(defsParts)
	add("Source per buff (last redraw): %s", #defsParts > 0 and table.concat(defsParts, "; ") or "nothing drawn yet")
	add("Widget path: %s (%s); out of combat only%s", widget.state, widget.reason, widgetAllowed() and "" or " (in combat now: snapshots)")
	add("Widget path (engine): %s", Buffs:GetWidgetDiagnosis())
	local numbers = countdownNumbersOn()
	add("Cooldown countdown numbers (CVar countdownForCooldowns): %s", numbers == nil and "unknown" or (numbers and "on" or "off"))
	add("In-combat presence check: %s", Buffs:GetPresenceCheckText())
	for _, def in ipairs(columns) do
		if def.display == "charges" then
			local info = Buffs:GetChargeInfo(def)
			local secretSeen = info and next(info.secret) ~= nil
			local methods = {}
			for method, n in pairs(chargeRender) do methods[#methods + 1] = ("%s %d"):format(method, n) end
			table.sort(methods)
			add("Charges (%s): field %s, current %s / max %s; secret in combat: %s; rendered via: %s", def.displayName,
				tostring(info and info.field or "not seen yet"), tostring(info and info.current or "?"), tostring(info and info.max or "?"),
				secretSeen and "yes" or "not seen", #methods > 0 and table.concat(methods, "; ") or "not drawn yet")
		end
	end
	add("Thresholds: good > %d%%, warn %d-%d%%, critical < %d%%", WARN_FRACTION * 100, CRITICAL_FRACTION * 100, WARN_FRACTION * 100, CRITICAL_FRACTION * 100)
	return lines
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local function onEnable()
	running = true
	if not window then createWindow() end
	window:RestorePosition()
	window:ApplyTheme()
	Buffs:Acquire(FEATURE_ID)
	updateVisibility()
	if ticker then ticker:Cancel() end
	ticker = C_Timer.NewTicker(TICK_INTERVAL, function()
		ns.SafeCall(updateVisibility)
		ns.SafeCall(render)
	end)
end

local function onDisable()
	running = false
	if ticker then ticker:Cancel() ticker = nil end
	Buffs:Release(FEATURE_ID)
	if window then
		if GameTooltip:IsOwned(window) then GameTooltip:Hide() end
		window:Hide()
	end
end

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Group Buffs: Timers",
	description = "A small movable window with one row per group member and how long each of your class's buffs has left (for example 24m or 45s): green, yellow under 25%, red under 5%, gray when missing, ? when the game hides it. Shown when one of your class packs provides buffs you know.",
	parent = "groupBuffsMenu",       -- a switch on the Group Buffs page; runs only while Group Buffs is on
	optionLabel = "Show timer grid",
	optionSub = "Green > 25% \194\183 yellow 5\226\128\14725% \194\183 red < 5%",
	defaultEnabled = true,
	OnEnable = onEnable,
	OnDisable = onDisable,
	GetStatus = getStatus,
})

ns.Panel:Describe(FEATURE_ID, {
	title = "Group Buffs timers",
	order = 40,
	isShown = function()
		return PathPack:IsFeatureEnabled(MODULE_ID, FEATURE_ID) and PathPack:IsFeatureEnabled(MODULE_ID, "groupBuffsMenu")
	end,
	setShown = function(show)
		if show and not PathPack:IsFeatureEnabled(MODULE_ID, "groupBuffsMenu") then
			PathPack:SetFeatureEnabled(MODULE_ID, "groupBuffsMenu", true)
		end
		PathPack:SetFeatureEnabled(MODULE_ID, FEATURE_ID, show)
	end,
})
