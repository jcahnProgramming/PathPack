-- PathPack - Gear: settings.
--
-- With PathPack: a "Gear" page under Interface in the PathPack settings window, added with
-- PathPack:RegisterSettingsPage and built with its widget kit (theme colors, Expressway,
-- restyled on theme changes):
--   - switch: upgrade line on item tooltips      (showTooltip)
--   - switch: "why" line                          (showWhy; greyed while the line is off)
--   - PRESET: a dropdown-style button; clicking it opens the class's presets right under it
--   - the preset's weights source and notes
-- Without PathPack (or with one too old for RegisterSettingsPage): a plain panel in the
-- Blizzard options (Options > AddOns > PathPack - Gear) with two checkboxes and a
-- "Next preset" button.
--
-- ns.OpenSettings() opens whichever exists; returns false when neither does.
local _, ns = ...

local PAGE_KEY = "gear"

ns.pageRegistered = false
ns.OpenSettings = function() return false end

local function sourceText(preset)
	if not preset then return "No presets for this class." end
	local source = preset.source == "researched" and "Researched weights."
		or (preset.source == "generic" and "Generic role weights (placeholder) until this class's research pass."
		or "Placeholder weights: researched values for Priest arrive in 0.3.0.")
	return preset.notes ~= "" and (source .. " " .. preset.notes) or source
end

---------------------------------------------------------------------------
-- PathPack settings page
---------------------------------------------------------------------------
local page, kit

local function requestLayout()
	if page and page:IsVisible() then ns.PathPack:OpenSettings(PAGE_KEY) end
end

local function build(p, k)
	page, kit = p, k
	page.desc:SetText("Shows on item tooltips what % upgrade an item is for your spec and play style, with one line saying why. Items you're wearing in the character pane are left alone.")

	local showRow = kit.newSwitchRow(page, "Upgrade line on item tooltips", "PathPack-Gear: +12.4% (Holy · Raid – Renew)", function(on)
		ns.SetSetting("showTooltip", on)
	end)
	showRow:SetPoint("TOPLEFT", page.desc, "BOTTOMLEFT", 0, -12)
	showRow:SetPoint("RIGHT", page, "RIGHT", 0, 0)

	local whyRow = kit.newSwitchRow(page, "\"Why\" line", "A gray line under it with the most important reason, e.g. +18 Healing — your main stat, or Pushes you 1.5% over the hit cap (wasted)", function(on)
		ns.SetSetting("showWhy", on)
	end)
	whyRow:SetPoint("TOPLEFT", showRow, "BOTTOMLEFT", 0, 0)
	whyRow:SetPoint("RIGHT", page, "RIGHT", 0, 0)

	local header = kit.newText(page, 10, "text.secondary")
	header:SetPoint("TOPLEFT", whyRow, "BOTTOMLEFT", 0, -18)
	header:SetText("PRESET")

	local button = kit.createButton(page, "", kit.CONTENT_W, 22, {
		tooltip = { "Preset", "The weights scores use. Saved per character. Also /ppgear preset <name>. Spec auto-detect from talents arrives in 0.4.0." },
	})
	button:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -6)
	button.text:ClearAllPoints()
	button.text:SetPoint("LEFT", button, "LEFT", 8, 0)
	button.arrow = kit.newText(button, 11, "text.secondary")
	button.arrow:SetPoint("RIGHT", button, "RIGHT", -8, 0)

	local menu = CreateFrame("Frame", nil, page)
	menu:SetPoint("TOPLEFT", button, "BOTTOMLEFT", 0, -2)
	menu:SetPoint("RIGHT", button, "RIGHT", 0, 0)
	menu.bg = kit.colorTex(menu:CreateTexture(nil, "BACKGROUND"), "panel.head")
	menu.bg:SetAllPoints(menu)
	kit.addBorder(menu, "panel.border")
	menu.items = {}
	menu:Hide()

	local info = kit.newText(page, 11, "text.secondary")
	info:SetWidth(kit.CONTENT_W)
	if info.SetWordWrap then info:SetWordWrap(true) end

	local function fillMenu()
		local presets = ns.Presets.ForClass()
		local current = ns.Presets.Current()
		for i, preset in ipairs(presets) do
			local b = menu.items[i]
			if not b then
				b = kit.createButton(menu, "", kit.CONTENT_W - 8, 20)
				b.text:ClearAllPoints()
				b.text:SetPoint("LEFT", b, "LEFT", 8, 0)
				b:SetScript("OnClick", function(self)
					ns.Presets.Set(self.preset)
					menu:Hide()
					requestLayout()
				end)
				menu.items[i] = b
			end
			b.preset = preset
			b.text:SetText((preset == current and "› " or "") .. preset.id .. "  |cff9d9d9d" .. preset.source .. "|r")
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", menu, "TOPLEFT", 4, -4 - (i - 1) * 22)
			b:Show()
		end
		for i = #presets + 1, #menu.items do menu.items[i]:Hide() end
		menu:SetHeight(#presets * 22 + 6)
	end

	button:SetScript("OnClick", function()
		if menu:IsShown() then
			menu:Hide()
		else
			fillMenu()
			menu:Show()
		end
		requestLayout()
	end)

	page:HookScript("OnHide", function() menu:Hide() end)

	page.Refresh = function()
		local showTooltip = ns.GetSetting("showTooltip") and true or false
		showRow.switch:SetChecked(showTooltip)
		whyRow.switch:SetChecked(ns.GetSetting("showWhy") and true or false)
		whyRow.switch:SetSwitchEnabled(showTooltip)
		local preset = ns.Presets.Current()
		button.text:SetText(preset and preset.id or "No presets for this class")
		button.arrow:SetText(menu:IsShown() and "^" or "v")
		if menu:IsShown() then fillMenu() end
		info:ClearAllPoints()
		info:SetPoint("TOPLEFT", menu:IsShown() and menu or button, "BOTTOMLEFT", 0, -8)
		info:SetText(sourceText(preset))
	end
end

local function registerPathPackPage()
	if not (ns.hasCore and type(ns.PathPack.RegisterSettingsPage) == "function") then return false end
	local ok = ns.SafeCall(ns.PathPack.RegisterSettingsPage, ns.PathPack, PAGE_KEY, { label = "Gear", order = 110, build = build })
	if not ok then return false end
	ns.pageRegistered = true
	ns.OpenSettings = function()
		ns.PathPack:OpenSettings(PAGE_KEY)
		return true
	end
	ns:OnChanged(function()
		if page and page:IsVisible() then page.Refresh() end
	end)
	return true
end

---------------------------------------------------------------------------
-- Fallback: plain Blizzard options panel
---------------------------------------------------------------------------
local function newCheck(parent, label, onClick)
	local ok, check = pcall(CreateFrame, "CheckButton", nil, parent, "UICheckButtonTemplate")
	if not ok then
		check = CreateFrame("CheckButton", nil, parent)
		check:SetSize(24, 24)
		check:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
		check:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
	end
	local text = check:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	text:SetPoint("LEFT", check, "RIGHT", 4, 0)
	text:SetText(label)
	check:SetScript("OnClick", function(self) onClick(self:GetChecked() and true or false) end)
	return check
end

local function newButton(parent, label, width)
	local ok, b = pcall(CreateFrame, "Button", nil, parent, "UIPanelButtonTemplate")
	if not ok then
		b = CreateFrame("Button", nil, parent)
		b:SetNormalFontObject("GameFontNormal")
	end
	b:SetSize(width, 24)
	b:SetText(label)
	return b
end

local function registerFallbackPanel()
	local panel = CreateFrame("Frame")
	panel.name = "PathPack - Gear"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("PathPack - Gear " .. ns.FormatVersion(ns.VERSION))

	local desc = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	desc:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
	desc:SetWidth(560)
	desc:SetJustifyH("LEFT")
	desc:SetText("Shows on item tooltips what % upgrade an item is for your preset, plus why. Install PathPack for the full settings window and the debug log.")

	local showCheck, whyCheck
	showCheck = newCheck(panel, "Upgrade line on item tooltips", function(on)
		ns.SetSetting("showTooltip", on)
	end)
	showCheck:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", -2, -14)
	whyCheck = newCheck(panel, "\"Why\" line under it", function(on) ns.SetSetting("showWhy", on) end)
	whyCheck:SetPoint("TOPLEFT", showCheck, "BOTTOMLEFT", 0, -4)

	local presetLabel = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	presetLabel:SetPoint("TOPLEFT", whyCheck, "BOTTOMLEFT", 2, -18)
	presetLabel:SetJustifyH("LEFT")

	local nextButton = newButton(panel, "Next preset", 140)
	nextButton:SetPoint("TOPLEFT", presetLabel, "BOTTOMLEFT", 0, -8)

	local note = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	note:SetPoint("TOPLEFT", nextButton, "BOTTOMLEFT", 0, -10)
	note:SetWidth(560)
	note:SetJustifyH("LEFT")

	local function refresh()
		showCheck:SetChecked(ns.GetSetting("showTooltip") and true or false)
		whyCheck:SetChecked(ns.GetSetting("showWhy") and true or false)
		local preset = ns.Presets.Current()
		presetLabel:SetText("Preset: " .. (preset and preset.id or "none for this class"))
		note:SetText(sourceText(preset) .. "  /ppgear presets lists them; /ppgear preset <name> picks one.")
	end

	nextButton:SetScript("OnClick", function()
		local list = ns.Presets.ForClass()
		if #list == 0 then return end
		local current = ns.Presets.Current()
		local index = 1
		for i, p in ipairs(list) do
			if p == current then index = i % #list + 1 end
		end
		ns.Presets.Set(list[index])
	end)

	panel:SetScript("OnShow", refresh)
	ns:OnChanged(function() if panel:IsVisible() then refresh() end end)

	local category
	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		local ok, c = pcall(Settings.RegisterCanvasLayoutCategory, panel, panel.name)
		if ok and c then
			pcall(Settings.RegisterAddOnCategory, c)
			category = c
		end
	elseif InterfaceOptions_AddCategory then
		pcall(InterfaceOptions_AddCategory, panel)
	end

	ns.OpenSettings = function()
		if category and Settings and Settings.OpenToCategory then
			local id = category.GetID and category:GetID() or category.ID
			return (pcall(Settings.OpenToCategory, id))
		elseif InterfaceOptionsFrame_OpenToCategory then
			return (pcall(InterfaceOptionsFrame_OpenToCategory, panel))
		end
		return false
	end
end

if not registerPathPackPage() then
	if ns.hasCore then
		ns.Log("This PathPack has no RegisterSettingsPage, so the Gear page isn't added; using the Blizzard options panel. Update PathPack.")
	end
	ns:On("PLAYER_LOGIN", registerFallbackPanel)
end
