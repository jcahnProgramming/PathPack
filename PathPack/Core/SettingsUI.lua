-- PathPack core: the settings window (0.4.0), generated from the registry, plus a category in the
-- Blizzard Settings (AddOns) panel with a button that opens it.
--
-- Layout (640 x 440, a Panel with key "settings"; drag it by its header; Escape closes it):
--   header  28px: "PP" mark, title, version, opacity slider, close button
--   nav and content each scroll (slim themed scrollbar, shown only on overflow); pages are sized
--   from their content after each Refresh, so they don't need to know about scrolling
--   nav    170px: GENERAL / RACE / CLASS / INTERFACE / ABOUT, built from the registry (feature.category,
--                feature.group). Only what applies to this character is listed: race features only
--                for matching races, class packs for other classes greyed "Not available". A section
--                with nothing in it (e.g. RACE when no race feature applies) isn't shown.
--   content     : one page per feature (Enabled, child switches, options, info box), Appearance
--                (theme presets) and Windows (Show / Lock / Tooltips / Reset per Panel window),
--                plus pages other PathPack addons add with PathPack:RegisterSettingsPage
--   footer  32px: "Copy debug log" (opens the debug log), "Reset positions"
--
-- Every color and font comes from theme tokens; a theme change re-skins the whole window.
-- Switches are flat Buttons built from textures (26x14, small 24x12).
-- Hover tooltips here follow this window's own Tooltips switch (Windows page).
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme
local Panel = ns.Panel

local KEY = "settings"
local FRAME_NAME = "PathPackSettingsFrame"
local WIDTH, HEIGHT = 640, 440
local HEADER_H, FOOTER_H, NAV_W = 28, 32, 170
local PAD_X, PAD_Y = 16, 14
local CONTENT_W = WIDTH - NAV_W - 2 - PAD_X * 2
local NAV_ITEM_H = 20
local NAV_INDENT = 12
local DESC_W = 400
local MEDIA = "Interface\\AddOns\\PathPack\\Media\\"
local RESET_ICON = "Interface\\Buttons\\UI-RefreshButton"

local window
local selected          -- page key
local pages = {}        -- [key] = page frame
local texts = {}        -- every styled FontString
local textures = {}     -- every token-colored texture
local tinted = {}       -- every token-tinted file texture
local switches = {}
local refresh           -- forward

---------------------------------------------------------------------------
-- Styling helpers (re-run on theme change)
---------------------------------------------------------------------------
local function tooltipsOn()
	return Panel:TooltipsEnabled(KEY)
end

local function styleText(fs)
	local _, size = Theme:Get("font.primary")
	Theme:ApplyFont(fs, "font.primary", fs.ppSize - (type(size) == "number" and size or 12))
	local r, g, b, a = Theme:Get(fs.ppToken)
	fs:SetTextColor(r, g, b, a)
	if fs.ppBold then
		-- Faux semibold: a 1px shadow in the text's own color (fonts here have one weight).
		fs:SetShadowColor(r, g, b, 0.75)
		fs:SetShadowOffset(1, 0)
	else
		fs:SetShadowColor(0, 0, 0, 0)
		fs:SetShadowOffset(0, 0)
	end
end

-- newText(parent, px, token, bold) -> FontString with font.primary at px and a color token.
local function newText(parent, px, token, bold)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	fs.ppSize, fs.ppToken, fs.ppBold = px, token or "text.primary", bold and true or false
	styleText(fs)
	fs:SetJustifyH("LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	texts[#texts + 1] = fs
	return fs
end

local function setTextStyle(fs, token, bold)
	fs.ppToken = token or fs.ppToken
	if bold ~= nil then fs.ppBold = bold and true or false end
	styleText(fs)
end

local function colorTex(tex, token)
	tex.ppToken = token
	tex:SetColorTexture(Theme:Get(token))
	textures[#textures + 1] = tex
	return tex
end

local function setTexToken(tex, token)
	tex.ppToken = token
	tex:SetColorTexture(Theme:Get(token))
end

local function tintTex(tex, token)
	tex.ppToken = token
	tex:SetVertexColor(Theme:Get(token))
	tinted[#tinted + 1] = tex
	return tex
end

local function setTintToken(tex, token)
	tex.ppToken = token
	tex:SetVertexColor(Theme:Get(token))
end

-- 1px border inside a frame; returns the four edge textures.
local function addBorder(frame, token, layer)
	local edges = {}
	for i = 1, 4 do edges[i] = colorTex(frame:CreateTexture(nil, layer or "BORDER"), token) end
	edges[1]:SetPoint("TOPLEFT"); edges[1]:SetPoint("TOPRIGHT"); edges[1]:SetHeight(1)
	edges[2]:SetPoint("BOTTOMLEFT"); edges[2]:SetPoint("BOTTOMRIGHT"); edges[2]:SetHeight(1)
	edges[3]:SetPoint("TOPLEFT"); edges[3]:SetPoint("BOTTOMLEFT"); edges[3]:SetWidth(1)
	edges[4]:SetPoint("TOPRIGHT"); edges[4]:SetPoint("BOTTOMRIGHT"); edges[4]:SetWidth(1)
	return edges
end

local function setBorderToken(edges, token)
	for _, edge in ipairs(edges) do setTexToken(edge, token) end
end

local function restyleAll()
	for _, fs in ipairs(texts) do styleText(fs) end
	for _, tex in ipairs(textures) do tex:SetColorTexture(Theme:Get(tex.ppToken)) end
	for _, tex in ipairs(tinted) do tex:SetVertexColor(Theme:Get(tex.ppToken)) end
end

local function playToggleSound(on)
	if not (PlaySound and SOUNDKIT) then return end
	local sound = on and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF
	if sound then pcall(PlaySound, sound) end
end

local function showTooltip(owner, title, ...)
	if not tooltipsOn() then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(title, Theme:Get("text.primary"))
	local sr, sg, sb = Theme:Get("text.secondary")
	for i = 1, select("#", ...) do
		local line = select(i, ...)
		if line then GameTooltip:AddLine(line, sr, sg, sb, true) end
	end
	GameTooltip:Show()
end

local function hideTooltip() GameTooltip:Hide() end

---------------------------------------------------------------------------
-- Switch: a flat toggle built from textures (a real Button)
---------------------------------------------------------------------------
local function updateSwitch(s)
	local inset = 2
	s.knob:ClearAllPoints()
	if s.checked then
		setTexToken(s.track, "accent")
		setTexToken(s.knob, "accent.on")
		s.knob:SetPoint("RIGHT", s, "RIGHT", -inset, 0)
	else
		setTexToken(s.track, "switch.off")
		setTexToken(s.knob, "text.primary")
		s.knob:SetPoint("LEFT", s, "LEFT", inset, 0)
	end
	s:SetAlpha(s:IsEnabled() and 1 or 0.4)
end

-- createSwitch(parent, small, onToggle(checked)) -> Button with :SetChecked(bool), :GetChecked(),
-- :SetSwitchEnabled(bool).
local function createSwitch(parent, small, onToggle)
	local s = CreateFrame("Button", nil, parent)
	s:SetSize(small and 24 or 26, small and 12 or 14)
	s:SetHitRectInsets(-4, -4, -4, -4)
	s.track = colorTex(s:CreateTexture(nil, "ARTWORK"), "switch.off")
	s.track:SetAllPoints(s)
	local knob = small and 8 or 10
	s.knob = colorTex(s:CreateTexture(nil, "OVERLAY"), "text.primary")
	s.knob:SetSize(knob, knob)
	s.checked = false
	s.SetChecked = function(self, on)
		self.checked = on and true or false
		updateSwitch(self)
	end
	s.GetChecked = function(self) return self.checked end
	s.SetSwitchEnabled = function(self, on)
		if on then self:Enable() else self:Disable() end
		updateSwitch(self)
	end
	s:SetScript("OnClick", function(self)
		local on = not self.checked
		self:SetChecked(on)
		playToggleSound(on)
		if onToggle then ns.SafeCall(onToggle, on) end
	end)
	switches[#switches + 1] = s
	updateSwitch(s)
	return s
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------
local function dashedBorder(frame, width, height, token)
	local edges = {}
	local function dash(w, h, point, x, y)
		local t = colorTex(frame:CreateTexture(nil, "BORDER"), token)
		t:SetSize(w, h)
		t:SetPoint(point, frame, point, x, y)
		edges[#edges + 1] = t
	end
	for x = 0, width - 3, 5 do
		dash(3, 1, "TOPLEFT", x, 0)
		dash(3, 1, "BOTTOMLEFT", x, 0)
	end
	for y = 0, height - 3, 5 do
		dash(1, 3, "TOPLEFT", 0, -y)
		dash(1, 3, "TOPRIGHT", 0, -y)
	end
	return edges
end

-- createButton(parent, label, width, height, opts) -> flat button. opts: dashed, textToken, tooltip = { title, line }.
local function createButton(parent, label, width, height, opts)
	opts = opts or {}
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, height)
	b.bg = colorTex(b:CreateTexture(nil, "BACKGROUND"), opts.dashed and "switch.off" or "field")
	b.bg:SetAllPoints(b)
	if opts.dashed then b.bg:SetAlpha(0.25) end
	b.borderToken = opts.dashed and "text.secondary" or "field.border"
	b.edges = opts.dashed and dashedBorder(b, width, height, b.borderToken) or addBorder(b, b.borderToken)
	b.text = newText(b, 11, opts.textToken or "text.primary")
	b.text:SetPoint("CENTER", b, "CENTER", 0, 0)
	b.text:SetText(label)
	b:SetScript("OnEnter", function(self)
		setBorderToken(self.edges, "accent")
		if opts.tooltip then showTooltip(self, opts.tooltip[1], opts.tooltip[2]) end
	end)
	b:SetScript("OnLeave", function(self)
		setBorderToken(self.edges, self.borderToken)
		hideTooltip()
	end)
	return b
end

local function createIconButton(parent, icon, size, tooltipTitle, tooltipLine)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(size, size)
	b.bg = colorTex(b:CreateTexture(nil, "BACKGROUND"), "field")
	b.bg:SetAllPoints(b)
	b.edges = addBorder(b, "field.border")
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetTexture(icon)
	b.icon:SetSize(size - 6, size - 6)
	b.icon:SetPoint("CENTER")
	b.icon:SetDesaturated(true)
	tintTex(b.icon, "text.secondary")
	b:SetScript("OnEnter", function(self)
		setBorderToken(self.edges, "accent")
		setTintToken(self.icon, "text.primary")
		showTooltip(self, tooltipTitle, tooltipLine)
	end)
	b:SetScript("OnLeave", function(self)
		setBorderToken(self.edges, "field.border")
		setTintToken(self.icon, "text.secondary")
		hideTooltip()
	end)
	return b
end

---------------------------------------------------------------------------
-- Scroll area: a clipped ScrollFrame with a slim themed scrollbar, shown only on overflow
---------------------------------------------------------------------------
local SCROLL_STEP = 40
local BAR_W, BAR_INSET, THUMB_MIN = 3, 3, 16

local function cursorY(frame)
	local _, y = GetCursorPosition()
	return y / (frame:GetEffectiveScale() or 1)
end

-- createScrollArea(parent) -> ScrollFrame. Put content in area.child (its width follows the area),
-- then call area:SetContentHeight(h) after layout. Also area:SetScroll(y), area:GetScroll() and
-- area:ScrollIntoView(top, bottom) (offsets from the child's top). Mouse wheel scrolls it; the
-- thumb can be dragged.
local function createScrollArea(parent)
	local area = CreateFrame("ScrollFrame", nil, parent)
	local child = CreateFrame("Frame", nil, area)
	child:SetSize(1, 1)
	area:SetScrollChild(child)
	area.child = child
	area.contentH = 0
	area.scroll = 0

	local bar = CreateFrame("Frame", nil, parent)
	bar:SetPoint("TOPRIGHT", area, "TOPRIGHT", -BAR_INSET, -BAR_INSET)
	bar:SetPoint("BOTTOMRIGHT", area, "BOTTOMRIGHT", -BAR_INSET, BAR_INSET)
	bar:SetWidth(BAR_W)
	bar:SetFrameLevel(area:GetFrameLevel() + 10)
	bar.track = colorTex(bar:CreateTexture(nil, "BACKGROUND"), "row.line")
	bar.track:SetAllPoints(bar)
	bar:Hide()
	area.bar = bar

	local thumb = CreateFrame("Button", nil, bar)
	thumb:SetWidth(BAR_W)
	thumb:SetHitRectInsets(-4, -4, 0, 0)
	thumb.tex = colorTex(thumb:CreateTexture(nil, "ARTWORK"), "switch.off")
	thumb.tex:SetAllPoints(thumb)
	bar.thumb = thumb

	local function range()
		return math.max(0, area.contentH - (area:GetHeight() or 0))
	end

	local function layoutBar()
		local r = range()
		if r <= 0 then bar:Hide() return end
		bar:Show()
		local trackH = bar:GetHeight() or 0
		local thumbH = math.min(trackH, math.max(THUMB_MIN, math.floor(trackH * area:GetHeight() / area.contentH)))
		thumb:SetHeight(thumbH)
		thumb:ClearAllPoints()
		thumb:SetPoint("TOP", bar, "TOP", 0, -math.floor((trackH - thumbH) * area.scroll / r + 0.5))
	end

	function area:SetScroll(y)
		self.scroll = math.max(0, math.min(range(), y or 0))
		self:SetVerticalScroll(self.scroll)
		layoutBar()
	end

	function area:GetScroll()
		return self.scroll
	end

	function area:SetContentHeight(h)
		self.contentH = math.max(0, h or 0)
		child:SetHeight(math.max(1, self.contentH))
		if self.UpdateScrollChildRect then self:UpdateScrollChildRect() end
		self:SetScroll(self.scroll)
	end

	function area:ScrollIntoView(top, bottom)
		local viewH = self:GetHeight() or 0
		if viewH <= 0 then return end -- not laid out yet
		if top < self.scroll then
			self:SetScroll(top)
		elseif bottom > self.scroll + viewH then
			self:SetScroll(bottom - viewH)
		end
	end

	area:EnableMouseWheel(true)
	area:SetScript("OnMouseWheel", function(self, delta) self:SetScroll(self.scroll - delta * SCROLL_STEP) end)
	area:SetScript("OnSizeChanged", function(self, w)
		child:SetWidth(math.max(1, w or self:GetWidth() or 1))
		self:SetScroll(self.scroll)
	end)

	local function stopDrag(self)
		self.dragging = false
		self:SetScript("OnUpdate", nil)
		if not self:IsMouseOver() then setTexToken(self.tex, "switch.off") end
	end
	thumb:SetScript("OnEnter", function(self) setTexToken(self.tex, "accent") end)
	thumb:SetScript("OnLeave", function(self) if not self.dragging then setTexToken(self.tex, "switch.off") end end)
	thumb:SetScript("OnMouseDown", function(self, button)
		if button ~= "LeftButton" then return end
		self.dragging = true
		self.startY, self.startScroll = cursorY(self), area.scroll
		self:SetScript("OnUpdate", function(s)
			local free = (bar:GetHeight() or 0) - s:GetHeight()
			if free <= 0 then return end
			area:SetScroll(s.startScroll + (s.startY - cursorY(s)) * range() / free)
		end)
	end)
	thumb:SetScript("OnMouseUp", stopDrag)
	thumb:SetScript("OnHide", function(self) if self.dragging then stopDrag(self) end end)
	return area
end

---------------------------------------------------------------------------
-- Slider: a flat horizontal slider (2px track, accent fill, small knob)
---------------------------------------------------------------------------
local SLIDER_KNOB_W = 6

-- createSlider(parent, width, minValue, maxValue, step, onChange(value)) -> Slider with
-- :SetValueSilently(value) (moves the knob without calling onChange). Values snap to step.
-- The mouse wheel moves it one step.
local function createSlider(parent, width, minValue, maxValue, step, onChange)
	local s = CreateFrame("Slider", nil, parent)
	s:SetOrientation("HORIZONTAL")
	s:SetSize(width, 12)
	s:SetHitRectInsets(-2, -2, -4, -4)
	s:SetMinMaxValues(minValue, maxValue)
	s:SetValueStep(step)
	if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
	s.track = colorTex(s:CreateTexture(nil, "BACKGROUND"), "switch.off")
	s.track:SetPoint("LEFT"); s.track:SetPoint("RIGHT"); s.track:SetHeight(2)
	s.fill = colorTex(s:CreateTexture(nil, "ARTWORK"), "accent")
	s.fill:SetPoint("LEFT", s.track, "LEFT", 0, 0)
	s.fill:SetHeight(2)
	s.knob = s:CreateTexture(nil, "OVERLAY")
	s.knob:SetTexture("Interface\\Buttons\\WHITE8X8")
	s.knob:SetSize(SLIDER_KNOB_W, 10)
	tintTex(s.knob, "text.primary")
	s:SetThumbTexture(s.knob)

	local function snap(value)
		local v = minValue + math.floor((value - minValue) / step + 0.5) * step
		return math.max(minValue, math.min(maxValue, v))
	end
	local function updateFill(value)
		local frac = (value - minValue) / (maxValue - minValue)
		s.fill:SetWidth(math.max(1, frac * (width - SLIDER_KNOB_W) + SLIDER_KNOB_W / 2))
	end

	s:SetScript("OnValueChanged", function(self, value)
		local v = snap(value)
		updateFill(v)
		if self.ppSilent or v == self.ppLast then return end
		self.ppLast = v
		if onChange then ns.SafeCall(onChange, v) end
	end)
	s.SetValueSilently = function(self, value)
		local v = snap(value)
		self.ppSilent = true
		self.ppLast = v
		self:SetValue(v)
		self.ppSilent = false
		updateFill(v)
	end
	s:EnableMouseWheel(true)
	s:SetScript("OnMouseWheel", function(self, delta)
		self:SetValue(snap(self:GetValue() + delta * step))
	end)
	updateFill(minValue)
	return s
end

-- Widget kit for feature pages that add their own section (RegisterFeature pageExtra, 0.5.0).
-- Everything made with it is restyled on theme changes like the rest of this window.
ns.SettingsKit = {
	CONTENT_W = CONTENT_W,
	newText = function(...) return newText(...) end,
	setTextStyle = function(...) return setTextStyle(...) end,
	colorTex = function(...) return colorTex(...) end,
	setTexToken = function(...) return setTexToken(...) end,
	addBorder = function(...) return addBorder(...) end,
	setBorderToken = function(...) return setBorderToken(...) end,
	createButton = function(...) return createButton(...) end,
	showTooltip = function(...) return showTooltip(...) end,
	hideTooltip = function(...) return hideTooltip(...) end,
	playToggleSound = function(...) return playToggleSound(...) end,
	createScrollArea = function(...) return createScrollArea(...) end,
	createSlider = function(...) return createSlider(...) end,
	-- newSwitchRow is defined further down; bound when it exists.
}

---------------------------------------------------------------------------
-- Pages added by other PathPack addons (additive; API_VERSION stays 2)
---------------------------------------------------------------------------
-- PathPack:RegisterSettingsPage(key, { label = "UI Profiles", order = 100, build = fn(page, kit) })
-- Lists a page under INTERFACE, after Appearance and Windows (lower order first). build runs once,
-- the first time the page is shown: page is a blank page frame with page.title and page.desc, kit
-- is ns.SettingsKit. build may set page.Refresh = function(self) ... end, which runs every time
-- the page is shown or the window refreshes. Open it with PathPack:OpenSettings(key).
local extraPages, extraOrder = {}, {}
local RESERVED_KEYS = { appearance = true, windows = true, about = true }

function PathPack:RegisterSettingsPage(key, def)
	if type(key) ~= "string" or key == "" or RESERVED_KEYS[key] or key:find("^feature:") then
		error("PathPack:RegisterSettingsPage(key, def): key must be a non-empty string other than \"appearance\", \"windows\" or \"feature:...\"", 2)
	end
	if type(def) ~= "table" or type(def.build) ~= "function" then
		error("PathPack:RegisterSettingsPage(key, def): def.build must be a function", 2)
	end
	if def.order ~= nil and type(def.order) ~= "number" then
		error("PathPack:RegisterSettingsPage: def.order must be a number or nil", 2)
	end
	if not extraPages[key] then extraOrder[#extraOrder + 1] = key end
	extraPages[key] = { key = key, label = tostring(def.label or key), order = def.order or 100, build = def.build }
	table.sort(extraOrder, function(a, b)
		local oa, ob = extraPages[a].order, extraPages[b].order
		if oa ~= ob then return oa < ob end
		return a < b
	end)
	ns:NotifyChanged()
	return true
end

---------------------------------------------------------------------------
-- Navigation model (from the registry)
---------------------------------------------------------------------------
local function featureKey(moduleId, featureId)
	return "feature:" .. moduleId .. ":" .. featureId
end

local function buildModel()
	local general = { title = "GENERAL", rows = {} }
	local race = { title = "RACE", rows = {} }
	local class = { title = "CLASS", rows = {} }
	local raceGroups, raceOrder = {}, {}
	local classGroups, classOrder = {}, {}

	local function entry(module, feature, available)
		return {
			kind = "item", key = featureKey(module.id, feature.id),
			label = feature.navName or feature.name, module = module, feature = feature, available = available,
		}
	end

	for _, moduleId in ipairs(ns.moduleOrder) do
		local module = ns.modules[moduleId]
		local available = ns:IsModuleAvailable(module)
		for _, featureId in ipairs(module.featureOrder) do
			local feature = module.features[featureId]
			if not feature.parent then
				local category = feature.category or "general"
				if category == "general" then
					if available then general.rows[#general.rows + 1] = entry(module, feature, true) end
				elseif category == "race" then
					if available and ns:RaceMatches(feature) then
						local name = feature.group or "Other"
						if not raceGroups[name] then
							raceGroups[name] = { label = name, available = true, items = {} }
							raceOrder[#raceOrder + 1] = name
						end
						table.insert(raceGroups[name].items, entry(module, feature, true))
					end
				else
					local name = feature.group or module.name
					if not classGroups[name] then
						classGroups[name] = { label = name, available = available, items = {} }
						classOrder[#classOrder + 1] = name
					end
					local g = classGroups[name]
					g.available = g.available or available
					local item = entry(module, feature, available)
					-- Available class, but the feature isn't usable yet (e.g. a racial not learned): greyed,
					-- with its note underneath.
					if available and not ns:FeatureUsable(feature) then
						item.available = false
						item.note = feature.unavailableNote or "Not usable on this character yet"
					end
					table.insert(g.items, item)
				end
			end
		end
	end

	local function addGroups(section, groups, order)
		-- Available groups first, then other classes (greyed).
		local sorted = {}
		for _, name in ipairs(order) do sorted[#sorted + 1] = groups[name] end
		table.sort(sorted, function(a, b)
			if a.available ~= b.available then return a.available end
			return false
		end)
		for _, g in ipairs(sorted) do
			section.rows[#section.rows + 1] = { kind = "group", label = g.label, available = g.available }
			if not g.available then
				section.rows[#section.rows + 1] = { kind = "note", label = "Not available on this character" }
			end
			for _, item in ipairs(g.items) do
				item.indent = true
				section.rows[#section.rows + 1] = item
				if item.note then section.rows[#section.rows + 1] = { kind = "note", label = item.note } end
			end
		end
	end
	addGroups(race, raceGroups, raceOrder)
	addGroups(class, classGroups, classOrder)

	local interface = { title = "INTERFACE", rows = {
		{ kind = "item", key = "appearance", label = "Appearance", available = true },
		{ kind = "item", key = "windows", label = "Windows", available = true },
	} }
	for _, key in ipairs(extraOrder) do
		interface.rows[#interface.rows + 1] = { kind = "item", key = key, label = extraPages[key].label, available = true }
	end

	-- ABOUT (0.7.0): one page, built by Features/About.lua through ns.aboutPage.
	local about = { title = "ABOUT", rows = {} }
	if ns.aboutPage then
		about.rows[1] = { kind = "item", key = "about", label = ns.aboutPage.label or "About", available = true }
	end

	local sections = {}
	for _, section in ipairs({ general, race, class, interface, about }) do
		if #section.rows > 0 then sections[#sections + 1] = section end
	end
	return sections
end

local function findEntry(sections, key)
	for _, section in ipairs(sections) do
		for _, row in ipairs(section.rows) do
			if row.kind == "item" and row.key == key then return row end
		end
	end
	return nil
end

local function firstItem(sections)
	for _, section in ipairs(sections) do
		for _, row in ipairs(section.rows) do
			if row.kind == "item" then return row end
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- Navigation widgets
---------------------------------------------------------------------------
local navItems, navLabels = {}, {}
local revealSelected = false -- scroll the nav so the selected row is visible on the next layout

local function navItemOnClick(self)
	if not self.entry then return end
	selected = self.entry.key
	refresh()
end

local function getNavItem(index)
	local b = navItems[index]
	if b then return b end
	b = CreateFrame("Button", nil, window.navScroll.child)
	b:SetHeight(NAV_ITEM_H)
	b.sel = colorTex(b:CreateTexture(nil, "BACKGROUND"), "accent.soft")
	b.sel:SetAllPoints(b)
	b.hover = colorTex(b:CreateTexture(nil, "BACKGROUND"), "field")
	b.hover:SetAllPoints(b)
	b.hover:Hide()
	b.bar = colorTex(b:CreateTexture(nil, "ARTWORK"), "accent")
	b.bar:SetPoint("TOPLEFT"); b.bar:SetPoint("BOTTOMLEFT"); b.bar:SetWidth(2)
	b.label = newText(b, 12, "text.primary")
	b:SetScript("OnClick", navItemOnClick)
	b:SetScript("OnEnter", function(self) if not self.isSelected then self.hover:Show() end end)
	b:SetScript("OnLeave", function(self) self.hover:Hide() end)
	navItems[index] = b
	return b
end

local function getNavLabel(index)
	local fs = navLabels[index]
	if fs then return fs end
	fs = newText(window.navScroll.child, 10, "text.secondary")
	navLabels[index] = fs
	return fs
end

local function layoutNav(sections)
	for _, b in ipairs(navItems) do b:Hide() b.entry = nil end
	for _, fs in ipairs(navLabels) do fs:Hide() end
	local nav = window.navScroll.child
	local y = 10
	local itemIndex, labelIndex = 0, 0
	local selTop, selBottom
	for _, section in ipairs(sections) do
		labelIndex = labelIndex + 1
		local header = getNavLabel(labelIndex)
		header.ppSize = 10
		setTextStyle(header, "text.secondary", false)
		header:ClearAllPoints()
		header:SetPoint("TOPLEFT", nav, "TOPLEFT", 12, -y)
		header:SetText(section.title)
		header:SetAlpha(1)
		header:Show()
		y = y + 18
		for _, row in ipairs(section.rows) do
			if row.kind == "item" then
				itemIndex = itemIndex + 1
				local b = getNavItem(itemIndex)
				b.entry = row
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", nav, "TOPLEFT", 0, -y)
				b:SetPoint("RIGHT", nav, "RIGHT", 0, 0)
				local indent = 12 + (row.indent and NAV_INDENT or 0)
				b.label:ClearAllPoints()
				b.label:SetPoint("LEFT", b, "LEFT", indent, 0)
				b.label:SetPoint("RIGHT", b, "RIGHT", -6, 0)
				b.label:SetText(row.label)
				local isSelected = row.key == selected
				if isSelected then selTop, selBottom = y, y + NAV_ITEM_H end
				b.isSelected = isSelected
				b.sel:SetShown(isSelected)
				b.bar:SetShown(isSelected)
				b.hover:Hide()
				setTextStyle(b.label, "text.primary", isSelected)
				b:SetAlpha(row.available and 1 or 0.5)
				b:Show()
				y = y + NAV_ITEM_H
			else
				labelIndex = labelIndex + 1
				local fs = getNavLabel(labelIndex)
				fs:ClearAllPoints()
				if row.kind == "group" then
					fs.ppSize = 12
					setTextStyle(fs, "text.secondary", false)
					fs:SetPoint("TOPLEFT", nav, "TOPLEFT", 12, -(y + 4))
					fs:SetAlpha(row.available and 1 or 0.5)
					y = y + NAV_ITEM_H
				else -- note
					fs.ppSize = 10
					setTextStyle(fs, "text.secondary", false)
					fs:SetPoint("TOPLEFT", nav, "TOPLEFT", 12 + NAV_INDENT, -(y + 1))
					fs:SetAlpha(0.7)
					y = y + 14
				end
				fs:SetText(row.label)
				fs:Show()
			end
		end
		y = y + 8
	end
	window.navScroll:SetContentHeight(y)
	if revealSelected and selTop then
		local area, top, bottom = window.navScroll, math.max(0, selTop - 4), selBottom + 4
		area:ScrollIntoView(top, bottom)
		-- Again next frame: on the window's first show the area may not have its height yet.
		if C_Timer and C_Timer.After then
			C_Timer.After(0, function() ns.SafeCall(area.ScrollIntoView, area, top, bottom) end)
		end
	end
	revealSelected = false
end

---------------------------------------------------------------------------
-- Page pieces
---------------------------------------------------------------------------
-- Pages sit in the content pane's scroll area (window.pageScroll). A page's height is measured
-- from what it shows after each Refresh (sizePage below), so pages never deal with scrolling.
local function newPage()
	local child = window.pageScroll.child
	local page = CreateFrame("Frame", nil, child)
	page:SetPoint("TOPLEFT", child, "TOPLEFT", PAD_X, -PAD_Y)
	page:SetWidth(CONTENT_W)
	page:SetHeight(1)
	page:Hide()
	page.title = newText(page, 16, "text.primary", true)
	page.title:SetPoint("TOPLEFT", page, "TOPLEFT", 0, 0)
	page.desc = newText(page, 12, "text.secondary")
	page.desc:SetPoint("TOPLEFT", page.title, "BOTTOMLEFT", 0, -6)
	page.desc:SetWidth(DESC_W)
	if page.desc.SetWordWrap then page.desc:SetWordWrap(true) end
	return page
end

-- A switch row: label (+ optional sub-line) on the left, switch on the right. Clicking the row
-- toggles the switch.
local function newSwitchRow(page, label, sub, onToggle)
	local row = CreateFrame("Button", nil, page)
	row:SetHeight(sub and 40 or 30)
	row.label = newText(row, 12, "text.primary")
	row.label:SetText(label)
	row.switch = createSwitch(row, false, onToggle)
	row.switch:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	if sub then
		row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -6)
		row.sub = newText(row, 11, "text.secondary")
		row.sub:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -4)
		row.sub:SetText(sub)
	else
		row.label:SetPoint("LEFT", row, "LEFT", 0, 0)
	end
	row.line = colorTex(row:CreateTexture(nil, "BACKGROUND"), "row.line")
	row.line:SetPoint("BOTTOMLEFT"); row.line:SetPoint("BOTTOMRIGHT"); row.line:SetHeight(1)
	row:SetScript("OnClick", function(self)
		if self.switch:IsEnabled() then self.switch:Click() end
	end)
	return row
end

ns.SettingsKit.newSwitchRow = newSwitchRow

local function stackRows(page, rows, anchor, gap)
	local previous = anchor
	for i, row in ipairs(rows) do
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, i == 1 and -(gap or 6) or 0)
		row:SetPoint("RIGHT", page, "RIGHT", 0, 0)
		previous = row
	end
	return previous
end

---------------------------------------------------------------------------
-- Feature page
---------------------------------------------------------------------------
local function buildFeaturePage(entry)
	local module, feature = entry.module, entry.feature
	local page = newPage()
	page.title:SetText(feature.name)
	page.desc:SetText(feature.description or "")

	page.note = newText(page, 11, "accent")
	page.note:SetText("Not available on this character")

	page.divider = colorTex(page:CreateTexture(nil, "ARTWORK"), "panel.border")
	page.divider:SetHeight(1)
	page.section = newText(page, 10, "text.secondary")
	page.section:SetText("FEATURE")

	page.rows = {}
	page.enabledRow = newSwitchRow(page, feature.enabledLabel or "Enabled", feature.enabledSub, function(on)
		PathPack:SetFeatureEnabled(module.id, feature.id, on)
	end)
	page.rows[#page.rows + 1] = page.enabledRow

	page.childRows = {}
	for _, childId in ipairs(module.featureOrder) do
		local child = module.features[childId]
		if child.parent == feature.id then
			local row = newSwitchRow(page, child.optionLabel or child.name, child.optionSub, function(on)
				PathPack:SetFeatureEnabled(module.id, child.id, on)
			end)
			row.child = child
			page.childRows[#page.childRows + 1] = row
			page.rows[#page.rows + 1] = row
		end
	end

	page.optionRows = {}
	for _, option in ipairs(feature.options or {}) do
		local row = newSwitchRow(page, option.label or option.key, option.sub, function(on)
			PathPack:SetFeatureOption(module.id, feature.id, option.key, on)
		end)
		row.option = option
		page.optionRows[#page.optionRows + 1] = row
		page.rows[#page.rows + 1] = row
	end

	if feature.pageExtra then
		local ok, extra = ns.SafeCall(feature.pageExtra, page, ns.SettingsKit)
		if ok and type(extra) == "table" and extra.SetPoint then page.extra = extra end
	end

	if feature.info then
		local box = CreateFrame("Frame", nil, page)
		box.bg = colorTex(box:CreateTexture(nil, "BACKGROUND"), "field")
		box.bg:SetAllPoints(box)
		addBorder(box, "field.border")
		box.text = newText(box, 11, "text.secondary")
		box.text:SetPoint("TOPLEFT", box, "TOPLEFT", 10, -8)
		box.text:SetPoint("RIGHT", box, "RIGHT", -10, 0)
		if box.text.SetWordWrap then box.text:SetWordWrap(true) end
		box.text:SetText(feature.info)
		page.info = box
	end

	page.Refresh = function(self)
		local available = ns:IsModuleAvailable(module)
		local enabled = PathPack:IsFeatureEnabled(module.id, feature.id)
		-- A feature waiting on isAvailable keeps its switches usable (the choice is saved) and says why.
		local waiting = available and not ns:FeatureUsable(feature)
		self.note:SetText(waiting and (feature.unavailableNote or "Not usable on this character yet") or "Not available on this character")
		self.note:ClearAllPoints()
		self.divider:ClearAllPoints()
		if available and not waiting then
			self.note:Hide()
			self.divider:SetPoint("TOPLEFT", self.desc, "BOTTOMLEFT", 0, -12)
		else
			self.note:SetPoint("TOPLEFT", self.desc, "BOTTOMLEFT", 0, -8)
			self.note:Show()
			self.divider:SetPoint("TOPLEFT", self.note, "BOTTOMLEFT", 0, -12)
		end
		self.divider:SetPoint("RIGHT", self, "RIGHT", 0, 0)
		self.section:ClearAllPoints()
		self.section:SetPoint("TOPLEFT", self.divider, "BOTTOMLEFT", 0, -12)
		local last = stackRows(self, self.rows, self.section, 4)

		self.enabledRow.switch:SetChecked(enabled)
		self.enabledRow.switch:SetSwitchEnabled(available)
		for _, row in ipairs(self.childRows) do
			row.switch:SetChecked(PathPack:IsFeatureEnabled(module.id, row.child.id))
			row.switch:SetSwitchEnabled(available and enabled)
			row:SetAlpha((available and enabled) and 1 or 0.6)
		end
		for _, row in ipairs(self.optionRows) do
			row.switch:SetChecked(PathPack:GetFeatureOption(module.id, feature.id, row.option.key) and true or false)
			row.switch:SetSwitchEnabled(available and enabled)
			row:SetAlpha((available and enabled) and 1 or 0.6)
		end
		if self.extra then
			self.extra:ClearAllPoints()
			self.extra:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, 0)
			self.extra:SetPoint("RIGHT", self, "RIGHT", 0, 0)
			if self.extra.Refresh then ns.SafeCall(self.extra.Refresh, self.extra, available, enabled) end
			last = self.extra
		end
		if self.info then
			self.info:ClearAllPoints()
			self.info:SetPoint("TOPLEFT", last, "BOTTOMLEFT", 0, -12)
			self.info:SetPoint("RIGHT", self, "RIGHT", 0, 0)
			self.info:SetHeight(math.ceil((self.info.text:GetStringHeight() or 12) + 16))
		end
	end
	return page
end

---------------------------------------------------------------------------
-- Appearance page (theme presets)
---------------------------------------------------------------------------
local CARD_GAP = 10
local CARD_W = math.floor((CONTENT_W - CARD_GAP * 2) / 3)
local CARD_H = 100
local PREVIEW_H = 62

local function escape(c)
	local function byte(v) return math.floor(math.max(0, math.min(1, v or 1)) * 255 + 0.5) end
	return ("|cff%02x%02x%02x"):format(byte(c[1]), byte(c[2]), byte(c[3]))
end

local function buildCard(page, preset, index)
	local card = CreateFrame("Button", nil, page)
	card:SetSize(CARD_W, CARD_H)
	local col, rowIndex = (index - 1) % 3, math.floor((index - 1) / 3)
	card:SetPoint("TOPLEFT", page.subtitleAnchor, "BOTTOMLEFT", col * (CARD_W + CARD_GAP), -14 - rowIndex * (CARD_H + CARD_GAP))
	card.preset = preset
	card.bg = colorTex(card:CreateTexture(nil, "BACKGROUND"), "field")
	card.bg:SetAllPoints(card)
	card.edges = addBorder(card, "field.border")

	-- Mini window preview in the preset's own colors (filled in by Refresh).
	local p = CreateFrame("Frame", nil, card)
	p:SetPoint("TOPLEFT", card, "TOPLEFT", 6, -6)
	p:SetPoint("TOPRIGHT", card, "TOPRIGHT", -6, -6)
	p:SetHeight(PREVIEW_H)
	p.bg = p:CreateTexture(nil, "BACKGROUND")
	p.bg:SetAllPoints(p)
	p.edges = {}
	for i = 1, 4 do p.edges[i] = p:CreateTexture(nil, "BORDER") end
	p.edges[1]:SetPoint("TOPLEFT"); p.edges[1]:SetPoint("TOPRIGHT"); p.edges[1]:SetHeight(1)
	p.edges[2]:SetPoint("BOTTOMLEFT"); p.edges[2]:SetPoint("BOTTOMRIGHT"); p.edges[2]:SetHeight(1)
	p.edges[3]:SetPoint("TOPLEFT"); p.edges[3]:SetPoint("BOTTOMLEFT"); p.edges[3]:SetWidth(1)
	p.edges[4]:SetPoint("TOPRIGHT"); p.edges[4]:SetPoint("BOTTOMRIGHT"); p.edges[4]:SetWidth(1)
	p.head = p:CreateTexture(nil, "ARTWORK")
	p.head:SetPoint("TOPLEFT", 1, -1); p.head:SetPoint("TOPRIGHT", -1, -1); p.head:SetHeight(14)
	p.dot = p:CreateTexture(nil, "OVERLAY")
	p.dot:SetTexture(MEDIA .. "Circle")
	p.dot:SetSize(6, 6)
	p.dot:SetPoint("LEFT", p.head, "LEFT", 5, 0)
	p.name = newText(p, 9, "text.primary")
	p.name:SetPoint("LEFT", p.dot, "RIGHT", 4, 0)
	p.ttl = newText(p, 10, "text.primary")
	p.ttl:SetPoint("TOPLEFT", p, "TOPLEFT", 7, -22)
	p.chips = {}
	local tokens = { "buff.good", "buff.warn", "buff.critical", "buff.missing" }
	for i, token in ipairs(tokens) do
		local chip = colorTex(p:CreateTexture(nil, "ARTWORK"), token)
		chip:SetSize(18, 7)
		chip:SetPoint("BOTTOMLEFT", p, "BOTTOMLEFT", 7 + (i - 1) * 22, 8)
		p.chips[i] = chip
	end
	card.preview = p

	card.label = newText(card, 12, "text.primary")
	card.label:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 8, 9)
	card.label:SetText(preset.name)

	card.chip = CreateFrame("Frame", nil, card)
	card.chip:SetSize(40, 14)
	card.chip:SetPoint("BOTTOMRIGHT", card, "BOTTOMRIGHT", -7, 8)
	card.chip.bg = colorTex(card.chip:CreateTexture(nil, "ARTWORK"), "accent")
	card.chip.bg:SetAllPoints(card.chip)
	card.chip.text = newText(card.chip, 10, "accent.on")
	card.chip.text:SetPoint("CENTER", card.chip, "CENTER", 0, 0)
	card.chip.text:SetText("Active")

	card:SetScript("OnClick", function(self)
		Theme:SetPreset(self.preset.id)
		playToggleSound(true)
	end)
	card:SetScript("OnEnter", function(self)
		if not self.isActive then setBorderToken(self.edges, "text.secondary") end
		showTooltip(self, self.preset.name, "Click to use this theme for every PathPack window.")
	end)
	card:SetScript("OnLeave", function(self)
		setBorderToken(self.edges, self.isActive and "accent" or "field.border")
		hideTooltip()
	end)

	card.Refresh = function(self)
		local t = Theme:GetPresetTokens(self.preset.id)
		local pv = self.preview
		pv.bg:SetColorTexture(unpack(t["panel.background"]))
		for _, edge in ipairs(pv.edges) do edge:SetColorTexture(unpack(t["panel.border"])) end
		pv.head:SetColorTexture(unpack(t["panel.head"]))
		pv.dot:SetVertexColor(unpack(t["accent"]))
		pv.name:SetText(escape(t["text.primary"]) .. "PathPack|r")
		pv.ttl:SetText(escape(t["text.secondary"]) .. "TTL:|r " .. escape(t["text.primary"]) .. "1h 23m|r")
		local active = Theme:GetPreset() == self.preset.id
		self.isActive = active
		setTexToken(self.bg, active and "accent.soft" or "field")
		setBorderToken(self.edges, active and "accent" or "field.border")
		setTextStyle(self.label, "text.primary", active)
		self.chip:SetShown(active)
		self.chip:SetWidth(math.ceil((self.chip.text:GetStringWidth() or 30) + 10))
	end
	return card
end

local function buildAppearancePage()
	local page = newPage()
	page.title:SetText("Appearance")
	page.desc:SetText("Theme preset for every PathPack window. Status colors never change.")
	page.subtitleAnchor = page.desc
	page.cards = {}
	for i, preset in ipairs(Theme:GetPresets()) do
		page.cards[i] = buildCard(page, preset, i)
	end
	page.Refresh = function(self)
		for _, card in ipairs(self.cards) do card:Refresh() end
	end
	return page
end

---------------------------------------------------------------------------
-- Windows page
---------------------------------------------------------------------------
local COL_W = 62
local COLUMNS = { "Show", "Lock", "Tooltips", "Reset" }

local function columnX(i)
	return CONTENT_W - (#COLUMNS - i + 1) * COL_W
end

local function buildWindowsPage()
	local page = newPage()
	page.title:SetText("Windows")
	page.desc:SetText("Every movable PathPack window. Drag a window by its header to move it.")

	local head = CreateFrame("Frame", nil, page)
	head:SetHeight(24)
	head:SetPoint("TOPLEFT", page.desc, "BOTTOMLEFT", 0, -14)
	head:SetPoint("RIGHT", page, "RIGHT", 0, 0)
	local first = newText(head, 10, "text.secondary")
	first:SetPoint("LEFT", head, "LEFT", 0, 0)
	first:SetText("Window")
	for i, name in ipairs(COLUMNS) do
		local fs = newText(head, 10, "text.secondary")
		fs:SetJustifyH("CENTER")
		fs:SetWidth(COL_W)
		fs:SetPoint("LEFT", head, "LEFT", columnX(i), 0)
		fs:SetText(name)
	end
	local line = colorTex(head:CreateTexture(nil, "BACKGROUND"), "row.line")
	line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT"); line:SetHeight(1)
	page.head = head
	page.rows = {}

	local function getRow(index)
		local row = page.rows[index]
		if row then return row end
		row = CreateFrame("Frame", nil, page)
		row:SetHeight(36)
		row:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -(index - 1) * 36)
		row:SetPoint("RIGHT", page, "RIGHT", 0, 0)
		row.name = newText(row, 12, "text.primary")
		row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
		row.name:SetWidth(columnX(1) - 8)
		local function center(widget, i)
			widget:SetPoint("CENTER", row, "LEFT", columnX(i) + COL_W / 2, 0)
		end
		row.show = createSwitch(row, true, function(on) Panel:SetWindowShown(row.key, on) end)
		center(row.show, 1)
		row.lock = createSwitch(row, true, function(on) Panel:SetLocked(row.key, on) end)
		center(row.lock, 2)
		row.tips = createSwitch(row, true, function(on) Panel:SetTooltipsEnabled(row.key, on) end)
		center(row.tips, 3)
		row.reset = createIconButton(row, RESET_ICON, 20, "Reset position", "Moves this window back to its default spot.")
		center(row.reset, 4)
		row.reset:SetScript("OnClick", function() Panel:ResetPosition(row.key) end)
		row.line = colorTex(row:CreateTexture(nil, "BACKGROUND"), "row.line")
		row.line:SetPoint("BOTTOMLEFT"); row.line:SetPoint("BOTTOMRIGHT"); row.line:SetHeight(1)
		page.rows[index] = row
		return row
	end

	page.Refresh = function()
		local list = Panel:GetWindows()
		for _, row in ipairs(page.rows) do row:Hide() end
		for i, info in ipairs(list) do
			local row = getRow(i)
			row.key = info.key
			row.name:SetText(info.title)
			row.show:SetChecked(Panel:IsWindowShown(info.key))
			row.lock:SetChecked(Panel:IsLocked(info.key))
			row.tips:SetChecked(Panel:TooltipsEnabled(info.key))
			row:Show()
		end
	end
	return page
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
local function getPage(entry)
	local key = entry.key
	if pages[key] then return pages[key] end
	local page
	if key == "appearance" then
		page = buildAppearancePage()
	elseif key == "windows" then
		page = buildWindowsPage()
	elseif key == "about" and ns.aboutPage then
		page = newPage()
		page.Refresh = function() end
		ns.SafeCall(ns.aboutPage.build, page, ns.SettingsKit)
	elseif extraPages[key] then
		page = newPage()
		page.title:SetText(extraPages[key].label)
		page.Refresh = function() end
		ns.SafeCall(extraPages[key].build, page, ns.SettingsKit)
	else
		page = buildFeaturePage(entry)
	end
	pages[key] = page
	return page
end

-- Lowest bottom edge (screen units) of everything shown inside frame, `depth` frame levels down.
local function lowestBottom(frame, depth, lowest)
	for _, region in ipairs({ frame:GetRegions() }) do
		if region:IsShown() then
			local bottom = region:GetBottom()
			if bottom and bottom < lowest then lowest = bottom end
		end
	end
	for _, child in ipairs({ frame:GetChildren() }) do
		if child:IsShown() then
			local bottom = child:GetBottom()
			if bottom and bottom < lowest then lowest = bottom end
			if depth > 0 then lowest = lowestBottom(child, depth - 1, lowest) end
		end
	end
	return lowest
end

-- Fits the page's height to its content (at least the visible pane) and updates the scroll range.
local function sizePage(page)
	local area = window.pageScroll
	local minH = math.max(1, (area:GetHeight() or 0) - PAD_Y * 2)
	page:SetHeight(minH)
	local h = minH
	local top = page:GetTop()
	if top then h = math.max(minH, math.ceil(top - lowestBottom(page, 3, top))) end
	page:SetHeight(h)
	area:SetContentHeight(h + PAD_Y * 2)
end

-- Measures again one frame later, once new text and frames have their final size.
local resizePending = false
local function sizeShownPageLater()
	if resizePending or not (C_Timer and C_Timer.After) then return end
	resizePending = true
	C_Timer.After(0, function()
		resizePending = false
		local page = selected and pages[selected]
		if window and window:IsShown() and page and page:IsShown() then ns.SafeCall(sizePage, page) end
	end)
end

local shownKey -- page currently shown; its scroll position is kept until another page is picked

refresh = function()
	if not (window and window:IsShown()) then return end
	local sections = buildModel()
	local entry = selected and findEntry(sections, selected)
	if not entry then
		entry = firstItem(sections)
		selected = entry and entry.key
	end
	layoutNav(sections)
	for key, page in pairs(pages) do
		if key ~= selected then page:Hide() end
	end
	if entry then
		local page = getPage(entry)
		if shownKey ~= entry.key then window.pageScroll:SetScroll(0) end
		shownKey = entry.key
		page:Show()
		page:Refresh()
		sizePage(page)
		sizeShownPageLater()
	end
end

---------------------------------------------------------------------------
-- Window opacity (title bar slider): absolute background alpha, saved account-wide
---------------------------------------------------------------------------
-- The slider owns the ALPHA of the window's background; the theme preset only supplies its COLOR.
-- 100% = fully solid, 0% = fully transparent, whatever alpha the preset's panel.background has.
-- The shared Panel fill (window.bg, also used by every other PathPack window and re-colored by
-- Panel on theme changes) is hidden on this window; window.fill is its own fill, which only
-- applyOpacity colors. The title-bar fill (panel.head) is a light tint drawn over that background,
-- so it keeps the preset's tint strength scaled by the slider: solid at 100%, gone at 0%.
-- 0% makes the fills fully transparent; text, borders and widgets stay opaque and usable.
local OPACITY_MIN, OPACITY_MAX, OPACITY_STEP, OPACITY_DEFAULT = 0, 100, 5, 100

-- Saved opacity in percent (PathPackDB.settingsOpacity), clamped; 100 when unset.
local function getOpacity()
	local db = ns:GetAccountDB()
	local value = db and db.settingsOpacity
	if type(value) ~= "number" then return OPACITY_DEFAULT end
	return math.max(OPACITY_MIN, math.min(OPACITY_MAX, value))
end

local function applyOpacity()
	if not window then return end
	local alpha = getOpacity() / 100
	local r, g, b = Theme:Get("panel.background")
	window.fill:SetColorTexture(r, g, b, alpha)
	window.head.bg:SetAlpha(alpha)
end

local function setOpacity(percent)
	local db = ns:GetAccountDB()
	if db then db.settingsOpacity = (percent ~= OPACITY_DEFAULT) and percent or nil end
	applyOpacity()
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local function createWindow()
	local f = Panel:Create({
		key = KEY,
		name = FRAME_NAME,
		defaultPoint = { "CENTER", "CENTER", 0, 40 },
		strata = "DIALOG",
	})
	f:SetSize(WIDTH, HEIGHT)
	f:SetToplevel(true)
	window = f
	-- Own background fill (see applyOpacity); the shared Panel fill stays hidden on this window.
	f.bg:Hide()
	f.fill = f:CreateTexture(nil, "BACKGROUND")
	f.fill:SetAllPoints(f)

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

	head.ring = tintTex(head:CreateTexture(nil, "ARTWORK"), "accent")
	head.ring:SetTexture(MEDIA .. "Ring")
	head.ring:SetVertexColor(Theme:Get("accent"))
	head.ring:SetSize(18, 18)
	head.ring:SetPoint("LEFT", head, "LEFT", 9, 0)
	head.mark = newText(head, 8, "accent", true)
	head.mark:SetPoint("CENTER", head.ring, "CENTER", 0, 0)
	head.mark:SetText("PP")
	head.title = newText(head, 13, "text.primary", true)
	head.title:SetPoint("LEFT", head.ring, "RIGHT", 8, 0)
	head.title:SetText("PathPack")
	head.version = newText(head, 11, "text.secondary")
	head.version:SetPoint("LEFT", head.title, "RIGHT", 7, 0)
	head.version:SetText("v" .. tostring(PathPack.VERSION))

	head.close = CreateFrame("Button", nil, head)
	head.close:SetSize(20, 20)
	head.close:SetPoint("RIGHT", head, "RIGHT", -5, 0)
	head.close.text = newText(head.close, 13, "text.secondary")
	head.close.text:SetPoint("CENTER", head.close, "CENTER", 0, 1)
	head.close.text:SetText("x")
	head.close:SetScript("OnClick", function() f:Hide() end)
	head.close:SetScript("OnEnter", function(self) setTextStyle(self.text, "text.primary") end)
	head.close:SetScript("OnLeave", function(self) setTextStyle(self.text, "text.secondary") end)
	f.head = head

	-- Window opacity: the background fills only; text and widgets stay fully opaque.
	local function showOpacityTooltip(self)
		showTooltip(self, "Window opacity", ("%d%% (background only)"):format(getOpacity()))
	end
	head.opacity = createSlider(head, 60, OPACITY_MIN, OPACITY_MAX, OPACITY_STEP, function(value)
		setOpacity(value)
		if GameTooltip.IsOwned and GameTooltip:IsOwned(head.opacity) then showOpacityTooltip(head.opacity) end
	end)
	head.opacity:SetPoint("RIGHT", head.close, "LEFT", -8, 0)
	head.opacity:SetScript("OnEnter", showOpacityTooltip)
	head.opacity:SetScript("OnLeave", hideTooltip)

	-- Nav (left) and content (right)
	local nav = CreateFrame("Frame", nil, f)
	nav:SetPoint("TOPLEFT", f, "TOPLEFT", 1, -HEADER_H)
	nav:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, FOOTER_H)
	nav:SetWidth(NAV_W - 1)
	nav.line = colorTex(nav:CreateTexture(nil, "BORDER"), "panel.border")
	nav.line:SetPoint("TOPRIGHT"); nav.line:SetPoint("BOTTOMRIGHT"); nav.line:SetWidth(1)
	f.nav = nav
	-- The nav list scrolls between the header and the footer, so rows never overlap the footer.
	f.navScroll = createScrollArea(nav)
	f.navScroll:SetPoint("TOPLEFT", nav, "TOPLEFT", 0, 0)
	f.navScroll:SetPoint("BOTTOMRIGHT", nav, "BOTTOMRIGHT", -1, 0)
	f.navScroll.child:SetWidth(NAV_W - 2)

	local content = CreateFrame("Frame", nil, f)
	content:SetPoint("TOPLEFT", nav, "TOPRIGHT", 0, 0)
	content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, FOOTER_H)
	f.content = content
	-- Every page (core and RegisterSettingsPage) scrolls inside the pane when it's taller.
	f.pageScroll = createScrollArea(content)
	f.pageScroll:SetAllPoints(content)
	f.pageScroll.child:SetWidth(WIDTH - NAV_W - 1)

	-- Footer
	local foot = CreateFrame("Frame", nil, f)
	foot:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, 1)
	foot:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, 1)
	foot:SetHeight(FOOTER_H - 1)
	foot.line = colorTex(foot:CreateTexture(nil, "BORDER"), "panel.border")
	foot.line:SetPoint("TOPLEFT"); foot.line:SetPoint("TOPRIGHT"); foot.line:SetHeight(1)
	f.foot = foot

	foot.reset = createButton(foot, "Reset positions", 112, 20, {
		tooltip = { "Reset positions", "Moves every PathPack window back to its default spot." },
	})
	foot.reset:SetPoint("RIGHT", foot, "RIGHT", -10, 0)
	foot.reset:SetScript("OnClick", function() Panel:ResetAllPositions() end)

	-- Opens the unified debug log (Core/DebugLog.lua), in every build.
	local log = createButton(foot, "Copy debug log", 120, 20, {
		tooltip = { "Copy debug log", "Opens the PathPack debug log: every PathPack addon's debug lines, chat output and errors this session, ready to copy." },
	})
	log:SetPoint("LEFT", foot, "LEFT", 10, 0)
	log:SetScript("OnClick", function() if ns.DebugLog then ns.DebugLog.Open() end end)
	foot.log = log

	f:SetScript("OnShow", function()
		applyOpacity()
		head.opacity:SetValueSilently(getOpacity())
		refresh()
	end)
	f:HookScript("OnHide", hideTooltip)

	-- Close with Escape.
	if UISpecialFrames then table.insert(UISpecialFrames, FRAME_NAME) end

	f:RestorePosition()
	return f
end

-- PathPack:OpenSettings([pageKey]) opens the window, optionally on a page ("appearance", "windows", "about").
function PathPack:OpenSettings(pageKey)
	if not window then createWindow() end
	if type(pageKey) == "string" then selected = pageKey end
	revealSelected = true
	window:Show()
	window:Raise()
	refresh()
end

function PathPack:ToggleSettings()
	if window and window:IsShown() then
		window:Hide()
	else
		PathPack:OpenSettings()
	end
end

ns:OnChanged(function() refresh() end)
Panel:OnChanged(function() refresh() end)
Theme:OnChanged(function()
	if not window then return end
	restyleAll()
	for _, s in ipairs(switches) do updateSwitch(s) end
	applyOpacity() -- after the re-skin, so a preset change never overrides the slider's alpha
	refresh()
end)

Panel:Describe(KEY, {
	title = "Settings",
	order = 10,
	isShown = function() return window ~= nil and window:IsShown() end,
	setShown = function(show)
		if show then PathPack:OpenSettings() elseif window then window:Hide() end
	end,
})

---------------------------------------------------------------------------
-- /pathpack status: Interface section
---------------------------------------------------------------------------
ns:AddStatusSection("Interface", function()
	local lines = {}
	local id, name = Theme:GetPreset()
	lines[#lines + 1] = ("Theme preset: %s (%s), saved account-wide"):format(tostring(name), tostring(id))
	local file = Theme:Get("font.primary")
	lines[#lines + 1] = ("Font: %s (%s)"):format(Theme:GetFontSource(), tostring(file))
	lines[#lines + 1] = ("Settings window opacity: %d%% (absolute background alpha), saved account-wide"):format(getOpacity())
	lines[#lines + 1] = "Minimap button: " .. (ns.GetMinimapStateText and ns.GetMinimapStateText() or "not loaded")
	for _, info in ipairs(Panel:GetWindows()) do
		local s = ns:GetFrameState(info.key)
		lines[#lines + 1] = ("Window %s: %s, %s, tooltips %s, position %s"):format(info.title,
			Panel:IsWindowShown(info.key) and "shown" or "hidden",
			Panel:IsLocked(info.key) and "locked" or "unlocked",
			Panel:TooltipsEnabled(info.key) and "on" or "off",
			(s and s.point) and "saved" or "default")
	end
	return lines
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
	text:SetText("PathPack's options live in their own window. You can also open it with /pathpack or the minimap button.")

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
