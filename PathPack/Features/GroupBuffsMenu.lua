-- PathPack General: Group Buffs (the buff menu).
--
-- /pathpack buffs (or /pp buffs) opens a window listing Self, Party and Raid Group N. Each row is a
-- class-colored name followed by one icon per active buff definition (self-only buffs only on the
-- Self row; their columns come last so the other columns line up):
--   missing  = full-color icon, click to cast it on that player
--   present  = desaturated and dimmed, not clickable
--   unknown  = neutral (secret aura data), not clickable
-- Clicking a name casts that player's first missing buff. One click = one cast.
-- Shift+click (0.3.3) always casts: on an icon, that buff (even if active, to refresh it before a
-- pull); on a name, the first buff in definition order. Implemented with secure modifier
-- attributes: "shift-type1"/"shift-spell1"/"shift-unit1" are always set (castable players), the
-- plain "type1"/"spell1"/"unit1" only while the buff is missing. Both change out of combat only.
--
-- Casting uses SecureActionButtonTemplate buttons (type = "spell", spell = ID, unit = token).
-- Secure attributes, sizes and positions can only change out of combat, and the window holds
-- secure buttons, so it is implicitly protected. During combat lockdown:
--   * the layout and attributes are frozen; changes are queued for PLAYER_REGEN_ENABLED and a
--     small "Updates after combat" note is shown,
--   * icon textures (non-secure regions) still update: saturation, alpha, range fading,
--   * the window can't be opened, closed, moved or closed with Escape; open/close requests are
--     queued until combat ends.
--
-- 0.4.0: this is the "Group Buffs" feature in the settings tree. Its page also holds the "Show
-- timer grid" switch (the timers feature is its child) and "Fade out-of-range players" (option
-- fadeRange, default on). Hover tooltips follow the window's Tooltips switch (Windows page). Theme
-- changes only recolor and re-font non-secure regions, so they're safe in combat; sizes and
-- anchors only change in layout(), which waits for PLAYER_REGEN_ENABLED.
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme
local Buffs = ns.Buffs
local IsSecret = PathPack.IsSecret

local MODULE_ID = ns.GENERAL_MODULE_ID
local FEATURE_ID = "groupBuffsMenu"
local FRAME_NAME = "PathPackBuffMenuFrame"

local PADDING = 8
local TITLE_HEIGHT = 18
local HEADER_HEIGHT = 16
local ROW_HEIGHT = 26
local ICON_SIZE = 22
local ICON_GAP = 4
local NAME_WIDTH = 116
local FOOTER_HEIGHT = 16
local MIN_WIDTH = 220

local PRESENT_ALPHA = 0.35
local UNKNOWN_ALPHA = 0.55
local OUT_OF_RANGE_FACTOR = 0.4
local DISABLED_ALPHA = 0.35
local ICON_CROP = { 0.08, 0.92, 0.08, 0.92 } -- ElvUI-style icon trim
local TICK_INTERVAL = 1

local enabled = false
local window
local rowPool, headerPool = {}, {}
local shownRows = {}
local columns = {}           -- active definitions in column order
local pending = { layout = false, attributes = false, open = false, close = false }
local appliedSignature = ""  -- attribute state currently on the secure buttons
local escapeRegistered = false
local updateScheduled = false
local ticker
local eventFrame = CreateFrame("Frame")
local stats = { layouts = 0, attributeApplies = 0, queuedInCombat = 0 }

local updateVisuals, applyAttributes, layout -- forward declarations
local fadeRange                              -- forward declaration
local hoveredIcon, updateIconHighlight      -- shift-hover highlight

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function inLockdown()
	return InCombatLockdown and InCombatLockdown()
end

local function setEscapeClose(on)
	if not UISpecialFrames then return end
	if on and not escapeRegistered then
		table.insert(UISpecialFrames, FRAME_NAME)
		escapeRegistered = true
	elseif not on and escapeRegistered then
		for i = #UISpecialFrames, 1, -1 do
			if UISpecialFrames[i] == FRAME_NAME then table.remove(UISpecialFrames, i) end
		end
		escapeRegistered = false
	end
end

local function updateCombatNote()
	if not window then return end
	local queued = pending.layout or pending.attributes
	if queued and inLockdown() then
		window.note:SetText("Updates after combat")
		window.note:Show()
	else
		window.note:Hide()
	end
end

-- Column order: group-castable buffs first, self-only buffs last.
local function buildColumns()
	wipe(columns)
	local defs = Buffs:GetActiveDefinitions()
	for _, def in ipairs(defs) do if not def.selfOnly then columns[#columns + 1] = def end end
	for _, def in ipairs(defs) do if def.selfOnly then columns[#columns + 1] = def end end
end

local function firstMissing(unit)
	for _, def in ipairs(columns) do
		if Buffs.AppliesTo(def, unit) and Buffs:GetEntry(unit, def).state == "missing" then return def end
	end
	return nil
end

-- Shift+click on a name: the first buff in definition (column) order.
local function firstApplicable(unit)
	for _, def in ipairs(columns) do
		if Buffs.AppliesTo(def, unit) then return def end
	end
	return nil
end

local function formatRemaining(seconds)
	if not seconds then return nil end
	seconds = math.floor(seconds + 0.5)
	if seconds >= 60 then return ("%dm"):format(math.floor(seconds / 60)) end
	return ("%ds"):format(seconds)
end

local function rankText(def, rank)
	local n = rank and Buffs.RankNumber(def, rank)
	return n and ("Rank " .. n) or ""
end

---------------------------------------------------------------------------
-- Tooltips
---------------------------------------------------------------------------
local function addHint(text)
	local r, g, b = Theme:Get("text.secondary")
	GameTooltip:AddLine(text, r, g, b, true)
end

local function tooltipsOn()
	return window ~= nil and window:TooltipsEnabled()
end

local function iconOnEnter(self)
	local def, unit = self.def, self.unit
	if not def or not unit then return end
	if not tooltipsOn() then return end
	local member = Buffs:GetMember(unit)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local pr, pg, pb = Theme:Get("text.primary")
	GameTooltip:SetText(def.displayName, pr, pg, pb)
	local entry = Buffs:GetEntry(unit, def)
	local who = member and member.name or unit
	if entry.state == "present" then
		local left = formatRemaining(Buffs.Remaining(entry))
		if left then
			addHint(("%s has it: %s left%s."):format(who, left, entry.estimated and " (estimated in combat)" or ""))
		elseif entry.timing == "permanent" then
			addHint(("%s has it (no duration)."):format(who))
		else
			addHint(("%s has it; time left is hidden from addons."):format(who))
		end
	elseif entry.state == "missing" then
		addHint(("%s doesn't have it."):format(who))
	else
		addHint(("Unknown: %s."):format(tostring(entry.why or "aura data is secret")))
	end
	local _, rank = Buffs:GetCastSpell(def, unit)
	local spellText = ("%s %s"):format(tostring(def.name), rankText(def, rank))
	if member and not Buffs.IsCastable(member) then
		addHint(member.online and "Dead: can't cast." or "Offline: can't cast.")
	else
		if self.castSpell then
			addHint(("Click: cast %s on %s."):format(spellText, who))
		else
			addHint("Click: nothing (it's not missing).")
		end
		if self.shiftSpell then addHint(("Shift-click: recast %s on %s."):format(spellText, who)) end
	end
	if inLockdown() and (pending.attributes or pending.layout) then addHint("In combat: clicks update after combat.") end
	GameTooltip:Show()
end

local function nameOnEnter(self)
	local unit = self.unit
	local member = unit and Buffs:GetMember(unit)
	if not member then return end
	if not tooltipsOn() then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	local r, g, b = Buffs.ClassColor(member.class)
	GameTooltip:SetText(member.name, r or 1, g or 1, b or 1)
	if member.level then addHint("Level " .. member.level) end
	if not Buffs.IsCastable(member) then
		addHint(member.online and "Dead: can't cast." or "Offline: can't cast.")
	else
		if self.castDef then
			addHint(("Click: cast %s (first missing buff)."):format(self.castDef.displayName))
		else
			addHint("Click: nothing missing.")
		end
		if self.shiftDef then addHint(("Shift-click: recast %s."):format(self.shiftDef.displayName)) end
	end
	GameTooltip:Show()
end

local function hideTooltip() GameTooltip:Hide() end

hoveredIcon = nil
updateIconHighlight = function(icon)
	if not icon or not icon.def or not icon.unit then return end
	local shift = IsShiftKeyDown and IsShiftKeyDown()
	icon.hl:SetShown(icon.castSpell ~= nil or (shift and icon.shiftSpell ~= nil) and true or false)
end

---------------------------------------------------------------------------
-- Widgets (created out of combat only)
---------------------------------------------------------------------------
local function applyFont(fontString, token, delta)
	Theme:ApplyFont(fontString, token, delta)
end

local function createIcon(parent)
	local b = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate")
	b:SetSize(ICON_SIZE, ICON_SIZE)
	b:RegisterForClicks("LeftButtonUp", "LeftButtonDown") -- the template fires once, per ActionButtonUseKeyDown
	b.border = b:CreateTexture(nil, "BACKGROUND")
	b.border:SetAllPoints(b)
	b.tex = b:CreateTexture(nil, "ARTWORK")
	b.tex:SetPoint("TOPLEFT", 1, -1)
	b.tex:SetPoint("BOTTOMRIGHT", -1, 1)
	b.tex:SetTexCoord(ICON_CROP[1], ICON_CROP[2], ICON_CROP[3], ICON_CROP[4])
	b.mark = b:CreateFontString(nil, "OVERLAY")
	b.mark:SetPoint("CENTER")
	applyFont(b.mark, "font.primary")
	b.mark:SetText("?")
	b.mark:Hide()
	-- Hover highlight, managed by hand: missing icons always; active (dimmed) icons only while
	-- Shift is held, since only shift-click does something there. Regions only: fine in combat.
	b.hl = b:CreateTexture(nil, "OVERLAY")
	b.hl:SetAllPoints(b.tex)
	b.hl:SetColorTexture(1, 1, 1, 0.15)
	b.hl:Hide()
	b:SetScript("OnEnter", function(self)
		hoveredIcon = self
		updateIconHighlight(self)
		iconOnEnter(self)
	end)
	b:SetScript("OnLeave", function(self)
		if hoveredIcon == self then hoveredIcon = nil end
		self.hl:Hide()
		hideTooltip()
	end)
	return b
end

local function getRow(index)
	local row = rowPool[index]
	if row then return row end
	row = { icons = {} }
	local nb = CreateFrame("Button", nil, window, "SecureActionButtonTemplate")
	nb:SetSize(NAME_WIDTH, ROW_HEIGHT - 4)
	nb:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
	nb.text = nb:CreateFontString(nil, "OVERLAY")
	nb.text:SetPoint("LEFT", 2, 0)
	nb.text:SetPoint("RIGHT", -2, 0)
	nb.text:SetJustifyH("LEFT")
	if nb.text.SetWordWrap then nb.text:SetWordWrap(false) end
	applyFont(nb.text, "font.primary")
	nb.hl = nb:CreateTexture(nil, "HIGHLIGHT")
	nb.hl:SetAllPoints(nb)
	nb.hl:SetColorTexture(1, 1, 1, 0.08)
	nb:SetScript("OnEnter", nameOnEnter)
	nb:SetScript("OnLeave", hideTooltip)
	row.name = nb
	rowPool[index] = row
	return row
end

local function getIcon(row, col)
	local icon = row.icons[col]
	if not icon then
		icon = createIcon(window)
		row.icons[col] = icon
	end
	return icon
end

local function getHeader(index)
	local header = headerPool[index]
	if header then return header end
	header = window:CreateFontString(nil, "OVERLAY")
	applyFont(header, "font.primary", -2)
	header:SetJustifyH("LEFT")
	headerPool[index] = header
	return header
end

---------------------------------------------------------------------------
-- Layout (out of combat only)
---------------------------------------------------------------------------
layout = function()
	if not window then return end
	if inLockdown() then
		if not pending.layout then stats.queuedInCombat = stats.queuedInCombat + 1 end
		pending.layout = true
		updateCombatNote()
		return
	end
	pending.layout = false
	stats.layouts = stats.layouts + 1
	buildColumns()

	for _, row in ipairs(rowPool) do
		row.name:Hide()
		row.name.unit = nil
		for _, icon in ipairs(row.icons) do icon:Hide() icon.def, icon.unit = nil, nil end
	end
	for _, header in ipairs(headerPool) do header:Hide() end
	wipe(shownRows)

	local y = PADDING + TITLE_HEIGHT
	local rowIndex, headerIndex = 0, 0
	for _, section in ipairs(Buffs:GetSections()) do
		headerIndex = headerIndex + 1
		local header = getHeader(headerIndex)
		header:ClearAllPoints()
		header:SetPoint("TOPLEFT", window, "TOPLEFT", PADDING, -y)
		header:SetText(section.title)
		header:SetTextColor(Theme:Get("text.secondary"))
		header:Show()
		y = y + HEADER_HEIGHT

		for _, unit in ipairs(section.units) do
			rowIndex = rowIndex + 1
			local row = getRow(rowIndex)
			row.unit = unit
			row.name.unit = unit
			row.name:ClearAllPoints()
			row.name:SetPoint("TOPLEFT", window, "TOPLEFT", PADDING, -(y + 2))
			row.name:Show()
			local x = PADDING + NAME_WIDTH + ICON_GAP
			for col, def in ipairs(columns) do
				local icon = getIcon(row, col)
				if Buffs.AppliesTo(def, unit) then
					icon.def, icon.unit = def, unit
					icon:ClearAllPoints()
					icon:SetPoint("TOPLEFT", window, "TOPLEFT", x, -(y + (ROW_HEIGHT - ICON_SIZE) / 2))
					icon.tex:SetTexture(def.icon)
					icon:Show()
				else
					icon:Hide()
				end
				x = x + ICON_SIZE + ICON_GAP
			end
			shownRows[#shownRows + 1] = row
			y = y + ROW_HEIGHT
		end
	end

	local width = math.max(MIN_WIDTH, PADDING * 2 + NAME_WIDTH + ICON_GAP + #columns * (ICON_SIZE + ICON_GAP))
	window:SetSize(width, y + FOOTER_HEIGHT + PADDING)
	appliedSignature = "" -- force attributes
	applyAttributes()
	updateVisuals()
	updateCombatNote()
end

---------------------------------------------------------------------------
-- Secure attributes (out of combat only)
---------------------------------------------------------------------------
-- What the attributes should be now: a string signature plus per-button spells.
local function desiredAttributes()
	local parts = {}
	local plan = {}
	for _, row in ipairs(shownRows) do
		local unit = row.unit
		local member = Buffs:GetMember(unit)
		local castable = Buffs.IsCastable(member)
		for col, icon in ipairs(row.icons) do
			if icon.def and icon:IsShown() then
				local spell, shiftSpell
				if castable then
					shiftSpell = Buffs:GetCastSpell(icon.def, unit)
					if Buffs:GetEntry(unit, icon.def).state == "missing" then spell = shiftSpell end
				end
				plan[icon] = { plain = spell or false, shift = shiftSpell or false }
				parts[#parts + 1] = unit .. ":" .. col .. "=" .. tostring(spell) .. "/" .. tostring(shiftSpell)
			end
		end
		local nameDef = castable and firstMissing(unit) or nil
		local nameSpell = nameDef and Buffs:GetCastSpell(nameDef, unit) or nil
		local shiftDef = castable and firstApplicable(unit) or nil
		local shiftSpell = shiftDef and Buffs:GetCastSpell(shiftDef, unit) or nil
		plan[row.name] = { plain = nameSpell or false, shift = shiftSpell or false }
		row.name.castDefPlanned, row.name.shiftDefPlanned = nameDef, shiftDef
		parts[#parts + 1] = unit .. ":name=" .. tostring(nameSpell) .. "/" .. tostring(shiftSpell)
	end
	return table.concat(parts, ","), plan
end

applyAttributes = function()
	if not window then return end
	local signature, plan = desiredAttributes()
	if signature == appliedSignature then
		pending.attributes = false
		updateCombatNote()
		return
	end
	if inLockdown() then
		if not pending.attributes then stats.queuedInCombat = stats.queuedInCombat + 1 end
		pending.attributes = true
		updateCombatNote()
		return
	end
	for button, spells in pairs(plan) do
		-- Plain left click: only while missing.
		if spells.plain then
			button:SetAttribute("type1", "spell")
			button:SetAttribute("spell1", spells.plain)
			button:SetAttribute("unit1", button.unit)
		else
			button:SetAttribute("type1", nil)
			button:SetAttribute("spell1", nil)
			button:SetAttribute("unit1", nil)
		end
		-- Shift+left click: always (castable players), so it also works through combat.
		if spells.shift then
			button:SetAttribute("shift-type1", "spell")
			button:SetAttribute("shift-spell1", spells.shift)
			button:SetAttribute("shift-unit1", button.unit)
		else
			button:SetAttribute("shift-type1", nil)
			button:SetAttribute("shift-spell1", nil)
			button:SetAttribute("shift-unit1", nil)
		end
		button.castSpell = spells.plain or nil
		button.shiftSpell = spells.shift or nil
		button.castDef = button.castDefPlanned       -- name buttons only; nil for icons
		button.shiftDef = button.shiftDefPlanned     -- name buttons only; nil for icons
	end
	appliedSignature = signature
	pending.attributes = false
	stats.attributeApplies = stats.attributeApplies + 1
	updateCombatNote()
end

---------------------------------------------------------------------------
-- Visuals (safe in combat: only non-secure regions change)
---------------------------------------------------------------------------
-- Returns true/false when range is known, a secret boolean (passed through untouched), or nil.
-- A secret value is never compared or tested: IsSecret is always checked first.
local function rangeOf(unit, def)
	if unit == "player" then return true end
	local spellID = def and def.highest and def.highest.id
	if spellID and C_Spell and C_Spell.IsSpellInRange then
		local ok, result = pcall(C_Spell.IsSpellInRange, spellID, unit)
		if ok then
			if IsSecret(result) then return result end
			if result ~= nil then return result and true or false end
		end
	elseif spellID and IsSpellInRange and def.name then
		local ok, result = pcall(IsSpellInRange, def.name, unit)
		if ok then
			if IsSecret(result) then return result end
			if result ~= nil then return result == 1 or result == true end
		end
	end
	if UnitInRange then
		local ok, inRange, checked = pcall(UnitInRange, unit)
		if ok then
			if IsSecret(inRange) then return inRange end
			if IsSecret(checked) or checked then return inRange and true or false end
		end
	end
	return nil
end

-- Sets a region's alpha from a range result. Secret results go to SetAlphaFromBoolean, so the
-- client applies them (the same approach as oUF's range element on Forever).
local function setRangeAlpha(region, alpha, range)
	if IsSecret(range) then
		if region.SetAlphaFromBoolean then
			region:SetAlphaFromBoolean(range, alpha, alpha * OUT_OF_RANGE_FACTOR)
		else
			region:SetAlpha(alpha)
		end
	elseif range == false then
		region:SetAlpha(alpha * OUT_OF_RANGE_FACTOR)
	else
		region:SetAlpha(alpha)
	end
end

-- "Fade out-of-range players" option (default on).
fadeRange = function()
	return PathPack:GetFeatureOption(MODULE_ID, FEATURE_ID, "fadeRange") ~= false
end

local function rangeDef(unit)
	for _, def in ipairs(columns) do
		if Buffs.AppliesTo(def, unit) then return def end
	end
	return nil
end

updateVisuals = function()
	if not window or not window:IsShown() then return end
	local nr, ng, nb = Theme:Get("buff.unknown")
	local br, bg, bb, ba = Theme:Get("panel.border")
	for _, row in ipairs(shownRows) do
		local unit = row.unit
		local member = Buffs:GetMember(unit)
		local castable = Buffs.IsCastable(member)
		local range = nil
		if castable and fadeRange() then range = rangeOf(unit, rangeDef(unit)) end

		local text = row.name.text
		text:SetText(member and member.name or unit)
		local r, g, b = Buffs.ClassColor(member and member.class)
		if not castable then
			text:SetTextColor(0.5, 0.5, 0.5)
		elseif r then
			text:SetTextColor(r, g, b)
		else
			text:SetTextColor(Theme:Get("text.primary"))
		end
		setRangeAlpha(text, castable and 1 or DISABLED_ALPHA, range)

		for _, icon in ipairs(row.icons) do
			if icon.def and icon:IsShown() then
				local entry = Buffs:GetEntry(unit, icon.def)
				local alpha
				icon.border:SetColorTexture(br, bg, bb, ba)
				icon.tex:SetVertexColor(1, 1, 1)
				icon.mark:Hide()
				if not castable then
					icon.tex:SetDesaturated(true)
					alpha = DISABLED_ALPHA
				elseif entry.state == "missing" then
					icon.tex:SetDesaturated(false)
					alpha = 1
				elseif entry.state == "present" then
					icon.tex:SetDesaturated(true)
					alpha = PRESENT_ALPHA
				else
					icon.tex:SetDesaturated(true)
					icon.tex:SetVertexColor(nr, ng, nb)
					icon.mark:SetTextColor(Theme:Get("text.secondary"))
					icon.mark:Show()
					alpha = UNKNOWN_ALPHA
				end
				setRangeAlpha(icon.tex, alpha, range)
			end
		end
	end
end

local function update()
	updateScheduled = false
	if not (enabled and window and window:IsShown()) then return end
	applyAttributes()
	updateVisuals()
end

local function requestUpdate()
	if updateScheduled then return end
	updateScheduled = true
	C_Timer.After(0.05, function() ns.SafeCall(update) end)
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local hideMenu -- forward

local function applyTheme()
	if not window then return end
	window:ApplyTheme()
	applyFont(window.title, "font.primary")
	window.title:SetTextColor(Theme:Get("text.primary"))
	applyFont(window.note, "font.primary", -2)
	window.note:SetTextColor(Theme:Get("buff.warn"))
	applyFont(window.hint, "font.primary", -3)
	window.hint:SetTextColor(Theme:Get("text.secondary"))
	applyFont(window.close.text, "font.primary")
	window.close.text:SetTextColor(Theme:Get("text.secondary"))
	for _, row in ipairs(rowPool) do
		applyFont(row.name.text, "font.primary")
		for _, icon in ipairs(row.icons) do applyFont(icon.mark, "font.primary") end
	end
	for _, header in ipairs(headerPool) do
		applyFont(header, "font.primary", -2)
		header:SetTextColor(Theme:Get("text.secondary"))
	end
	updateVisuals()
end

local function createWindow()
	local f = ns.Panel:Create({
		key = FEATURE_ID,
		name = FRAME_NAME,
		defaultPoint = { "CENTER", "CENTER", 0, 80 },
		strata = "DIALOG",
		lockInCombat = true, -- holds secure buttons
	})
	-- No SetToplevel: auto-raising an implicitly protected frame on click could be blocked in combat.

	-- Fonts are applied right after each CreateFontString: SetText on a FontString without a font
	-- errors ("Font not set"). applyTheme() at the end re-applies them with colors.
	f.title = f:CreateFontString(nil, "OVERLAY")
	applyFont(f.title, "font.primary")
	f.title:SetPoint("TOPLEFT", PADDING, -PADDING + 2)
	f.title:SetText("Group Buffs")

	f.close = CreateFrame("Button", nil, f)
	f.close:SetSize(16, 16)
	f.close:SetPoint("TOPRIGHT", -4, -4)
	f.close.text = f.close:CreateFontString(nil, "OVERLAY")
	applyFont(f.close.text, "font.primary")
	f.close.text:SetPoint("CENTER")
	f.close.text:SetText("x")
	f.close:SetScript("OnClick", function() hideMenu() end)
	f.close:SetScript("OnEnter", function(self) self.text:SetTextColor(Theme:Get("text.primary")) end)
	f.close:SetScript("OnLeave", function(self) self.text:SetTextColor(Theme:Get("text.secondary")) end)

	f.note = f:CreateFontString(nil, "OVERLAY")
	applyFont(f.note, "font.primary", -2)
	f.note:SetPoint("TOPRIGHT", f.close, "TOPLEFT", -6, -2)
	f.note:Hide()

	f.hint = f:CreateFontString(nil, "OVERLAY")
	applyFont(f.hint, "font.primary", -3)
	f.hint:SetPoint("BOTTOMLEFT", PADDING, PADDING - 2)
	f.hint:SetPoint("BOTTOMRIGHT", -PADDING, PADDING - 2)
	f.hint:SetJustifyH("LEFT")
	f.hint:SetText("Click: cast if missing \194\183 Shift-click: recast")

	f:SetScript("OnShow", function()
		Buffs:Acquire(FEATURE_ID)
		if ticker then ticker:Cancel() end
		ticker = C_Timer.NewTicker(TICK_INTERVAL, function() ns.SafeCall(updateVisuals) end)
		layout()
	end)
	f:SetScript("OnHide", function()
		if ticker then ticker:Cancel() ticker = nil end
		Buffs:Release(FEATURE_ID)
	end)

	window = f
	f:RestorePosition()
	applyTheme()
	return f
end

local function quietReason()
	if not enabled then return "Group Buffs is off. Turn it on in /pathpack." end
	local reason = Buffs:GetInactiveReason()
	if reason then return "Group buff menu: nothing to show, " .. reason .. "." end
	return nil
end

local function openMenu()
	local reason = quietReason()
	if reason then PathPack:Print(reason) return end
	if window and window:IsShown() then return end
	if inLockdown() then
		pending.open, pending.close = true, false
		PathPack:Print("The buff menu opens when combat ends.")
		return
	end
	pending.open = false
	if not window then createWindow() end
	setEscapeClose(true)
	window:Show()
	window:Raise()
end

hideMenu = function()
	if not (window and window:IsShown()) then
		pending.open = false
		return
	end
	if inLockdown() then
		pending.close, pending.open = true, false
		PathPack:Print("The buff menu closes when combat ends.")
		return
	end
	pending.close = false
	window:Hide()
end

function ns.ToggleBuffMenu()
	if window and window:IsShown() then hideMenu() else openMenu() end
end

function ns.SetBuffMenuShown(show)
	if show then openMenu() else hideMenu() end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local function afterCombat()
	if inLockdown() then
		-- Lockdown can outlast PLAYER_REGEN_ENABLED by a moment; try again shortly.
		C_Timer.After(0.5, function() ns.SafeCall(afterCombat) end)
		return
	end
	if enabled and window and window:IsShown() then setEscapeClose(true) end
	if pending.close then
		hideMenu()
	elseif pending.open and enabled then
		openMenu()
	end
	if not enabled then
		eventFrame:UnregisterAllEvents() -- the queued close (from turning the feature off) is done
		return
	end
	if window and window:IsShown() then
		if pending.layout then layout() else applyAttributes() end
		updateVisuals()
	end
	updateCombatNote()
end

eventFrame:SetScript("OnEvent", ns.Protect(function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		if not enabled then return end
		setEscapeClose(false) -- a protected window can't be hidden in combat
		updateCombatNote()
	elseif event == "PLAYER_REGEN_ENABLED" then
		afterCombat()
	elseif event == "MODIFIER_STATE_CHANGED" then
		if hoveredIcon and hoveredIcon:IsVisible() then
			updateIconHighlight(hoveredIcon)
			iconOnEnter(hoveredIcon)
		end
	end
end))

Buffs:OnChanged(function(reason)
	if not (enabled and window and window:IsShown()) then return end
	if reason == "roster" or reason == "defs" then
		if Buffs:GetInactiveReason() and not inLockdown() then
			hideMenu()
			return
		end
		layout()
	elseif reason == "auras" or reason == "flags" or reason == "levels" then
		requestUpdate()
	end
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
	if not enabled then
		add("Menu: off")
		return lines
	end
	local reason = Buffs:GetInactiveReason()
	if reason then add("Quiet: %s", reason) end
	add("Window: %s%s", (window and window:IsShown()) and "shown" or "hidden",
		window and "" or " (not created yet)")
	local state = ns:GetFrameState(FEATURE_ID)
	if state and state.point then
		add("Position: saved (%s, %.0f, %.0f)", tostring(state.point), state.x or 0, state.y or 0)
	else
		add("Position: default (not moved yet)")
	end
	local queued = {}
	if pending.layout then queued[#queued + 1] = "layout/roster" end
	if pending.attributes then queued[#queued + 1] = "click targets" end
	if pending.open then queued[#queued + 1] = "open" end
	if pending.close then queued[#queued + 1] = "close" end
	add("Combat-queued updates: %s (queued %d times this session)", #queued > 0 and table.concat(queued, ", ") or "none", stats.queuedInCombat)
	local buttons = 0
	for _, row in ipairs(rowPool) do buttons = buttons + 1 + #row.icons end
	add("Secure buttons: %d created, %d rows shown, %d layouts, %d attribute updates", buttons, #shownRows, stats.layouts, stats.attributeApplies)
	add("Escape closes it: %s", escapeRegistered and "yes" or "no (closed, or in combat)")
	return lines
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local function onEnable()
	enabled = true
	PathPack.SafeRegisterEvent(eventFrame, "PLAYER_REGEN_DISABLED")
	PathPack.SafeRegisterEvent(eventFrame, "PLAYER_REGEN_ENABLED")
	PathPack.SafeRegisterEvent(eventFrame, "MODIFIER_STATE_CHANGED")
end

local function onDisable()
	enabled = false
	eventFrame:UnregisterAllEvents()
	pending.open = false
	setEscapeClose(false)
	if window and window:IsShown() then
		if inLockdown() then
			-- Can't hide a window with secure buttons in combat: close it when combat ends.
			pending.close = true
			PathPack.SafeRegisterEvent(eventFrame, "PLAYER_REGEN_ENABLED")
		else
			window:Hide()
		end
	end
end

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Group Buffs",
	description = "A buff menu (/pathpack buffs) listing you, your party and raid groups with an icon per buff your class packs provide, plus a timer grid with how long each buff has left. Bright icons are missing.",
	defaultEnabled = true,
	options = {
		{
			key = "fadeRange",
			label = "Fade out-of-range players",
			default = true,
			OnChange = function()
				if window and window:IsShown() then updateVisuals() end
			end,
		},
	},
	info = "Click: cast if missing \194\183 Shift-click: recast even if active",
	OnEnable = onEnable,
	OnDisable = onDisable,
	GetStatus = getStatus,
})

ns.Panel:Describe(FEATURE_ID, {
	title = "Group Buffs menu",
	order = 30,
	isShown = function() return window ~= nil and window:IsShown() end,
	setShown = function(show) ns.SetBuffMenuShown(show) end,
})
