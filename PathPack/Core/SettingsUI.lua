-- PathPack core: pop-out settings window, generated from the registry, plus a category in the
-- Blizzard Settings (AddOns) panel with a button that opens the pop-out.
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme

local WIDTH = 320
local PADDING = 16
local ROW_HEIGHT = 26

local GREY = { 0.5, 0.5, 0.5 }

local window
local headers, rows = {}, {}

---------------------------------------------------------------------------
-- Position persistence
---------------------------------------------------------------------------
local function savePosition(frame)
	local state = ns:GetWindowState()
	if not state then return end
	local point, _, relativePoint, x, y = frame:GetPoint(1)
	state.point, state.relativePoint, state.x, state.y = point, relativePoint, x, y
end

local function restorePosition(frame)
	frame:ClearAllPoints()
	local state = ns:GetWindowState()
	if state and state.point then
		frame:SetPoint(state.point, UIParent, state.relativePoint or state.point, state.x or 0, state.y or 0)
	else
		frame:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
	end
end

---------------------------------------------------------------------------
-- Widgets
---------------------------------------------------------------------------
local function playCheckboxSound(checked)
	if not (PlaySound and SOUNDKIT) then return end
	local sound = checked and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF
	if sound then PlaySound(sound) end
end

local function getHeader(moduleId)
	local header = headers[moduleId]
	if header then return header end
	header = CreateFrame("Frame", nil, window.content)
	header:SetSize(WIDTH - PADDING * 2, 20)
	header.title = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	Theme:EnsureFont(header.title, GameFontNormal)
	header.title:SetPoint("TOPLEFT", 0, 0)
	header.note = header:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	Theme:EnsureFont(header.note, GameFontDisableSmall)
	header.note:SetPoint("LEFT", header.title, "RIGHT", 8, 0)
	header.line = header:CreateTexture(nil, "ARTWORK")
	header.line:SetColorTexture(1, 1, 1, 0.15)
	header.line:SetHeight(1)
	header.line:SetPoint("TOPLEFT", header.title, "BOTTOMLEFT", 0, -3)
	header.line:SetPoint("RIGHT", header, "RIGHT", 0, 0)
	headers[moduleId] = header
	return header
end

local function rowOnEnter(self)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(self.feature.name, 1, 1, 1)
	if self.feature.description then
		GameTooltip:AddLine(self.feature.description, NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b, true)
	end
	if not self.available then
		GameTooltip:AddLine("Not available on this character", 1, 0.3, 0.3, true)
	end
	GameTooltip:Show()
end

local function rowOnLeave()
	GameTooltip:Hide()
end

local function rowOnClick(self)
	local checked = self:GetChecked() and true or false
	playCheckboxSound(checked)
	PathPack:SetFeatureEnabled(self.feature.moduleId, self.feature.id, checked)
end

local function getRow(moduleId, featureId)
	local key = moduleId .. "\001" .. featureId
	local row = rows[key]
	if row then return row end
	row = CreateFrame("CheckButton", nil, window.content, "UICheckButtonTemplate")
	row:SetSize(24, 24)
	row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	Theme:EnsureFont(row.label, GameFontHighlight)
	row.label:SetPoint("LEFT", row, "RIGHT", 4, 1)
	row.label:SetJustifyH("LEFT")
	-- Template label (if any) is replaced by ours so both client templates look the same.
	local templateText = row.Text or row.text
	if templateText then templateText:SetText("") end
	-- Let clicks on the label toggle the checkbox too.
	row:SetHitRectInsets(0, -(WIDTH - PADDING * 2 - 30), 0, 0)
	row:SetScript("OnEnter", rowOnEnter)
	row:SetScript("OnLeave", rowOnLeave)
	row:SetScript("OnClick", rowOnClick)
	rows[key] = row
	return row
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------
local function sortedModules()
	local list = {}
	for _, moduleId in ipairs(ns.moduleOrder) do
		local module = ns.modules[moduleId]
		if #module.featureOrder > 0 then table.insert(list, module) end
	end
	-- General (class-agnostic) modules first, then class packs alphabetically.
	table.sort(list, function(a, b)
		local ag, bg = a.class == nil, b.class == nil
		if ag ~= bg then return ag end
		return (a.name or a.id) < (b.name or b.id)
	end)
	return list
end

local function layout()
	if not window then return end
	for _, h in pairs(headers) do h:Hide() end
	for _, r in pairs(rows) do r:Hide() end

	local y = 0
	local modules = sortedModules()
	for _, module in ipairs(modules) do
		local available = ns:IsModuleAvailable(module)
		local header = getHeader(module.id)
		header:ClearAllPoints()
		header:SetPoint("TOPLEFT", window.content, "TOPLEFT", 0, -y)
		header.title:SetText(module.name)
		if available then
			header.title:SetTextColor(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b)
			header.note:SetText("")
		else
			header.title:SetTextColor(unpack(GREY))
			header.note:SetText("Not available on this character")
		end
		header:Show()
		y = y + 24

		for _, featureId in ipairs(module.featureOrder) do
			local feature = module.features[featureId]
			local row = getRow(module.id, featureId)
			row.feature = feature
			row.available = available
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", window.content, "TOPLEFT", 0, -y)
			row.label:SetText(feature.name)
			row:SetChecked(PathPack:IsFeatureEnabled(module.id, featureId))
			if available then
				row:Enable()
				row.label:SetTextColor(HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b)
			else
				row:Disable()
				row.label:SetTextColor(unpack(GREY))
			end
			row:Show()
			y = y + ROW_HEIGHT
		end
		y = y + 10
	end

	if #modules == 0 then
		window.empty:Show()
		y = 40
	else
		window.empty:Hide()
	end

	window.content:SetHeight(math.max(y, 1))
	window:SetHeight(y + 32 + PADDING + 18)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function createWindow()
	local f = CreateFrame("Frame", "PathPackSettingsFrame", UIParent, "BasicFrameTemplateWithInset")
	f:SetSize(WIDTH, 200)
	f:SetFrameStrata("DIALOG")
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		savePosition(self)
	end)
	f:Hide()

	local title = f.TitleText
	if not title then
		title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
		title:SetPoint("TOP", 0, -5)
	end
	Theme:EnsureFont(title, GameFontHighlight)
	title:SetText("PathPack")

	f.content = CreateFrame("Frame", nil, f)
	f.content:SetPoint("TOPLEFT", f, "TOPLEFT", PADDING, -34)
	f.content:SetPoint("TOPRIGHT", f, "TOPRIGHT", -PADDING, -34)
	f.content:SetHeight(1)

	f.empty = f.content:CreateFontString(nil, "OVERLAY", "GameFontDisable")
	Theme:EnsureFont(f.empty, GameFontDisable)
	f.empty:SetPoint("TOPLEFT", 0, -4)
	f.empty:SetText("No PathPack modules are loaded.")

	f.version = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	Theme:EnsureFont(f.version, GameFontDisableSmall)
	f.version:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 10)
	f.version:SetText("v" .. tostring(PathPack.VERSION))

	--@debug@
	-- Dev builds only (stripped by the packager): opens the copyable session log.
	if ns.DevLog then
		local logButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		logButton:SetSize(130, 20)
		logButton:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 6)
		logButton:SetText("Copy debug log")
		logButton:SetScript("OnClick", function() ns.DevLog.Open() end)
		f.logButton = logButton
	end
	--@end-debug@

	f:SetScript("OnShow", layout)

	-- Close with Escape.
	if UISpecialFrames then table.insert(UISpecialFrames, "PathPackSettingsFrame") end

	restorePosition(f)
	return f
end

function PathPack:OpenSettings()
	if not window then window = createWindow() end
	window:Show()
	window:Raise()
end

function PathPack:ToggleSettings()
	if window and window:IsShown() then
		window:Hide()
	else
		PathPack:OpenSettings()
	end
end

ns:OnChanged(function()
	if window and window:IsShown() then layout() end
end)

---------------------------------------------------------------------------
-- Blizzard Settings / AddOns panel category
---------------------------------------------------------------------------
local function createOptionsPanel()
	local panel = CreateFrame("Frame")
	panel.name = "PathPack"

	local heading = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	Theme:EnsureFont(heading, GameFontNormalLarge)
	heading:SetPoint("TOPLEFT", 16, -16)
	heading:SetText("PathPack")

	local text = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	Theme:EnsureFont(text, GameFontHighlight)
	text:SetPoint("TOPLEFT", heading, "BOTTOMLEFT", 0, -8)
	text:SetWidth(520)
	text:SetJustifyH("LEFT")
	text:SetText("PathPack's options live in a small pop-out window. You can also open it with /pathpack.")

	local button = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
	button:SetSize(200, 24)
	button:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -12)
	button:SetText("Open PathPack settings")
	button:SetScript("OnClick", function() PathPack:OpenSettings() end)

	return panel
end

local function registerOptionsCategory()
	local panel = createOptionsPanel()
	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		local ok, category = pcall(Settings.RegisterCanvasLayoutCategory, panel, panel.name)
		if ok and category then
			pcall(Settings.RegisterAddOnCategory, category)
			ns.settingsCategory = category
		end
	elseif InterfaceOptions_AddCategory then
		pcall(InterfaceOptions_AddCategory, panel)
	end
end

ns:On("PLAYER_LOGIN", registerOptionsCategory)
