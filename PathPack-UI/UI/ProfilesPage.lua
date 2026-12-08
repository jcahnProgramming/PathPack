-- PathPack - UI: the "UI Profiles" page in the PathPack settings window (Interface > UI Profiles).
--
-- Added with PathPack:RegisterSettingsPage, so it uses the settings window's own widget kit: the
-- theme's colors and the Expressway font (font.primary), restyled live on theme changes. The kit
-- has no text field, so this file builds its own edit boxes from kit textures and Theme:ApplyFont.
--
-- Sections (0.2.0):
--   SAVE CURRENT UI    name box + Save (refused in combat), status line with capture progress
--   ADDONS TO CAPTURE  checklist of detected addons (remembered account-wide), All / None,
--                      "+ Add global" for any other SavedVariables table
--   PROFILES           one card per profile: name, date, source character, addon count, size,
--                      a large-profile warning, Apply (disabled until 0.3.0), Rename,
--                      Re-capture and Delete (red confirm strip), and a Details expander listing
--                      each captured addon, its globals and their sizes
--
-- Layout: everything sits in one `body` frame stacked top-down by layout(), which also sets the
-- body's height, so the settings window can measure the page and scroll it. After a change that
-- moves things (expand, confirm strip, capture start/end), requestLayout() asks the window to
-- refresh this page, which runs page:Refresh -> layout() and re-measures the scroll range.
local _, ns = ...
if not ns.ok then return end

local PathPack = ns.PathPack
local PathPackUI = ns.PathPackUI
local Theme = PathPack.Theme
local Profiles, Discovery = ns.Profiles, ns.Discovery

local PAGE_KEY = "uiProfiles"
local EMPTY_H = 84
local HEADER_H = 34
local FIELD_H = 22
local BTN_H = 20
local SWITCH_ROW_H = 30
local LINE_H = 15
local CARD_PAD = 10
local CARD_GAP = 8
local LABEL_W = 168 -- checklist: addon name column

ns.pageRegistered = false

local kit, page, body
-- Page state that survives refreshes.
local ui = {
	expanded = {},     -- [profileId] = true: details shown
	renaming = nil,    -- profileId being renamed
	confirm = nil,     -- { id, kind = "delete" | "recapture" }
	cardError = nil,   -- { id, text } shown under a card's actions
	flash = nil,       -- { text, kind } for the status line (refusals, errors)
	addMessage = nil,  -- { text, kind } under "+ Add global"
}

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function requestLayout()
	if page and page:IsVisible() then PathPack:OpenSettings(PAGE_KEY) end
end

local function inCombat()
	return InCombatLockdown and InCombatLockdown() or false
end

local function setButtonEnabled(b, on)
	if on then b:Enable() else b:Disable() end
	b:SetAlpha(on and 1 or 0.45)
end

local function place(frame, y, h)
	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
	frame:SetPoint("RIGHT", body, "RIGHT", 0, 0)
	if h then frame:SetHeight(h) end
	frame:Show()
end

local MESSAGE_TOKENS = { ok = "accent", warn = "danger", error = "danger", info = "text.secondary" }

-- Edit boxes: field background, 1px border (accent while focused), font.primary, placeholder.
local edits = {}

local function styleEdit(e)
	local _, size = Theme:Get("font.primary")
	Theme:ApplyFont(e, "font.primary", 11 - (type(size) == "number" and size or 12))
	e:SetTextColor(Theme:Get("text.primary"))
end

local function newEditBox(parent, placeholder, maxLetters)
	local e = CreateFrame("EditBox", nil, parent)
	e:SetHeight(FIELD_H)
	e:SetAutoFocus(false)
	e:SetMaxLetters(maxLetters or 40)
	e:SetTextInsets(7, 7, 0, 0)
	e.bg = kit.colorTex(e:CreateTexture(nil, "BACKGROUND"), "field")
	e.bg:SetAllPoints(e)
	e.edges = kit.addBorder(e, "field.border")
	styleEdit(e)
	e.placeholder = kit.newText(e, 11, "text.secondary")
	e.placeholder:SetPoint("LEFT", e, "LEFT", 7, 0)
	e.placeholder:SetText(placeholder or "")
	local function update(self)
		self.placeholder:SetShown(self:GetText() == "" and not self:HasFocus())
	end
	e:SetScript("OnEditFocusGained", function(self) kit.setBorderToken(self.edges, "accent") update(self) end)
	e:SetScript("OnEditFocusLost", function(self) kit.setBorderToken(self.edges, "field.border") update(self) end)
	e:SetScript("OnTextChanged", update)
	e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	edits[#edits + 1] = e
	return e
end

Theme:OnChanged(function()
	for _, e in ipairs(edits) do styleEdit(e) end
end)

-- A section header: divider line, small caps label, and a frame for right-aligned extras.
local function newHeader(title)
	local h = CreateFrame("Frame", nil, body)
	h:SetHeight(HEADER_H)
	h.line = kit.colorTex(h:CreateTexture(nil, "ARTWORK"), "panel.border")
	h.line:SetHeight(1)
	h.line:SetPoint("TOPLEFT"); h.line:SetPoint("TOPRIGHT")
	h.label = kit.newText(h, 10, "text.secondary")
	h.label:SetPoint("TOPLEFT", h, "TOPLEFT", 0, -14)
	h.label:SetText(title)
	h.right = kit.newText(h, 10, "text.secondary")
	h.right:SetPoint("TOPRIGHT", h, "TOPRIGHT", 0, -14)
	return h
end

local function joinNames(list, limit)
	if #list <= limit then return table.concat(list, ", ") end
	local out = {}
	for i = 1, limit do out[i] = list[i] end
	return table.concat(out, ", ") .. (", +%d more"):format(#list - limit)
end

---------------------------------------------------------------------------
-- Save section
---------------------------------------------------------------------------
local function doSave()
	local name = body.nameBox:GetText()
	local ok, err = Profiles.Save(name)
	if ok then
		body.nameBox:SetText("")
		body.nameBox:ClearFocus()
		ui.flash = nil
	else
		ui.flash = { text = err, kind = "error" }
	end
	requestLayout()
end

local function buildSave()
	body.saveHeader = newHeader("SAVE CURRENT UI")

	local row = CreateFrame("Frame", nil, body)
	row:SetHeight(FIELD_H)
	row.save = kit.createButton(row, "Save", 80, FIELD_H, {
		tooltip = { "Save current UI", "Copies the settings of every ticked addon below into a new profile. Not available in combat." },
	})
	row.save:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
	row.save:SetScript("OnClick", doSave)
	body.nameBox = newEditBox(row, "Save current UI as...", Profiles.NAME_MAX)
	body.nameBox:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
	body.nameBox:SetPoint("RIGHT", row.save, "LEFT", -8, 0)
	body.nameBox:SetScript("OnEnterPressed", doSave)
	body.saveRow = row

	-- Status line: last result / refusal, or capture progress with a bar and Cancel.
	local status = CreateFrame("Frame", nil, body)
	status.text = kit.newText(status, 11, "text.secondary")
	status.text:SetPoint("TOPLEFT", status, "TOPLEFT", 0, 0)
	status.cancel = kit.createButton(status, "Cancel", 60, 18)
	status.cancel:SetPoint("TOPRIGHT", status, "TOPRIGHT", 0, 2)
	status.cancel:SetScript("OnClick", function() Profiles.Cancel() end)
	status.track = kit.colorTex(status:CreateTexture(nil, "ARTWORK"), "switch.off")
	status.track:SetHeight(3)
	status.track:SetPoint("TOPLEFT", status, "TOPLEFT", 0, -22)
	status.track:SetPoint("TOPRIGHT", status, "TOPRIGHT", 0, -22)
	status.fill = kit.colorTex(status:CreateTexture(nil, "OVERLAY"), "accent")
	status.fill:SetHeight(3)
	status.fill:SetPoint("TOPLEFT", status.track, "TOPLEFT", 0, 0)
	body.status = status
end

-- Updates the status line in place; returns its height.
local function updateStatus()
	local status = body.status
	local text = status.text
	local state = Profiles.IsBusy() and ns.Capture.GetState()
	if state then
		local target = Profiles.GetActiveTarget()
		local label
		if state.paused then
			label = "Paused for combat. The capture resumes when combat ends."
		else
			label = ("%s \"%s\": %s (%d of %d) · %s so far"):format(
				(target and target.mode == "recapture") and "Re-capturing" or "Capturing",
				target and target.name or "?", tostring(state.label or "starting"),
				math.max(1, state.index), state.count, Profiles.FormatBytes(state.bytes))
		end
		kit.setTextStyle(text, state.paused and "danger" or "text.primary")
		text:ClearAllPoints()
		text:SetPoint("TOPLEFT", status, "TOPLEFT", 0, 0)
		text:SetPoint("RIGHT", status.cancel, "LEFT", -10, 0)
		if text.SetWordWrap then text:SetWordWrap(false) end
		text:SetText(label)
		status.cancel:Show()
		status.track:Show()
		status.fill:Show()
		local width = status.track:GetWidth() or 0
		if width <= 0 then width = kit.CONTENT_W end
		local fraction = state.count > 0 and (math.max(0, state.index - 1) / state.count) or 0
		status.fill:SetWidth(math.max(2, math.floor(width * fraction)))
		return 26
	end

	status.cancel:Hide()
	status.track:Hide()
	status.fill:Hide()
	local message = ui.flash or Profiles.GetMessage()
	local token, label
	if message then
		token, label = MESSAGE_TOKENS[message.kind] or "text.secondary", message.text
	elseif inCombat() then
		token, label = "danger", "In combat: saving is blocked until combat ends."
	else
		token, label = "text.secondary", ("Captures every ticked addon below. Per-character settings are taken from %s."):format(
			ns.Character.CurrentDisplay())
	end
	kit.setTextStyle(text, token)
	text:ClearAllPoints()
	text:SetPoint("TOPLEFT", status, "TOPLEFT", 0, 0)
	text:SetWidth(kit.CONTENT_W)
	if text.SetWordWrap then text:SetWordWrap(true) end
	text:SetText(label)
	return math.max(14, math.ceil(text:GetStringHeight() or 14))
end

---------------------------------------------------------------------------
-- Addon checklist
---------------------------------------------------------------------------
local checkRows = {}

local function updateChecklistCount()
	local d = Discovery.Get()
	local header = body.checkHeader
	if not d then
		header.right:SetText("")
		return
	end
	header.right:SetText(("%d of %d ticked"):format(#Discovery.GetChosen(), #d.list))
end

local DATA_TOOLTIP = "Content database, not UI settings — usually not worth saving in a UI profile"
local TAG_W = 34

local function showRowTooltip(row)
	local e = row.entry
	if not e then return end
	local lines = {}
	if #e.sv > 0 then lines[#lines + 1] = "Account: " .. table.concat(e.sv, ", ") end
	if #e.perChar > 0 then lines[#lines + 1] = "Per character (this one only): " .. table.concat(e.perChar, ", ") end
	local found = {}
	for _, key in ipairs({ "metadata", "registry", "known", "acedb", "custom" }) do
		if e.sources[key] then
			found[#found + 1] = ({ metadata = ".toc", registry = "registered", known = "known-addons table",
				acedb = "AceDB registry", custom = "added by you" })[key]
		end
	end
	lines[#lines + 1] = "Found via: " .. table.concat(found, ", ")
	if e.pseudo then lines[#lines + 1] = "No loaded addon owns this global; it's listed under its own name." end
	if e.kind == "data" then
		table.insert(lines, 1, DATA_TOOLTIP)
	elseif e.defaultOff then
		lines[#lines + 1] = "Off by default: its data can be very large."
	end
	local db = ns:GetDB()
	local last = db and db.snapshot.lastBytes[e.name]
	if last then lines[#lines + 1] = "Last captured size: " .. Profiles.FormatBytes(last) end
	kit.showTooltip(row, e.title, unpack(lines))
end

local function getCheckRow(i)
	local row = checkRows[i]
	if row then return row end
	row = kit.newSwitchRow(body, "", nil, function(on)
		if row.entry then
			Discovery.SetChosen(row.entry.name, on)
			updateChecklistCount()
		end
	end)
	row:SetHeight(SWITCH_ROW_H)
	row.label:SetWidth(LABEL_W)
	-- DATA tag: a small outlined chip after the name column, with its own tooltip.
	row.tag = CreateFrame("Frame", nil, row)
	row.tag:SetSize(TAG_W, 14)
	row.tag:SetPoint("LEFT", row, "LEFT", LABEL_W + 10, 0)
	kit.addBorder(row.tag, "accent")
	row.tag.text = kit.newText(row.tag, 9, "accent", true)
	row.tag.text:SetPoint("CENTER", row.tag, "CENTER", 0, 0)
	row.tag.text:SetText("DATA")
	row.tag:EnableMouse(true)
	row.tag:SetScript("OnEnter", function(self) kit.showTooltip(self, "Data addon", DATA_TOOLTIP) end)
	row.tag:SetScript("OnLeave", function() kit.hideTooltip() end)
	row.tag:SetScript("OnMouseUp", function() if row.switch:IsEnabled() then row.switch:Click() end end)
	row.meta = kit.newText(row, 10, "text.secondary")
	row.meta:SetPoint("LEFT", row, "LEFT", LABEL_W + 10, 0)
	row.remove = kit.createButton(row, "Remove", 56, 18, {
		textToken = "text.secondary",
		tooltip = { "Remove global", "Stops capturing this global. Profiles saved already keep it." },
	})
	row.remove:SetPoint("RIGHT", row.switch, "LEFT", -12, 0)
	row.remove:SetScript("OnClick", function()
		if not row.entry then return end
		for g in pairs(row.entry.custom) do Discovery.RemoveGlobal(g) end
		ui.addMessage = nil
		requestLayout()
	end)
	row:SetScript("OnEnter", showRowTooltip)
	row:SetScript("OnLeave", function() kit.hideTooltip() end)
	checkRows[i] = row
	return row
end

local function entryMeta(e)
	local parts = {}
	local version = ns.FormatVersion(e.version)
	if version then parts[#parts + 1] = version end
	if e.isAceDB then parts[#parts + 1] = "AceDB" end
	local n = #e.sv + #e.perChar
	local tables = ("%d table%s"):format(n, n == 1 and "" or "s")
	if #e.perChar > 0 then tables = tables .. (" (%d per char.)"):format(#e.perChar) end
	parts[#parts + 1] = tables
	local db = ns:GetDB()
	local last = db and db.snapshot.lastBytes[e.name]
	if last then parts[#parts + 1] = "last " .. Profiles.FormatBytes(last) end
	return table.concat(parts, " · ")
end

local function doAddGlobal()
	local ok, err = Discovery.AddGlobal(body.addBox:GetText())
	if ok then
		ui.addMessage = { text = ("Added %s. It's captured from the next save."):format(strtrim(body.addBox:GetText())), kind = "ok" }
		body.addBox:SetText("")
		body.addBox:ClearFocus()
	else
		ui.addMessage = { text = err, kind = "error" }
	end
	requestLayout()
end

local function buildChecklist()
	local header = newHeader("ADDONS TO CAPTURE")
	header.toggle = kit.createButton(header, "Hide", 48, 18)
	header.toggle:SetPoint("TOPRIGHT", header, "TOPRIGHT", 0, -10)
	header.toggle:SetScript("OnClick", function()
		local db = ns:GetDB()
		if db then db.snapshot.checklistCollapsed = (not db.snapshot.checklistCollapsed) or nil end
		requestLayout()
	end)
	header.none = kit.createButton(header, "None", 48, 18)
	header.none:SetPoint("RIGHT", header.toggle, "LEFT", -6, 0)
	header.all = kit.createButton(header, "All", 40, 18)
	header.all:SetPoint("RIGHT", header.none, "LEFT", -6, 0)
	local function setAll(on)
		local d = Discovery.Get()
		if not d then return end
		for _, e in ipairs(d.list) do Discovery.SetChosen(e.name, on) end
		requestLayout()
	end
	header.all:SetScript("OnClick", function() setAll(true) end)
	header.none:SetScript("OnClick", function() setAll(false) end)
	header.right:ClearAllPoints()
	header.right:SetPoint("RIGHT", header.all, "LEFT", -10, 0)
	body.checkHeader = header

	body.checkEmpty = kit.newText(body, 11, "text.secondary")

	local addRow = CreateFrame("Frame", nil, body)
	addRow:SetHeight(FIELD_H)
	addRow.button = kit.createButton(addRow, "+ Add global", 104, FIELD_H, {
		tooltip = { "Add global", "Captures any other SavedVariables table by its global name, for addons PathPack - UI doesn't detect." },
	})
	addRow.button:SetPoint("TOPRIGHT", addRow, "TOPRIGHT", 0, 0)
	addRow.button:SetScript("OnClick", doAddGlobal)
	body.addBox = newEditBox(addRow, "Global table name, e.g. MyAddonDB", 64)
	body.addBox:SetPoint("TOPLEFT", addRow, "TOPLEFT", 0, 0)
	body.addBox:SetPoint("RIGHT", addRow.button, "LEFT", -8, 0)
	body.addBox:SetScript("OnEnterPressed", doAddGlobal)
	body.addRow = addRow

	body.addMessage = kit.newText(body, 11, "text.secondary")
	if body.addMessage.SetWordWrap then body.addMessage:SetWordWrap(true) end
	body.addMessage:SetWidth(kit.CONTENT_W)
end

-- Lays out the checklist from y; returns the new y.
local function layoutChecklist(y)
	local db = ns:GetDB()
	local d = Discovery.Get()
	local collapsed = db and db.snapshot.checklistCollapsed
	local header = body.checkHeader
	place(header, y, HEADER_H)
	header.toggle.text:SetText(collapsed and "Show" or "Hide")
	updateChecklistCount()
	y = y + HEADER_H + 4

	local shown = 0
	if not d then
		body.checkEmpty:ClearAllPoints()
		body.checkEmpty:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
		body.checkEmpty:SetText("Addons are still loading.")
		body.checkEmpty:Show()
		y = y + 18
	elseif #d.list == 0 then
		body.checkEmpty:ClearAllPoints()
		body.checkEmpty:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
		body.checkEmpty:SetText("No addons with SavedVariables were detected. Add one with \"+ Add global\".")
		body.checkEmpty:Show()
		y = y + 18
	else
		body.checkEmpty:Hide()
		if not collapsed then
			for i, e in ipairs(d.list) do
				local row = getCheckRow(i)
				row.entry = e
				row.label:SetText(e.title)
				row.meta:SetText(entryMeta(e))
				local custom = next(e.custom) ~= nil and e.pseudo
				row.remove:SetShown(custom and true or false)
				local isData = e.kind == "data"
				row.tag:SetShown(isData)
				row.meta:ClearAllPoints()
				row.meta:SetPoint("LEFT", row, "LEFT", LABEL_W + 10 + (isData and (TAG_W + 8) or 0), 0)
				row.meta:SetPoint("RIGHT", custom and row.remove or row.switch, "LEFT", -10, 0)
				row.switch:SetChecked(Discovery.IsChosen(e))
				place(row, y, SWITCH_ROW_H)
				y = y + SWITCH_ROW_H
				shown = i
			end
		end
	end
	for i = shown + 1, #checkRows do
		checkRows[i]:Hide()
		checkRows[i].entry = nil
	end

	y = y + 10
	place(body.addRow, y, FIELD_H)
	y = y + FIELD_H
	if ui.addMessage then
		kit.setTextStyle(body.addMessage, MESSAGE_TOKENS[ui.addMessage.kind] or "text.secondary")
		body.addMessage:SetText(ui.addMessage.text)
		body.addMessage:ClearAllPoints()
		body.addMessage:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -(y + 6))
		body.addMessage:Show()
		y = y + 6 + math.max(14, math.ceil(body.addMessage:GetStringHeight() or 14))
	else
		body.addMessage:Hide()
	end
	return y
end

---------------------------------------------------------------------------
-- Profile cards
---------------------------------------------------------------------------
local cards = {}

local function closeInlineState()
	ui.renaming, ui.confirm, ui.cardError = nil, nil, nil
end

local function commitRename(card)
	local id = card.profileId
	local ok, err = Profiles.Rename(id, card.renameBox:GetText())
	if ok then
		closeInlineState()
	else
		ui.cardError = { id = id, text = err }
	end
	requestLayout()
end

local function newCard(index)
	local card = CreateFrame("Frame", nil, body)
	card.bg = kit.colorTex(card:CreateTexture(nil, "BACKGROUND"), "field")
	card.bg:SetAllPoints(card)
	kit.addBorder(card, "field.border")

	card.name = kit.newText(card, 13, "text.primary", true)
	card.name:SetPoint("TOPLEFT", card, "TOPLEFT", CARD_PAD, -CARD_PAD)
	card.name:SetPoint("RIGHT", card, "RIGHT", -CARD_PAD, 0)
	card.meta = kit.newText(card, 11, "text.secondary")
	card.meta:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -5)
	card.meta:SetPoint("RIGHT", card, "RIGHT", -CARD_PAD, 0)
	card.warn = kit.newText(card, 11, "danger")
	if card.warn.SetWordWrap then card.warn:SetWordWrap(true) end
	card.warn:SetWidth(kit.CONTENT_W - CARD_PAD * 2)
	card.err = kit.newText(card, 11, "danger")
	if card.err.SetWordWrap then card.err:SetWordWrap(true) end
	card.err:SetWidth(kit.CONTENT_W - CARD_PAD * 2)

	-- Actions
	local actions = CreateFrame("Frame", nil, card)
	actions:SetHeight(BTN_H)
	actions.apply = kit.createButton(actions, "Apply (0.3.0)", 92, BTN_H, {
		textToken = "text.secondary",
		tooltip = { "Apply", "Applying a profile arrives in PathPack - UI 0.3.0." },
	})
	actions.apply:SetPoint("LEFT", actions, "LEFT", 0, 0)
	setButtonEnabled(actions.apply, false)
	actions.rename = kit.createButton(actions, "Rename", 62, BTN_H)
	actions.rename:SetPoint("LEFT", actions.apply, "RIGHT", 6, 0)
	actions.recapture = kit.createButton(actions, "Re-capture", 78, BTN_H, {
		tooltip = { "Re-capture", "Overwrites this profile's snapshot with the current UI (the ticked addons). Name and creation date stay." },
	})
	actions.recapture:SetPoint("LEFT", actions.rename, "RIGHT", 6, 0)
	actions.delete = kit.createButton(actions, "Delete", 58, BTN_H, { textToken = "danger" })
	actions.delete:SetPoint("LEFT", actions.recapture, "RIGHT", 6, 0)
	actions.details = kit.createButton(actions, "Details", 66, BTN_H)
	actions.details:SetPoint("RIGHT", actions, "RIGHT", 0, 0)
	card.actions = actions

	actions.rename:SetScript("OnClick", function()
		closeInlineState()
		ui.renaming = card.profileId
		requestLayout()
		local p = Profiles.Get(card.profileId)
		card.renameBox:SetText(p and p.name or "")
		card.renameBox:SetFocus()
		card.renameBox:HighlightText()
	end)
	actions.recapture:SetScript("OnClick", function()
		closeInlineState()
		if inCombat() then
			ui.cardError = { id = card.profileId, text = "Can't re-capture during combat. Try again when combat ends." }
		else
			ui.confirm = { id = card.profileId, kind = "recapture" }
		end
		requestLayout()
	end)
	actions.delete:SetScript("OnClick", function()
		closeInlineState()
		ui.confirm = { id = card.profileId, kind = "delete" }
		requestLayout()
	end)
	actions.details:SetScript("OnClick", function()
		ui.expanded[card.profileId] = (not ui.expanded[card.profileId]) or nil
		requestLayout()
	end)

	-- Rename row
	local renameRow = CreateFrame("Frame", nil, card)
	renameRow:SetHeight(FIELD_H)
	renameRow.cancel = kit.createButton(renameRow, "Cancel", 60, FIELD_H)
	renameRow.cancel:SetPoint("TOPRIGHT", renameRow, "TOPRIGHT", 0, 0)
	renameRow.save = kit.createButton(renameRow, "Save", 56, FIELD_H)
	renameRow.save:SetPoint("RIGHT", renameRow.cancel, "LEFT", -6, 0)
	card.renameBox = newEditBox(renameRow, "New name", Profiles.NAME_MAX)
	card.renameBox:SetPoint("TOPLEFT", renameRow, "TOPLEFT", 0, 0)
	card.renameBox:SetPoint("RIGHT", renameRow.save, "LEFT", -8, 0)
	card.renameBox:SetScript("OnEnterPressed", function() commitRename(card) end)
	card.renameBox:SetScript("OnEscapePressed", function()
		closeInlineState()
		requestLayout()
	end)
	renameRow.save:SetScript("OnClick", function() commitRename(card) end)
	renameRow.cancel:SetScript("OnClick", function()
		closeInlineState()
		requestLayout()
	end)
	card.renameRow = renameRow

	-- Confirm strip (red, replaces the actions): Delete or Re-capture
	local confirm = CreateFrame("Frame", nil, card)
	confirm:SetHeight(44)
	confirm.bg = kit.colorTex(confirm:CreateTexture(nil, "BACKGROUND"), "danger.soft")
	confirm.bg:SetAllPoints(confirm)
	kit.addBorder(confirm, "danger")
	confirm.ok = kit.createButton(confirm, "Delete", 74, BTN_H, { textToken = "danger" })
	confirm.ok:SetPoint("RIGHT", confirm, "RIGHT", -10, 0)
	confirm.cancel = kit.createButton(confirm, "Cancel", 60, BTN_H)
	confirm.cancel:SetPoint("RIGHT", confirm.ok, "LEFT", -6, 0)
	confirm.text = kit.newText(confirm, 11, "text.primary")
	confirm.text:SetPoint("LEFT", confirm, "LEFT", 10, 0)
	confirm.text:SetPoint("RIGHT", confirm.cancel, "LEFT", -10, 0)
	if confirm.text.SetWordWrap then confirm.text:SetWordWrap(true) end
	confirm.cancel:SetScript("OnClick", function()
		closeInlineState()
		requestLayout()
	end)
	confirm.ok:SetScript("OnClick", function()
		local c = ui.confirm
		closeInlineState()
		if not c then return end
		if c.kind == "delete" then
			Profiles.Delete(c.id)
			ui.expanded[c.id] = nil
			if kit.playToggleSound then kit.playToggleSound(false) end
		else
			local ok, err = Profiles.Recapture(c.id)
			if not ok then ui.cardError = { id = c.id, text = err } end
		end
		requestLayout()
	end)
	card.confirm = confirm

	-- Details
	card.details = CreateFrame("Frame", nil, card)
	card.lines = {}

	cards[index] = card
	return card
end

local function getLine(card, i)
	local fs = card.lines[i]
	if not fs then
		fs = kit.newText(card.details, 11, "text.primary")
		card.lines[i] = fs
	end
	return fs
end

-- Two lines: a details line doesn't wrap.
local SHARED_NOTE = { "SHARED: This addon can't tell your same-named characters apart —", "applying will affect all of them." }

-- Fills the details expander; returns its height.
local function fillDetails(card, p)
	local n = 0
	local function add(text, token, indent)
		n = n + 1
		local fs = getLine(card, n)
		kit.setTextStyle(fs, token)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", card.details, "TOPLEFT", indent or 0, -(n - 1) * LINE_H)
		fs:SetPoint("RIGHT", card.details, "RIGHT", 0, 0)
		fs:SetText(text)
		fs:Show()
	end

	local names = {}
	for name in pairs(p.addons or {}) do names[#names + 1] = name end
	table.sort(names, function(a, b)
		local ba, bb = p.addons[a].bytes or 0, p.addons[b].bytes or 0
		if ba ~= bb then return ba > bb end
		return a:lower() < b:lower()
	end)
	if #names == 0 then add("No addons were captured.", "text.secondary") end
	for _, name in ipairs(names) do
		local a = p.addons[name]
		local parts = { name }
		local version = ns.FormatVersion(a.version)
		if version then parts[#parts + 1] = version end
		if a.isAceDB then parts[#parts + 1] = "AceDB" end
		parts[#parts + 1] = Profiles.FormatBytes(a.bytes)
		local large = (a.bytes or 0) >= Profiles.LARGE_ADDON_BYTES
		if large then parts[#parts + 1] = "large" end
		if a.sharedCharKey then parts[#parts + 1] = "SHARED" end
		add(table.concat(parts, " · "), (large or a.sharedCharKey) and "danger" or "text.primary")

		local globals = {}
		for g in pairs(a.sv or {}) do globals[#globals + 1] = g end
		table.sort(globals)
		local function aceSuffix(g)
			local k = a.aceKeys and a.aceKeys[g]
			if not k then return (a.aceDB and a.aceDB[g]) and ", AceDB" or "" end
			return (", AceDB key %q%s"):format(tostring(k.char), k.sharedCharKey and " · SHARED" or "")
		end
		local function isShared(g)
			local k = a.aceKeys and a.aceKeys[g]
			return k and k.sharedCharKey
		end
		for _, g in ipairs(globals) do
			local bytes = a.svBytes and a.svBytes[g]
			add(("%s · account%s%s"):format(g, aceSuffix(g),
				bytes and (" · " .. Profiles.FormatBytes(bytes)) or ""), isShared(g) and "danger" or "text.secondary", 14)
		end
		local chars = {}
		for charKey in pairs(a.perChar or {}) do chars[#chars + 1] = charKey end
		table.sort(chars)
		for _, charKey in ipairs(chars) do
			local perChar = {}
			for g in pairs(a.perChar[charKey]) do perChar[#perChar + 1] = g end
			table.sort(perChar)
			for _, g in ipairs(perChar) do
				local bytes = a.perCharBytes and a.perCharBytes[charKey] and a.perCharBytes[charKey][g]
				add(("%s · %s%s%s"):format(g, charKey, aceSuffix(g), bytes and (" · " .. Profiles.FormatBytes(bytes)) or ""),
					isShared(g) and "danger" or "text.secondary", 14)
			end
		end
		if a.sharedCharKey then
			for _, text in ipairs(SHARED_NOTE) do add(text, "danger", 14) end
		end
		if (a.skipped or 0) > 0 then
			add(("%d value%s left out (functions, frames, loops)"):format(a.skipped, a.skipped == 1 and "" or "s"), "text.secondary", 14)
		end
	end
	for i = n + 1, #card.lines do card.lines[i]:Hide() end
	return n * LINE_H
end

-- Lays out one card for profile p; returns the card's height.
local function layoutCard(card, p, busy)
	card.profileId = p.id
	card.name:SetText(p.name)
	local count = Profiles.CountAddons(p)
	card.meta:SetText(("%s · %s · %d addon%s · %s"):format(Profiles.FormatDate(p.updatedAt), Profiles.SourceDisplay(p),
		count, count == 1 and "" or "s", Profiles.FormatBytes(p.totalBytes)))

	local y = CARD_PAD + 16 + 5 + 13
	if (p.totalBytes or 0) >= Profiles.LARGE_BYTES then
		card.warn:SetText(("Large profile (%s). It's kept, but big SavedVariables slow down every login and /reload. Untick the biggest addons and Re-capture to shrink it."):format(
			Profiles.FormatBytes(p.totalBytes)))
		card.warn:ClearAllPoints()
		card.warn:SetPoint("TOPLEFT", card, "TOPLEFT", CARD_PAD, -(y + 5))
		card.warn:Show()
		y = y + 5 + math.ceil(card.warn:GetStringHeight() or 14)
	else
		card.warn:Hide()
	end
	y = y + 10

	local renaming = ui.renaming == p.id
	local confirming = ui.confirm and ui.confirm.id == p.id and ui.confirm.kind
	card.actions:Hide()
	card.renameRow:Hide()
	card.confirm:Hide()
	local function placeIn(frame, h)
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", card, "TOPLEFT", CARD_PAD, -y)
		frame:SetPoint("RIGHT", card, "RIGHT", -CARD_PAD, 0)
		frame:SetHeight(h)
		frame:Show()
		y = y + h
	end
	if confirming then
		local c = card.confirm
		if confirming == "delete" then
			c.text:SetText(("Delete \"%s\"? Its snapshot (%d addon%s, %s) can't be recovered."):format(
				p.name, count, count == 1 and "" or "s", Profiles.FormatBytes(p.totalBytes)))
			c.ok.text:SetText("Delete")
		else
			c.text:SetText(("Overwrite \"%s\" with the current UI? The old snapshot is replaced."):format(p.name))
			c.ok.text:SetText("Overwrite")
		end
		setButtonEnabled(c.ok, confirming == "delete" or not busy)
		placeIn(c, 44)
	elseif renaming then
		placeIn(card.renameRow, FIELD_H)
	else
		local a = card.actions
		a.details.text:SetText(ui.expanded[p.id] and "Hide details" or "Details")
		a.details:SetWidth(ui.expanded[p.id] and 90 or 66)
		setButtonEnabled(a.recapture, not busy)
		placeIn(a, BTN_H)
	end

	if ui.cardError and ui.cardError.id == p.id then
		card.err:SetText(ui.cardError.text)
		card.err:ClearAllPoints()
		card.err:SetPoint("TOPLEFT", card, "TOPLEFT", CARD_PAD, -(y + 6))
		card.err:Show()
		y = y + 6 + math.ceil(card.err:GetStringHeight() or 14)
	else
		card.err:Hide()
	end

	if ui.expanded[p.id] then
		y = y + 10
		local h = fillDetails(card, p)
		card.details:ClearAllPoints()
		card.details:SetPoint("TOPLEFT", card, "TOPLEFT", CARD_PAD, -y)
		card.details:SetPoint("RIGHT", card, "RIGHT", -CARD_PAD, 0)
		card.details:SetHeight(math.max(1, h))
		card.details:Show()
		y = y + h
	else
		card.details:Hide()
	end
	return y + CARD_PAD
end

local function buildProfiles()
	body.profilesHeader = newHeader("PROFILES")

	local empty = CreateFrame("Frame", nil, body)
	empty.bg = kit.colorTex(empty:CreateTexture(nil, "BACKGROUND"), "field")
	empty.bg:SetAllPoints(empty)
	kit.addBorder(empty, "field.border")
	empty.title = kit.newText(empty, 13, "text.primary", true)
	empty.title:SetJustifyH("CENTER")
	empty.title:SetPoint("BOTTOM", empty, "CENTER", 0, 4)
	empty.title:SetText("No profiles yet")
	empty.sub = kit.newText(empty, 11, "text.secondary")
	empty.sub:SetJustifyH("CENTER")
	empty.sub:SetPoint("TOP", empty, "CENTER", 0, -6)
	empty.sub:SetText("Name your current UI above and press Save.")
	body.empty = empty

	body.footer = kit.newText(body, 10, "text.secondary")
end

local function layoutProfiles(y)
	local list = Profiles.List()
	local header = body.profilesHeader
	place(header, y, HEADER_H)
	header.right:SetText(#list == 0 and "" or ("%d profile%s · %s stored"):format(#list, #list == 1 and "" or "s",
		Profiles.FormatBytes(Profiles.TotalBytes())))
	y = y + HEADER_H + 4

	-- Drop inline states that point at deleted profiles.
	if ui.renaming and not Profiles.Get(ui.renaming) then ui.renaming = nil end
	if ui.confirm and not Profiles.Get(ui.confirm.id) then ui.confirm = nil end
	if ui.cardError and not Profiles.Get(ui.cardError.id) then ui.cardError = nil end

	local busy = Profiles.IsBusy()
	if #list == 0 then
		place(body.empty, y, EMPTY_H)
		y = y + EMPTY_H
	else
		body.empty:Hide()
		for i, p in ipairs(list) do
			local card = cards[i] or newCard(i)
			local h = layoutCard(card, p, busy)
			place(card, y, h)
			y = y + h + CARD_GAP
		end
		y = y - CARD_GAP
	end
	for i = #list + 1, #cards do cards[i]:Hide() end
	return y
end

---------------------------------------------------------------------------
-- Page
---------------------------------------------------------------------------
local function layout()
	if not body then return end
	local y = 0
	place(body.saveHeader, y, HEADER_H)
	y = y + HEADER_H + 2
	place(body.saveRow, y, FIELD_H)
	setButtonEnabled(body.saveRow.save, not Profiles.IsBusy())
	y = y + FIELD_H + 8
	local statusH = updateStatus()
	place(body.status, y, statusH)
	y = y + statusH + 14

	y = layoutChecklist(y) + 14
	y = layoutProfiles(y) + 12

	local db = ns:GetDB()
	local mode = Discovery.GetMetadataMode()
	body.footer:ClearAllPoints()
	body.footer:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
	body.footer:SetText(("PathPack - UI %s · schema %s · SavedVariables from %s"):format(ns.FormatVersion(PathPackUI.VERSION) or "dev",
		db and tostring(db.schemaVersion) or "?",
		mode == "runtime" and ".toc metadata" or (mode == "fallback" and "registry + known addons + AceDB" or "-")))
	y = y + 14
	body:SetHeight(y)
end

local function build(p, k)
	page, kit = p, k
	page.desc:SetText("Save your whole UI as a profile (every addon's settings plus Blizzard settings) and swap between profiles on any character. Applying profiles arrives in 0.3.0.")

	body = CreateFrame("Frame", nil, page)
	body:SetPoint("TOPLEFT", page.desc, "BOTTOMLEFT", 0, -8)
	body:SetWidth(kit.CONTENT_W)
	body:SetHeight(1)
	page.body = body

	buildSave()
	buildChecklist()
	buildProfiles()

	page:HookScript("OnHide", function()
		-- Inline states don't outlive the page; a message from a refusal doesn't either.
		closeInlineState()
		ui.flash = nil
		ui.addMessage = nil
	end)

	page.Refresh = function()
		layout()
	end
end

-- Opens the PathPack settings window on this page. Returns false when the core can't host it.
function ns.OpenPage()
	if not ns.pageRegistered then return false end
	PathPack:OpenSettings(PAGE_KEY)
	return true
end

---------------------------------------------------------------------------
-- Live updates
---------------------------------------------------------------------------
Profiles.OnChanged(function(reason)
	if not (page and page:IsVisible()) then return end
	if reason == "progress" then
		-- Same height while running: update the line and bar in place.
		updateStatus()
	else
		if reason == "done" or reason == "start" then ui.flash = nil end
		requestLayout()
	end
end)

local function onCombatChange()
	if page and page:IsVisible() and not Profiles.IsBusy() then requestLayout() end
end
ns:On("PLAYER_REGEN_DISABLED", onCombatChange)
ns:On("PLAYER_REGEN_ENABLED", onCombatChange)

if type(PathPack.RegisterSettingsPage) == "function" then
	local ok = ns.SafeCall(PathPack.RegisterSettingsPage, PathPack, PAGE_KEY, {
		label = "UI Profiles",
		order = 100,
		build = build,
	})
	ns.pageRegistered = ok and true or false
else
	ns.Debug("This PathPack has no RegisterSettingsPage, so the UI Profiles page isn't added. Update PathPack.")
end
