-- PathPack core: the unified debug log. One in-memory log for PathPack and every PathPack addon,
-- shown in a copyable window. Replaces the dev-build-only Dev/DevLog.lua and ships in every build.
--
-- Public API (additive; API_VERSION stays 2, check `type(PathPack.DebugLog) == "function"`):
--   PathPack:DebugLog(source, text)      appends text (any number of lines) under a source name,
--                                         e.g. "PathPack", "PathPack - UI". Never prints to chat.
--   PathPack:OpenDebugLog([source])      opens the window, filtered to `source` if given.
--   PathPack:AddDebugLogHeader(source, fn)  fn() returns an array of lines added to the header
--                                         block of every copy (versions, schemas, ...).
--
-- What lands in the log:
--   - PathPack:DebugLog lines;
--   - PathPack:Debug(msg, moduleId) and ns:Diagnose (once per key) lines: these no longer go to
--     chat. Chat gets at most one pointer per session: "PathPack: debug log updated — /pathpack debug";
--   - every line PathPack prints to chat (Print, status, help), as the dev log did;
--   - every error caught by ns.SafeCall, with its stack (the error still reaches the default
--     handler: popups, BugSack).
-- Source of a module's lines: nil or "General" -> "PathPack", otherwise "PathPack - <moduleId>"
-- ("PathPack - Priest", "PathPack - UI").
--
-- Lines are kept in memory only (reset on reload), timestamped HH:MM:SS, color codes stripped,
-- capped at MAX_LINES (oldest dropped). Never saved to SavedVariables.
--
-- Window (built on first open, key "debugLog"): themed with the settings widget kit, Expressway,
-- movable by its header, resizable from the bottom-right grip (size saved per character), scrolls,
-- Escape closes it. The body is a read-only multi-line text box holding the log as plain text, so
-- Ctrl+A / Ctrl+C work. Buttons: Select all (focus + highlight everything), Clear, and a source menu
-- (All, PathPack, PathPack - UI, any source that has logged).
local ADDON_NAME, ns = ...
local PathPack = ns.PathPack

local MAX_LINES = 2000
local TRIM_SLACK = 200 -- trim in batches so a full log doesn't copy on every line
local KEY = "debugLog"
local FRAME_NAME = "PathPackDebugLogFrame"
local DEFAULT_W, DEFAULT_H = 720, 460
local MIN_W, MIN_H = 460, 260
local HEADER_H, FOOTER_H = 28, 36
local ALL = "All"

local entries = {}  -- { stamp, source, text }
local dropped = 0
local sources, sourceOrder = {}, {} -- every source that has logged, plus the defaults
local headerProviders = {}          -- { source, fn }
local window
local filter                        -- nil = All
local pointerShown = false

local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
local getNumAddOns = (C_AddOns and C_AddOns.GetNumAddOns) or GetNumAddOns
local getAddOnInfo = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo

local DebugLog = {}
ns.DebugLog = DebugLog

local function addSource(source)
	if not sources[source] then
		sources[source] = true
		sourceOrder[#sourceOrder + 1] = source
	end
end
addSource("PathPack")
addSource("PathPack - UI")

-- Source name for a module id (see the header comment).
function DebugLog.SourceFor(moduleId)
	if moduleId == nil or moduleId == ns.GENERAL_MODULE_ID or moduleId == "General" then return "PathPack" end
	return "PathPack - " .. tostring(moduleId)
end

---------------------------------------------------------------------------
-- Capture
---------------------------------------------------------------------------
local function strip(text)
	text = tostring(text)
	text = text:gsub("|c%x%x%x%x%x%x%x%x", "")
	text = text:gsub("|r", "")
	text = text:gsub("|T.-|t", "")
	text = text:gsub("|A.-|a", "")
	text = text:gsub("|H.-|h(.-)|h", "%1")
	text = text:gsub("||", "|")
	return text
end

local function trim()
	if #entries <= MAX_LINES + TRIM_SLACK then return end
	local excess = #entries - MAX_LINES
	local kept = {}
	for i = excess + 1, #entries do kept[#kept + 1] = entries[i] end
	entries = kept
	dropped = dropped + excess
end

local refreshLater -- forward

local function add(source, text)
	source = tostring(source or "PathPack")
	addSource(source)
	local stamp = date("%H:%M:%S")
	for part in (strip(text) .. "\n"):gmatch("(.-)\r?\n") do
		entries[#entries + 1] = { stamp, source, part }
	end
	trim()
	if refreshLater then refreshLater() end
end
DebugLog.Add = add

function DebugLog.IsShown()
	return window ~= nil and window:IsShown()
end

-- One chat pointer per session, the first time a debug line is logged while the window is closed.
function DebugLog.Announce()
	if pointerShown or DebugLog.IsShown() then return end
	pointerShown = true
	PathPack:Print("debug log updated — /pathpack debug")
end

-- Chat lines PathPack prints, and errors caught by ns.SafeCall (Core/API.lua).
ns.logSink = function(line, source)
	add(source or "PathPack", line)
end

ns.errorSink = function(message, stack)
	add("PathPack", "LUA ERROR: " .. tostring(message))
	if stack and stack ~= "" then add("PathPack", "Stack:\n" .. tostring(stack)) end
end

---------------------------------------------------------------------------
-- Header
---------------------------------------------------------------------------
local RELEVANT_ADDONS = {
	"ElvUI", "ElvUI_Libraries", "Masque", "Masque_ElvUI", "MasqueBlizzBars", "BlizzBuffsFacade",
	"Bartender4", "Dominos", "!BugGrabber", "BugSack", "Plater", "Questie", "RXPGuides",
}

local function safe(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, a, b, c, d = pcall(fn, ...)
	if not ok then return nil end
	if PathPack.IsSecret(a) then a = "secret" end
	return a, b, c, d
end

local function version(name)
	local v = safe(getMetadata, name, "Version")
	if v == nil then return "(no version)" end
	v = tostring(v):gsub("^[vV]", "")
	return "v" .. v
end

-- PathPack and every loaded PathPack addon ("PathPack-..."), with versions.
local function pathPackAddons()
	local out = {}
	local n = safe(getNumAddOns) or 0
	for i = 1, n do
		local name = safe(getAddOnInfo, i)
		if type(name) == "string" and name:find("^PathPack") and name ~= ADDON_NAME then
			out[#out + 1] = safe(isLoaded, name) and (name .. " " .. version(name)) or (name .. ": not loaded")
		end
	end
	table.sort(out)
	return out
end

local function ruleset()
	local rules = Enum and Enum.GameRule
	if not (rules and C_GameRules and C_GameRules.IsGameRuleActive) then return nil end
	local function active(name)
		return rules[name] ~= nil and safe(C_GameRules.IsGameRuleActive, rules[name]) and true or false
	end
	if active("HardcoreRuleset") then return "Hardcore" end
	local rp, pvp = active("RPRuleset"), active("PvPRuleset")
	if rp and pvp then return "RP-PvP" end
	if rp then return "RP" end
	if pvp then return "PvP" end
	return "PvE"
end

-- "Name Surname · PvE ruleset" on WoW Forever (surnames, rulesets), "Name-Realm" elsewhere.
local function characterDisplay()
	local name, second = safe(UnitNameUnmodified, "player")
	if type(name) ~= "string" then name, second = safe(UnitName, "player") end
	name = type(name) == "string" and name or "Unknown"
	if safe(RegionalUniqueNamesEnabled) then
		local full = (type(second) == "string" and second ~= "") and (name .. " " .. second) or name
		local r = ruleset()
		return r and (full .. " · " .. r .. " ruleset") or full
	end
	local realm = safe(GetRealmName)
	return (type(realm) == "string" and realm ~= "") and (name .. "-" .. realm) or name
end

local function header()
	local out = {}
	local function h(fmt, ...) out[#out + 1] = fmt:format(...) end
	local gameVersion, build, buildDate, interface = safe(GetBuildInfo)
	local _, classFile = safe(UnitClass, "player")
	local race = safe(UnitRace, "player")
	local level = safe(UnitLevel, "player")
	local inInstance, instanceType = safe(IsInInstance)
	local inCombat = (InCombatLockdown and InCombatLockdown()) and true or false

	h("=== PathPack debug log (copied %s) ===", date("%Y-%m-%d %H:%M:%S"))
	h("PathPack %s, API_VERSION %s", version(ADDON_NAME), tostring(PathPack.API_VERSION))
	local subs = pathPackAddons()
	h("PathPack addons: %s", #subs > 0 and table.concat(subs, "; ") or "none")
	local charDB = PathPackCharDB
	local ttl = type(charDB) == "table" and type(charDB.ttlHistory) == "table" and charDB.ttlHistory.version
	h("PathPack data: TTL history v%s", tostring(ttl or "-"))
	h("Client: WOW_PROJECT_ID %s, interface %s, version %s build %s (%s), locale %s", tostring(WOW_PROJECT_ID), tostring(interface),
		tostring(gameVersion), tostring(build), tostring(buildDate), tostring(safe(GetLocale)))
	h("Character: %s, level %s %s %s", characterDisplay(), tostring(level), tostring(race), tostring(classFile))
	h("When copied: %s, %s", inCombat and "in combat" or "out of combat",
		inInstance and ("in instance (" .. tostring(instanceType) .. ")") or "open world")
	local addons = {}
	for _, name in ipairs(RELEVANT_ADDONS) do
		if safe(isLoaded, name) then addons[#addons + 1] = name .. " " .. version(name) end
	end
	h("Other addons: %s", #addons > 0 and table.concat(addons, "; ") or "none of the usual ones loaded")
	for _, p in ipairs(headerProviders) do
		local ok, lines = pcall(p.fn)
		if not ok then
			h("%s: header error %s", p.source, tostring(lines))
		elseif type(lines) == "table" then
			for _, line in ipairs(lines) do h("%s: %s", p.source, strip(line)) end
		end
	end
	h("Filter: %s · %d lines in the log%s (max %d, since the last reload)", filter or ALL, #entries,
		dropped > 0 and (", " .. dropped .. " older dropped") or "", MAX_LINES)
	h("=== log ===")
	return table.concat(out, "\n")
end

local function fullText()
	local body = {}
	for _, e in ipairs(entries) do
		if filter == nil or e[2] == filter then
			body[#body + 1] = ("%s [%s] %s"):format(e[1], e[2], e[3])
		end
	end
	if #body == 0 then body[1] = "(nothing logged" .. (filter and (" by " .. filter) or "") .. " yet)" end
	return header() .. "\n" .. table.concat(body, "\n")
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local styled = { texts = {}, textures = {}, buttons = {} } -- restyled on theme changes

local function kit() return ns.SettingsKit end

local function newText(parent, px, token, bold)
	local fs = kit().newText(parent, px, token, bold)
	styled.texts[#styled.texts + 1] = fs
	return fs
end

local function colorTex(tex, token)
	kit().colorTex(tex, token)
	styled.textures[#styled.textures + 1] = tex
	return tex
end

local function newButton(parent, label, width, opts)
	local b = kit().createButton(parent, label, width, 20, opts)
	styled.buttons[#styled.buttons + 1] = b
	return b
end

local function styleEdit(edit)
	local Theme = PathPack.Theme
	local _, size = Theme:Get("font.primary")
	Theme:ApplyFont(edit, "font.primary", 11 - (type(size) == "number" and size or 12))
	edit:SetTextColor(Theme:Get("text.primary"))
end

local function restyle()
	if not window then return end
	local k = kit()
	window:ApplyTheme()
	for _, fs in ipairs(styled.texts) do k.setTextStyle(fs) end
	for _, tex in ipairs(styled.textures) do k.setTexToken(tex, tex.ppToken) end
	for _, b in ipairs(styled.buttons) do
		k.setTexToken(b.bg, b.bg.ppToken)
		k.setBorderToken(b.edges, b.borderToken)
		k.setTextStyle(b.text)
	end
	styleEdit(window.edit)
	window.ColorMenu()
end

-- WoW addons can't write to the clipboard: "Select all" focuses the box and highlights the text,
-- and the player presses Ctrl+C.
local function highlightAll()
	if not (window and window:IsShown()) then return end
	window.edit:SetFocus()
	window.edit:SetCursorPosition(0)
	window.edit:HighlightText()
	window.scroll:SetScroll(0)
end

local shownCount = 0

local function updateInfo()
	if not window then return end
	local newLines = #entries - shownCount
	window.info:SetText(("%d lines%s.%s"):format(#entries, dropped > 0 and (" (" .. dropped .. " older dropped)") or "",
		newLines > 0 and (" %d new: Select all includes them."):format(newLines) or " Select all, then Ctrl+C."))
end

local function refresh()
	if not window then return end
	window.content = fullText()
	window.edit:SetText(window.content)
	window.filterButton.text:SetText("Source: " .. (filter or ALL))
	shownCount = #entries
	updateInfo()
	C_Timer.After(0, function()
		if window then window.scroll:SetContentHeight((window.edit:GetHeight() or 0) + 4) end
	end)
end

local function selectAll()
	if not window then return end
	refresh() -- include lines logged since the window opened
	highlightAll()
	C_Timer.After(0, highlightAll) -- the click can take focus from the box: again next frame
	window.hint:Show()
	local shownAt = GetTime()
	window.hintShownAt = shownAt
	C_Timer.After(5, function()
		if window and window.hintShownAt == shownAt then window.hint:Hide() end
	end)
end

local function setFilter(source)
	filter = (source ~= ALL) and source or nil
	if window then
		window.menu:Hide()
		refresh()
		window.scroll:SetScroll(0)
	end
end

-- Source menu: a list of buttons that opens above the Source button.
local function toggleMenu()
	local menu = window.menu
	if menu:IsShown() then menu:Hide() return end
	local items = { ALL }
	for _, s in ipairs(sourceOrder) do items[#items + 1] = s end
	for i, label in ipairs(items) do
		local b = menu.items[i]
		if not b then
			b = newButton(menu, "", 150)
			b:SetScript("OnClick", function(self) setFilter(self.source) end)
			menu.items[i] = b
		end
		b.source = label
		b.text:SetText(label == (filter or ALL) and ("› " .. label) or label)
		b:ClearAllPoints()
		b:SetPoint("BOTTOMLEFT", menu, "BOTTOMLEFT", 4, 4 + (#items - i) * 22)
		b:Show()
	end
	for i = #items + 1, #menu.items do menu.items[i]:Hide() end
	menu:SetSize(158, #items * 22 + 6)
	menu:Show()
	menu:Raise()
end

local function restoreSize(f)
	local s = ns:GetFrameState(KEY)
	local w = s and tonumber(s.w) or DEFAULT_W
	local h = s and tonumber(s.h) or DEFAULT_H
	f:SetSize(math.max(MIN_W, w), math.max(MIN_H, h))
end

local function createWindow()
	local k = kit()
	local f = ns.Panel:Create({ key = KEY, name = FRAME_NAME, defaultPoint = { "CENTER", "CENTER", 0, 0 }, strata = "DIALOG" })
	f:SetToplevel(true)
	f:SetResizable(true)
	if f.SetResizeBounds then
		f:SetResizeBounds(MIN_W, MIN_H)
	elseif f.SetMinResize then
		f:SetMinResize(MIN_W, MIN_H)
	end
	restoreSize(f)
	window = f

	-- Header (drag handle)
	local head = CreateFrame("Frame", nil, f)
	head:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", f, "TOPRIGHT", -1, -1)
	head:SetHeight(HEADER_H - 1)
	head.bg = colorTex(head:CreateTexture(nil, "BACKGROUND"), "panel.head")
	head.bg:SetAllPoints(head)
	head.line = colorTex(head:CreateTexture(nil, "BORDER"), "panel.border")
	head.line:SetPoint("BOTTOMLEFT"); head.line:SetPoint("BOTTOMRIGHT"); head.line:SetHeight(1)
	f:SetDragHandle(head)
	head.title = newText(head, 13, "text.primary", true)
	head.title:SetPoint("LEFT", head, "LEFT", 10, 0)
	head.title:SetText("PathPack debug log")
	head.close = CreateFrame("Button", nil, head)
	head.close:SetSize(20, 20)
	head.close:SetPoint("RIGHT", head, "RIGHT", -5, 0)
	head.close.text = newText(head.close, 13, "text.secondary")
	head.close.text:SetPoint("CENTER", head.close, "CENTER", 0, 1)
	head.close.text:SetText("x")
	head.close:SetScript("OnClick", function() f:Hide() end)
	f.head = head

	-- Body: themed scroll area holding a read-only multi-line text box.
	local scroll = k.createScrollArea(f)
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -(HEADER_H + 6))
	scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, FOOTER_H + 2)
	f.scroll = scroll
	local edit = CreateFrame("EditBox", nil, scroll.child)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	if edit.SetMaxLetters then edit:SetMaxLetters(0) end
	styleEdit(edit) -- before any SetText
	edit:SetPoint("TOPLEFT", scroll.child, "TOPLEFT", 0, 0)
	edit:SetPoint("TOPRIGHT", scroll.child, "TOPRIGHT", -10, 0)
	edit:SetTextInsets(2, 2, 2, 2)
	edit:SetScript("OnEscapePressed", function() f:Hide() end)
	-- Read-only: typing restores the log text and re-selects it.
	edit:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			self:SetText(f.content or "")
			self:HighlightText()
		end
	end)
	-- A multi-line edit box grows with its text; the scroll range follows it.
	edit:SetScript("OnSizeChanged", function(self, _, h) scroll:SetContentHeight((h or self:GetHeight() or 0) + 4) end)
	scroll:SetScript("OnMouseDown", function() edit:SetFocus() end)
	f.edit = edit

	-- Footer
	f.footLine = colorTex(f:CreateTexture(nil, "BORDER"), "panel.border")
	f.footLine:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, FOOTER_H)
	f.footLine:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, FOOTER_H)
	f.footLine:SetHeight(1)
	f.selectAll = newButton(f, "Select all", 80)
	f.selectAll:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 8, 8)
	f.selectAll:SetScript("OnClick", selectAll)
	f.clear = newButton(f, "Clear", 56, { textToken = "danger", tooltip = { "Clear", "Empties the log (only the selected source while filtered)." } })
	f.clear:SetPoint("LEFT", f.selectAll, "RIGHT", 6, 0)
	f.clear:SetScript("OnClick", function()
		if filter then
			local kept = {}
			for _, e in ipairs(entries) do
				if e[2] ~= filter then kept[#kept + 1] = e end
			end
			entries = kept
		else
			wipe(entries)
			dropped = 0
		end
		refresh()
	end)
	f.filterButton = newButton(f, "Source: All", 150)
	f.filterButton:SetPoint("LEFT", f.clear, "RIGHT", 6, 0)
	f.filterButton:SetScript("OnClick", toggleMenu)
	f.info = newText(f, 10, "text.secondary")
	f.info:SetPoint("LEFT", f.filterButton, "RIGHT", 10, 0)
	f.info:SetPoint("RIGHT", f, "RIGHT", -28, 0)
	f.hint = newText(f, 12, "accent", true)
	f.hint:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -28, FOOTER_H + 8)
	f.hint:SetText("Now press Ctrl+C")
	f.hint:Hide()

	local menu = CreateFrame("Frame", nil, f)
	menu:SetPoint("BOTTOMLEFT", f.filterButton, "TOPLEFT", -4, 2)
	menu:SetFrameLevel(f:GetFrameLevel() + 20)
	menu.bg = colorTex(menu:CreateTexture(nil, "BACKGROUND"), "panel.head")
	menu.bg:SetAllPoints(menu)
	-- Nearly opaque fill in the preset's background color, so the log doesn't show through.
	menu.fill = menu:CreateTexture(nil, "BACKGROUND", nil, -1)
	menu.fill:SetAllPoints(menu)
	k.addBorder(menu, "panel.border")
	menu.items = {}
	menu:Hide()
	f.menu = menu
	f.ColorMenu = function()
		local r, g, b = PathPack.Theme:Get("panel.background")
		menu.fill:SetColorTexture(r, g, b, 0.96)
	end
	f.ColorMenu()

	-- Resize grip (bottom-right)
	local grip = CreateFrame("Button", nil, f)
	grip:SetSize(14, 14)
	grip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -2, 2)
	grip.tex = colorTex(grip:CreateTexture(nil, "OVERLAY"), "text.secondary")
	grip.tex:SetSize(8, 2)
	grip.tex:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", -2, 4)
	grip.tex2 = colorTex(grip:CreateTexture(nil, "OVERLAY"), "text.secondary")
	grip.tex2:SetSize(2, 8)
	grip.tex2:SetPoint("BOTTOMRIGHT", grip, "BOTTOMRIGHT", -4, 2)
	grip:SetScript("OnMouseDown", function(_, button)
		if button == "LeftButton" then f:StartSizing("BOTTOMRIGHT") end
	end)
	grip:SetScript("OnMouseUp", function()
		f:StopMovingOrSizing()
		if f.SetUserPlaced then f:SetUserPlaced(false) end
		local s = ns:GetFrameState(KEY)
		if s then s.w, s.h = math.floor(f:GetWidth() + 0.5), math.floor(f:GetHeight() + 0.5) end
		f:SavePosition()
	end)

	f:SetScript("OnHide", function()
		edit:ClearFocus()
		menu:Hide()
	end)
	if UISpecialFrames then table.insert(UISpecialFrames, FRAME_NAME) end -- Escape closes it

	f:RestorePosition()
	PathPack.Theme:OnChanged(restyle)
	return f
end

-- Keeps the line count current while the window is open (throttled).
local infoPending = false
refreshLater = function()
	if infoPending or not (window and window:IsShown()) then return end
	infoPending = true
	C_Timer.After(0.5, function()
		infoPending = false
		updateInfo()
	end)
end

function DebugLog.Open(source)
	if not ns.SettingsKit then return end
	if not window then createWindow() end
	if source ~= nil then
		source = tostring(source)
		local wanted = source:lower()
		filter = source
		if wanted == "all" then filter = nil end
		for _, known in ipairs(sourceOrder) do
			if known:lower() == wanted then filter = known end
		end
	end
	window:Show()
	window:Raise()
	refresh()
	selectAll()
end

function DebugLog.Close()
	if window then window:Hide() end
end

function DebugLog.Count()
	return #entries
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------
-- PathPack:DebugLog(source, text): appends text under `source`. Never prints to chat.
function PathPack:DebugLog(source, text)
	if type(source) ~= "string" or source == "" then
		error("PathPack:DebugLog(source, text): source must be a non-empty string", 2)
	end
	add(source, text)
end

-- PathPack:OpenDebugLog([source]): opens the window, filtered to `source` when given.
function PathPack:OpenDebugLog(source)
	if source ~= nil and type(source) ~= "string" then
		error("PathPack:OpenDebugLog([source]): source must be a string or nil", 2)
	end
	DebugLog.Open(source)
end

-- PathPack:AddDebugLogHeader(source, fn): fn() -> array of lines for the header block.
function PathPack:AddDebugLogHeader(source, fn)
	if type(source) ~= "string" or type(fn) ~= "function" then
		error("PathPack:AddDebugLogHeader(source, fn): source must be a string and fn a function", 2)
	end
	addSource(source)
	headerProviders[#headerProviders + 1] = { source = source, fn = fn }
end

-- Listed on the settings Windows page (Panel loads after this file, so wait for login).
ns:On("PLAYER_LOGIN", function()
	if not ns.Panel then return end
	ns.Panel:Describe(KEY, {
		title = "Debug log",
		order = 90,
		isShown = DebugLog.IsShown,
		setShown = function(show)
			if show then DebugLog.Open() else DebugLog.Close() end
		end,
	})
end)
