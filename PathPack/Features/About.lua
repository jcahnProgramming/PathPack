-- PathPack core: the About page (0.7.0), the last entry in the settings sidebar (ABOUT > About).
-- Also /pathpack about (/pp about).
--
-- Sections: title and one-line description, byline, the installed PathPack addons with versions
-- (only loaded ones; each marked "(not used on this character)" when it isn't relevant here, with
-- the same rules as What's New), links, license, credits for the embedded libraries (as recorded in
-- Libs/LICENSES.md) and a button that opens What's New.
--
-- WoW can't open URLs, so each link sits in a read-only edit box: clicking it selects the whole
-- link, Ctrl+C copies it, and typing can't change it.
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme

local About = {}
ns.About = About

local DESCRIPTION = "Small, focused quality-of-life addons for WoW Forever: a shared core with general features, class packs, UI profiles and gear scoring."
local BYLINE = "Built by Path \194\183 MeowNetStudios"

local LINKS = {
	{ label = "Source code", url = "https://github.com/jcahnProgramming/PathPack" },
	{ label = "Report a bug", url = "https://github.com/jcahnProgramming/PathPack/issues" },
	{ label = "Support development (Buy Me a Coffee)", url = "https://buymeacoffee.com/pathplays" },
}

local LICENSE = "GPL-3.0. Free and open source."

-- Embedded libraries (Libs/LICENSES.md).
local CREDITS = {
	{ "LibStub", "Kaelten, Cladhaire, ckknight, Mikk, Ammo, Nevcairiel, joshborke", "public domain" },
	{ "CallbackHandler-1.0", "Ace3 Development Team", "BSD-style (Ace3)" },
	{ "LibDataBroker-1.1", "tekkub", "no license file shipped" },
	{ "LibDBIcon-1.0", "the LibDBIcon-1.0 project", "no license file shipped" },
	{ "LibSharedMedia-3.0", "Elkano", "LGPL v2.1" },
}

local FIELD_H = 22
local edits = {}

local function styleEdit(e)
	local _, size = Theme:Get("font.primary")
	Theme:ApplyFont(e, "font.primary", 11 - (type(size) == "number" and size or 12))
	e:SetTextColor(Theme:Get("text.primary"))
end

-- A read-only, copyable link box: click selects everything, typing restores the link.
local function newLinkBox(parent, kit, url)
	local e = CreateFrame("EditBox", nil, parent)
	e:SetHeight(FIELD_H)
	e:SetAutoFocus(false)
	e:SetTextInsets(7, 7, 0, 0)
	e.bg = kit.colorTex(e:CreateTexture(nil, "BACKGROUND"), "field")
	e.bg:SetAllPoints(e)
	e.edges = kit.addBorder(e, "field.border")
	styleEdit(e)
	e.url = url
	e:SetText(url)
	e:SetCursorPosition(0)
	e:SetScript("OnTextChanged", function(self, userInput)
		if userInput then
			self:SetText(self.url)
			self:HighlightText()
		end
	end)
	e:SetScript("OnEditFocusGained", function(self)
		kit.setBorderToken(self.edges, "accent")
		self:HighlightText()
	end)
	e:SetScript("OnEditFocusLost", function(self)
		kit.setBorderToken(self.edges, "field.border")
		self:HighlightText(0, 0)
		self:SetCursorPosition(0)
	end)
	e:SetScript("OnMouseUp", function(self)
		self:SetFocus()
		self:HighlightText()
	end)
	e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	e:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	e:SetScript("OnEnter", function(self)
		kit.showTooltip(self, "Copy link", "Click to select it, then press Ctrl+C. WoW can't open links itself.")
	end)
	e:SetScript("OnLeave", function() kit.hideTooltip() end)
	edits[#edits + 1] = e
	return e
end

Theme:OnChanged(function()
	for _, e in ipairs(edits) do styleEdit(e) end
end)

-- A section header: divider line and a small caps label. Returns the label (anchor for the next row).
local function newHeader(page, kit, prev, title)
	local line = kit.colorTex(page:CreateTexture(nil, "ARTWORK"), "panel.border")
	line:SetHeight(1)
	line:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -14)
	line:SetPoint("RIGHT", page, "RIGHT", 0, 0)
	local label = kit.newText(page, 10, "text.secondary")
	label:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -10)
	label:SetText(title)
	return label
end

local function wrapText(page, kit, px, token, text, width)
	local fs = kit.newText(page, px, token)
	if fs.SetWordWrap then fs:SetWordWrap(true) end
	fs:SetWidth(width)
	fs:SetText(text)
	return fs
end

local function slashText()
	return ns.shortSlashActive and "/pp" or "/pathpack"
end

local function build(page, kit)
	local W = kit.CONTENT_W
	page.title:SetText("PathPack")
	page.desc:SetText(DESCRIPTION)

	local byline = kit.newText(page, 12, "accent")
	byline:SetPoint("TOPLEFT", page.desc, "BOTTOMLEFT", 0, -8)
	byline:SetText(BYLINE)

	-- Installed addons (filled in Refresh: relevance needs the character's class).
	local installedHead = newHeader(page, kit, byline, "INSTALLED")
	page.addonRows = {}
	page.addonsEnd = CreateFrame("Frame", nil, page)
	page.addonsEnd:SetSize(1, 1)

	-- Links
	local linksHead = newHeader(page, kit, page.addonsEnd, "LINKS")
	local prev = linksHead
	page.linkBoxes = {}
	for i, link in ipairs(LINKS) do
		local label = kit.newText(page, 11, "text.secondary")
		label:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, i == 1 and -8 or -10)
		label:SetText(link.label)
		local box = newLinkBox(page, kit, link.url)
		box:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -4)
		box:SetWidth(W)
		page.linkBoxes[i] = box
		prev = box
	end
	local hint = kit.newText(page, 10, "text.secondary")
	hint:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -6)
	hint:SetText("Click a link to select it, then press Ctrl+C to copy it.")

	-- License
	local licenseHead = newHeader(page, kit, hint, "LICENSE")
	local license = kit.newText(page, 12, "text.primary")
	license:SetPoint("TOPLEFT", licenseHead, "BOTTOMLEFT", 0, -8)
	license:SetText(LICENSE)

	-- Credits
	local creditsHead = newHeader(page, kit, license, "CREDITS")
	local intro = wrapText(page, kit, 11, "text.secondary", "PathPack embeds these libraries unchanged:", W)
	intro:SetPoint("TOPLEFT", creditsHead, "BOTTOMLEFT", 0, -8)
	prev = intro
	for _, c in ipairs(CREDITS) do
		local fs = wrapText(page, kit, 11, "text.primary", c[1] .. "  \194\183  " .. c[2] .. "  \194\183  " .. c[3], W)
		fs:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -5)
		prev = fs
	end

	-- What's New
	page.whatsNew = kit.createButton(page, "Open What's New", 130, 22, {
		tooltip = { "What's New", "The latest notes for your PathPack addons. Also " .. slashText() .. " changelog." },
	})
	page.whatsNew:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -16)
	page.whatsNew:SetScript("OnClick", function()
		if ns.WhatsNew then ns.WhatsNew.Open() end
	end)

	page.Refresh = function(self)
		local list = ns.WhatsNew and ns.WhatsNew.Addons() or {}
		local anchor = installedHead
		for i, a in ipairs(list) do
			local row = self.addonRows[i]
			if not row then
				row = CreateFrame("Frame", nil, self)
				row:SetHeight(18)
				row.name = kit.newText(row, 12, "text.primary")
				row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
				row.version = kit.newText(row, 12, "text.secondary")
				row.version:SetPoint("RIGHT", row, "RIGHT", 0, 0)
				row.version:SetJustifyH("RIGHT")
				self.addonRows[i] = row
			end
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, i == 1 and -6 or -2)
			row:SetWidth(W)
			row.name:SetText(a.title .. (a.relevant and "" or "  |cff888888(not used on this character)|r"))
			row.version:SetText(a.version or "?")
			row:SetAlpha(a.relevant and 1 or 0.6)
			row:Show()
			anchor = row
		end
		for i = #list + 1, #self.addonRows do self.addonRows[i]:Hide() end
		self.addonsEnd:ClearAllPoints()
		self.addonsEnd:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, 0)
	end
end

ns.aboutPage = { label = "About", build = build }

-- /pathpack about
function About.Open()
	PathPack:OpenSettings("about")
end
