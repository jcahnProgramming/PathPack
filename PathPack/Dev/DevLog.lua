--@debug@
-- PathPack DEV BUILDS ONLY: session log with a copy window.
--
-- Never shipped. PathPack.toc lists this file between "#@debug@" and "#@end-debug@", which the
-- CurseForge/BigWigs packager comments out in release builds; the whole file is also inside a
-- "--@debug@" block, so even a stray copy in a release zip is an inert comment.
--
-- While loaded it sets two core hooks (see Core/API.lua):
--   ns.logSink(line)             every line PathPack prints (Print, Debug, status, help, warnings)
--   ns.errorSink(message, stack) every error caught by ns.SafeCall (event handlers, feature
--                                OnEnable/OnDisable, slash handlers, timers); the core still
--                                forwards the error to the default handler (popups, BugSack)
-- Lines are kept in memory only (reset on reload), timestamped HH:MM:SS, color codes stripped,
-- capped at MAX_LINES (oldest dropped). /pathpack log or the settings window button opens it.
--
-- Loaded right after Core/API.lua so it sees nearly everything; the window itself is built on
-- first open with the core's Panel and Theme.
local _, ns = ...
local PathPack = ns.PathPack

local MAX_LINES = 2000
local TRIM_SLACK = 200 -- trim in batches so a full log doesn't copy on every line
local FRAME_NAME = "PathPackDevLogFrame"
local WIDTH, HEIGHT = 700, 460

local lines = {}
local dropped = 0
local window

local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded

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
	if #lines <= MAX_LINES + TRIM_SLACK then return end
	local excess = #lines - MAX_LINES
	local kept = {}
	for i = excess + 1, #lines do kept[#kept + 1] = lines[i] end
	lines = kept
	dropped = dropped + excess
end

local updateInfoLater -- forward

local function add(text)
	local stamp = date("%H:%M:%S")
	for part in (strip(text) .. "\n"):gmatch("(.-)\r?\n") do
		lines[#lines + 1] = stamp .. " " .. part
	end
	trim()
	if updateInfoLater then updateInfoLater() end
end

local refresh -- forward

ns.logSink = function(line)
	add(line)
end

ns.errorSink = function(message, stack)
	add("LUA ERROR: " .. tostring(message))
	if stack and stack ~= "" then add("Stack:\n" .. tostring(stack)) end
	if window and window:IsShown() then refresh() end
end

---------------------------------------------------------------------------
-- Header
---------------------------------------------------------------------------
local RELEVANT_ADDONS = {
	"PathPack-Priest", "ElvUI", "ElvUI_Libraries", "ElvUI_Options", "Masque", "Masque_ElvUI",
	"MasqueBlizzBars", "BlizzBuffsFacade", "Bartender4", "Dominos", "!BugGrabber", "BugSack",
	"Plater", "Questie", "RXPGuides",
}

local function safe(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, a, b, c, d = pcall(fn, ...)
	if not ok then return nil end
	if PathPack.IsSecret(a) then a = "secret" end
	return a, b, c, d
end

local function addonLine(name)
	local loaded = safe(isLoaded, name)
	local version = safe(getMetadata, name, "Version")
	if loaded then return ("%s %s"):format(name, version and ("v" .. tostring(version)) or "(no version)") end
	return name .. ": not loaded"
end

local function header()
	local out = {}
	local function h(fmt, ...) out[#out + 1] = fmt:format(...) end
	local _, _, _, interface = safe(GetBuildInfo)
	local gameVersion, build = safe(GetBuildInfo)
	local _, classFile = safe(UnitClass, "player")
	local race = safe(UnitRace, "player")
	local level = safe(UnitLevel, "player")
	local inInstance, instanceType = safe(IsInInstance)
	local inCombat = (InCombatLockdown and InCombatLockdown()) and true or false

	h("=== PathPack dev log (copied %s) ===", date("%Y-%m-%d %H:%M:%S"))
	h("PathPack v%s, PathPack-Priest %s, API_VERSION %s",
		tostring(PathPack.VERSION),
		(safe(isLoaded, "PathPack-Priest") and ("v" .. tostring(safe(getMetadata, "PathPack-Priest", "Version")))) or "not loaded",
		tostring(PathPack.API_VERSION))
	h("Client: interface %s, version %s build %s, locale %s", tostring(interface), tostring(gameVersion), tostring(build), tostring(safe(GetLocale)))
	h("Character: %s %s, level %s", tostring(race), tostring(classFile), tostring(level))
	h("When opened: %s, %s", inCombat and "in combat" or "out of combat",
		inInstance and ("in instance (" .. tostring(instanceType) .. ")") or "open world")
	h("Debug messages: %s", ns:IsDebugEnabled() and "on" or "off")
	local addons = {}
	for _, name in ipairs(RELEVANT_ADDONS) do addons[#addons + 1] = addonLine(name) end
	h("Addons: %s", table.concat(addons, "; "))
	h("Session lines: %d%s (max %d, since the last reload)", #lines, dropped > 0 and (", " .. dropped .. " older dropped") or "", MAX_LINES)
	h("=== log ===")
	return table.concat(out, "\n")
end

local function fullText()
	return header() .. "\n" .. table.concat(lines, "\n")
end

---------------------------------------------------------------------------
-- Copy window
---------------------------------------------------------------------------
local buttons = {}

local function makeButton(parent, label, onClick)
	local Theme = PathPack.Theme
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(80, 20)
	b.bg = b:CreateTexture(nil, "BACKGROUND")
	b.bg:SetAllPoints(b)
	b.bg:SetColorTexture(Theme:Get("panel.border"))
	b.text = b:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(b.text, "font.primary", -1)
	b.text:SetPoint("CENTER")
	b.text:SetText(label)
	b.text:SetTextColor(Theme:Get("text.primary"))
	b:SetScript("OnClick", onClick)
	b:SetScript("OnEnter", function(self) self.bg:SetColorTexture(Theme:Get("text.secondary")) self.bg:SetAlpha(0.35) end)
	b:SetScript("OnLeave", function(self) self.bg:SetColorTexture(Theme:Get("panel.border")) self.bg:SetAlpha(1) end)
	buttons[#buttons + 1] = b
	return b
end

-- WoW addons can't write to the clipboard: "Select all" focuses the box and highlights the text,
-- and the player presses Ctrl+C. Never claim anything was copied.
local function highlightAll()
	if not (window and window:IsShown()) then return end
	local edit = window.edit
	edit:SetFocus()
	edit:SetCursorPosition(0)
	edit:HighlightText()
	if window.scroll.SetVerticalScroll then window.scroll:SetVerticalScroll(0) end
end

local shownLines = 0 -- lines in the box at the last refresh

local function updateInfo()
	if not window then return end
	local newLines = #lines - shownLines
	window.info:SetText(("%d lines%s.%s"):format(#lines,
		dropped > 0 and (" (" .. dropped .. " older dropped)") or "",
		newLines > 0 and (" %d new since: Select all includes them."):format(newLines) or " Select all, then Ctrl+C."))
end

refresh = function()
	if not window then return end
	window.content = fullText()
	window.edit:SetText(window.content)
	shownLines = #lines
	updateInfo()
end

local function selectAll()
	if not window then return end
	refresh() -- include lines logged since the window opened (e.g. /pathpack status output)
	highlightAll()
	-- The click itself can take focus from the box: focus and highlight again next frame.
	C_Timer.After(0, highlightAll)
	window.hint:Show()
	window.hintShownAt = GetTime()
	local shownAt = window.hintShownAt
	C_Timer.After(5, function()
		if window and window.hintShownAt == shownAt then window.hint:Hide() end
	end)
end

local function createWindow()
	local Theme = PathPack.Theme
	local f = ns.Panel:Create({
		key = "devLog",
		name = FRAME_NAME,
		defaultPoint = { "CENTER", "CENTER", 0, 0 },
		strata = "DIALOG",
	})
	f:SetSize(WIDTH, HEIGHT)

	f.title = f:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.title, "font.primary")
	f.title:SetPoint("TOPLEFT", 8, -7)
	f.title:SetTextColor(Theme:Get("text.primary"))
	f.title:SetText("PathPack dev log (dev build only)")

	f.close = makeButton(f, "x", function() f:Hide() end)
	f.close:SetSize(18, 18)
	f.close:SetPoint("TOPRIGHT", -4, -4)

	local ok, scroll = pcall(CreateFrame, "ScrollFrame", "PathPackDevLogScroll", f, "UIPanelScrollFrameTemplate")
	if not ok or not scroll then
		scroll = CreateFrame("ScrollFrame", "PathPackDevLogScroll", f)
		scroll:EnableMouseWheel(true)
		scroll:SetScript("OnMouseWheel", function(self, delta)
			local range = self:GetVerticalScrollRange() or 0
			local value = math.max(0, math.min(range, self:GetVerticalScroll() - delta * 40))
			self:SetVerticalScroll(value)
		end)
	end
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -28)
	scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -28, 34)
	f.scroll = scroll

	local edit = CreateFrame("EditBox", nil, scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	if edit.SetMaxLetters then edit:SetMaxLetters(0) end
	Theme:ApplyFont(edit, "font.primary", -2) -- before any SetText
	edit:SetTextColor(Theme:Get("text.primary"))
	edit:SetWidth(WIDTH - 40)
	edit:SetTextInsets(2, 2, 2, 2)
	edit:SetScript("OnEscapePressed", function() f:Hide() end)
	-- Read-only: typing restores the log text and re-selects it.
	edit:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			self:SetText(f.content or "")
			self:HighlightText()
		end
	end)
	scroll:SetScrollChild(edit)
	scroll:SetScript("OnMouseDown", function() edit:SetFocus() end)
	f.edit = edit

	f.copy = makeButton(f, "Select all", selectAll)
	f.copy:SetPoint("BOTTOMLEFT", 8, 8)
	f.clear = makeButton(f, "Clear", function()
		wipe(lines)
		dropped = 0
		refresh()
		selectAll()
	end)
	f.clear:SetPoint("LEFT", f.copy, "RIGHT", 6, 0)

	f.info = f:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.info, "font.primary", -2)
	f.info:SetTextColor(Theme:Get("text.secondary"))
	f.info:SetPoint("LEFT", f.clear, "RIGHT", 10, 0)

	f.hint = f:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.hint, "font.primary")
	f.hint:SetTextColor(Theme:Get("buff.warn"))
	f.hint:SetPoint("BOTTOMRIGHT", -30, 11)
	f.hint:SetText("Now press Ctrl+C")
	f.hint:Hide()

	f:SetScript("OnHide", function() edit:ClearFocus() end)
	if UISpecialFrames then table.insert(UISpecialFrames, FRAME_NAME) end -- Escape closes it

	window = f
	f:RestorePosition()
	-- Re-skin on theme changes (presets, late Expressway registration).
	Theme:OnChanged(function()
		Theme:ApplyFont(f.title, "font.primary")
		f.title:SetTextColor(Theme:Get("text.primary"))
		Theme:ApplyFont(f.edit, "font.primary", -2)
		f.edit:SetTextColor(Theme:Get("text.primary"))
		Theme:ApplyFont(f.info, "font.primary", -2)
		f.info:SetTextColor(Theme:Get("text.secondary"))
		Theme:ApplyFont(f.hint, "font.primary")
		f.hint:SetTextColor(Theme:Get("buff.warn"))
		for _, b in ipairs(buttons) do
			b.bg:SetColorTexture(Theme:Get("panel.border"))
			Theme:ApplyFont(b.text, "font.primary", -1)
			b.text:SetTextColor(Theme:Get("text.primary"))
		end
	end)
	return f
end

-- Keeps the line count in the footer current while the window is open (throttled).
local infoPending = false
updateInfoLater = function()
	if infoPending or not (window and window:IsShown()) then return end
	infoPending = true
	C_Timer.After(0.5, function()
		infoPending = false
		updateInfo()
	end)
end

ns.DevLog = {
	Open = function()
		if not window then createWindow() end
		refresh()
		window:Show()
		window:Raise()
		selectAll()
	end,
	Close = function()
		if window then window:Hide() end
	end,
	IsShown = function()
		return window ~= nil and window:IsShown()
	end,
	Clear = function()
		wipe(lines)
		dropped = 0
		if window and window:IsShown() then refresh() end
	end,
	Add = add,
	GetLines = function() return lines end,
}

-- Listed on the settings Windows page (Panel loads after this file, so wait for login).
ns:On("PLAYER_LOGIN", function()
	if not ns.Panel then return end
	ns.Panel:Describe("devLog", {
		title = "Debug log (dev)",
		order = 90,
		isShown = ns.DevLog.IsShown,
		setShown = function(show)
			if show then ns.DevLog.Open() else ns.DevLog.Close() end
		end,
	})
end)
--@end-debug@
