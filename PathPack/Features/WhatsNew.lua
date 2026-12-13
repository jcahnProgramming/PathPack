-- PathPack General: What's New (0.7.0).
--
-- After a PathPack addon updates, a window shows the changes relevant to this character, once.
--
-- Data: each addon's CHANGELOG.md is the single source of truth. scripts/build-changelogs.ps1 (or .sh)
-- turns it into a generated Changelog.lua (ns.CHANGELOG), listed in that addon's .toc, and the addon
-- hands it to the core:
--
--   PathPack:RegisterChangelog(addonName, entries [, opts])   (additive; API_VERSION stays 2;
--                                                              check type(PathPack.RegisterChangelog))
--     addonName  the addon's folder / .toc name ("PathPack-Priest"); its .toc Version is the current
--                version
--     entries    ns.CHANGELOG from the generated Changelog.lua, newest first:
--                { version = "0.7.2", date = "2026-12-13" | nil, items = { { kind, level, text }, ... } }
--                kind "h" = section heading ("Fixed"), "p" = paragraph, "b" = bullet; level 0 = top, 1, 2 = nested
--     opts       { title = "PathPack - Priest", moduleId = "Priest" }
--                moduleId: the notes are relevant only while that PathPack module is available on this
--                character (class packs); without it they are relevant whenever the addon is loaded.
--
-- Relevance: PathPack (core) always; an addon registered with a moduleId only while that module is
-- available here (PathPack - Priest only on priests); any other registered addon while it's loaded.
--
-- Tracking (per character, PathPackCharDB.whatsNew.seen[addonName] = "x.y.z"): about 4 s after the
-- first PLAYER_ENTERING_WORLD, every relevant addon whose current version is newer than the last one
-- seen gets every changelog entry after the last seen version up to the current one. A never-seen
-- addon (new install, or the first time with What's New) gets only its latest entry. Closing the
-- window (Got it, Escape, the x) marks every relevant addon's current version seen. In combat or
-- during an encounter the window waits for PLAYER_REGEN_ENABLED / ENCOUNTER_END. With "Show What's
-- New after updates" off, new versions are marked seen without showing.
--
-- Window ("whatsNew", PathPackWhatsNewFrame): the settings widget kit, Expressway, movable by its
-- header, Escape closes it. Grouped by addon (name + version), newest entry first, scrollable, plain
-- text (the generator strips Markdown; glyphs Expressway lacks are replaced here). Buttons: "Got it",
-- and "All versions" / "Latest only". /pathpack changelog (/pp changelog) opens it with the latest
-- entry of each relevant addon.
local ADDON_NAME, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme

local MODULE_ID = ns.GENERAL_MODULE_ID
local FEATURE_ID = "whatsNew"
local KEY = "whatsNew"
local FRAME_NAME = "PathPackWhatsNewFrame"
local W, H = 500, 440
local HEADER_H, FOOTER_H = 28, 40
local SETTLE = 4          -- seconds after the first PLAYER_ENTERING_WORLD before checking
local RETRY = 2           -- seconds after combat / an encounter ends before trying again

local getMetadata = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata

local WhatsNew = {}
ns.WhatsNew = WhatsNew

local registry, order = {}, {}   -- [addonName] = reg; registration order
local window
local mode = "browse"            -- "update" (after an update) | "browse" (/pathpack changelog)
local showAll = false
local updates                    -- the last collectUpdates() result shown in "update" mode
local state = { checked = false, pending = false, waitingFor = nil, shownAuto = false, result = "not checked yet" }
local encounterActive = false

---------------------------------------------------------------------------
-- Versions
---------------------------------------------------------------------------
local function parseVersion(v)
	if type(v) ~= "string" then return nil end
	local a, b, c = v:match("^[vV]?(%d+)%.(%d+)%.?(%d*)")
	if not a then return nil end
	return { tonumber(a), tonumber(b), tonumber(c) or 0 }
end

local function compareVersions(a, b)
	for i = 1, 3 do
		if a[i] ~= b[i] then return a[i] < b[i] and -1 or 1 end
	end
	return 0
end

local function versionText(p) return ("%d.%d.%d"):format(p[1], p[2], p[3]) end

---------------------------------------------------------------------------
-- Registration (public API)
---------------------------------------------------------------------------
-- PathPack:RegisterChangelog(addonName, entries [, opts]): see the header.
function PathPack:RegisterChangelog(addonName, entries, opts)
	if type(addonName) ~= "string" or addonName == "" then
		error("PathPack:RegisterChangelog(addonName, entries [, opts]): addonName must be the addon's folder name", 2)
	end
	if type(entries) ~= "table" then
		error("PathPack:RegisterChangelog: entries must be the list from the addon's generated Changelog.lua", 2)
	end
	if opts ~= nil and type(opts) ~= "table" then
		error("PathPack:RegisterChangelog: opts must be a table or nil", 2)
	end
	opts = opts or {}
	local list = {}
	for _, e in ipairs(entries) do
		local p = type(e) == "table" and parseVersion(e.version)
		if p then list[#list + 1] = { version = versionText(p), parsed = p, date = e.date, items = type(e.items) == "table" and e.items or {} } end
	end
	table.sort(list, function(a, b) return compareVersions(a.parsed, b.parsed) > 0 end) -- newest first
	if not registry[addonName] then order[#order + 1] = addonName end
	registry[addonName] = {
		name = addonName,
		title = type(opts.title) == "string" and opts.title or addonName,
		moduleId = type(opts.moduleId) == "string" and opts.moduleId or nil,
		core = addonName == ADDON_NAME,
		entries = list,
	}
	return true
end

-- Current version: the .toc Version, else the newest changelog entry.
local function currentVersion(reg)
	local raw = getMetadata and getMetadata(reg.name, "Version")
	local p = parseVersion(raw)
	if not p and reg.entries[1] then p = reg.entries[1].parsed end
	return p
end

-- Is this addon's news relevant on this character? Returns relevant, reason.
local function relevance(reg)
	if reg.core then return true, "core" end
	if reg.moduleId then
		local module = ns.modules[reg.moduleId]
		if not module then return false, "module " .. reg.moduleId .. " not registered" end
		if ns:IsModuleAvailable(module) then return true, "module " .. reg.moduleId .. " available" end
		return false, "not available on this character (" .. tostring(module.class or "?") .. " only)"
	end
	return true, "loaded"
end

-- Core first, then by title.
local function sortedRegs()
	local list = {}
	for _, name in ipairs(order) do list[#list + 1] = registry[name] end
	table.sort(list, function(a, b)
		if a.core ~= b.core then return a.core end
		return a.title < b.title
	end)
	return list
end

---------------------------------------------------------------------------
-- Saved state (per character)
---------------------------------------------------------------------------
local function seenTable()
	if not ns.dbLoaded or type(PathPackCharDB) ~= "table" then return nil end
	local w = PathPackCharDB.whatsNew
	if type(w) ~= "table" then
		w = {}
		PathPackCharDB.whatsNew = w
	end
	if type(w.seen) ~= "table" then w.seen = {} end
	return w.seen
end

local function lastSeen(reg)
	local seen = seenTable()
	return seen and parseVersion(seen[reg.name]) or nil
end

-- Marks every relevant addon's current version as seen.
local function markSeen()
	local seen = seenTable()
	if not seen then return end
	for _, reg in ipairs(sortedRegs()) do
		local cur = currentVersion(reg)
		if cur and relevance(reg) then seen[reg.name] = versionText(cur) end
	end
	state.pending = false
end

-- The newest entry at or below the current version (the "latest" one).
local function latestEntry(reg, cur)
	for _, e in ipairs(reg.entries) do
		if not cur or compareVersions(e.parsed, cur) <= 0 then return e end
	end
	return reg.entries[1]
end

-- What's new since the last seen versions: { { reg, from = "x.y.z" | nil, to = "x.y.z", entries } }.
local function collectUpdates()
	local out = {}
	for _, reg in ipairs(sortedRegs()) do
		local cur = currentVersion(reg)
		if cur and relevance(reg) then
			local seen = lastSeen(reg)
			if not seen then
				local e = latestEntry(reg, cur)
				if e then out[#out + 1] = { reg = reg, to = versionText(cur), entries = { e } } end
			elseif compareVersions(seen, cur) < 0 then
				local list = {}
				for _, e in ipairs(reg.entries) do
					if compareVersions(e.parsed, seen) > 0 and compareVersions(e.parsed, cur) <= 0 then list[#list + 1] = e end
				end
				if #list > 0 then out[#out + 1] = { reg = reg, from = versionText(seen), to = versionText(cur), entries = list } end
			end
		end
	end
	return out
end

-- /pathpack changelog: each relevant addon's latest entry, or every entry.
local function collectBrowse(all)
	local out = {}
	for _, reg in ipairs(sortedRegs()) do
		local cur = currentVersion(reg)
		if relevance(reg) and #reg.entries > 0 then
			local list
			if all then
				list = {}
				for _, e in ipairs(reg.entries) do
					if not cur or compareVersions(e.parsed, cur) <= 0 then list[#list + 1] = e end
				end
			else
				list = { latestEntry(reg, cur) }
			end
			out[#out + 1] = { reg = reg, to = cur and versionText(cur) or list[1].version, entries = list, browse = true }
		end
	end
	return out
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
-- Glyphs Expressway doesn't have (it has · — – ›), replaced with ones it does.
local GLYPHS = {
	{ "\226\134\146", "\226\128\186" }, -- → ›
	{ "\226\134\144", "\226\128\185" }, -- ← ‹
	{ "\226\136\146", "-" },            -- − minus
	{ "\195\151", "x" },                -- ×
	{ "\195\183", "/" },                -- ÷
	{ "\194\177", "+/-" },              -- ±
	{ "\226\128\166", "..." },          -- …
	{ "\226\137\165", ">=" },           -- ≥
	{ "\226\137\164", "<=" },           -- ≤
	{ "\206\163", "sum" },              -- Σ
	{ "\226\150\175", "[]" },           -- ▯
	{ "\226\151\143", "*" },            -- ●
	{ "\226\128\162", "*" },            -- •
	{ "\226\128\156", "\"" }, { "\226\128\157", "\"" }, -- “ ”
	{ "\226\128\152", "'" }, { "\226\128\153", "'" },   -- ‘ ’
}

local function clean(text)
	text = tostring(text or "")
	for _, g in ipairs(GLYPHS) do text = text:gsub(g[1], g[2]) end
	return (text:gsub("|", "||")) -- no escape sequences from changelog text
end
WhatsNew.Clean = clean

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------
local styled = { texts = {}, textures = {}, buttons = {} }
local pools = { texts = {}, dots = {}, lines = {} }
local used = { texts = 0, dots = 0, lines = 0 }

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
	local b = kit().createButton(parent, label, width, 22, opts)
	styled.buttons[#styled.buttons + 1] = b
	return b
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
	WhatsNew.Layout()
end

-- Pooled pieces of the scrolling content.
local function takeText(px, token, bold)
	used.texts = used.texts + 1
	local fs = pools.texts[used.texts]
	if not fs then
		fs = newText(window.scroll.child, px, token, bold)
		if fs.SetWordWrap then fs:SetWordWrap(true) end
		if fs.SetNonSpaceWrap then fs:SetNonSpaceWrap(true) end
		fs:SetJustifyH("LEFT")
		if fs.SetJustifyV then fs:SetJustifyV("TOP") end
		pools.texts[used.texts] = fs
	end
	fs.ppSize = px
	kit().setTextStyle(fs, token, bold and true or false)
	fs:ClearAllPoints()
	fs:Show()
	return fs
end

local function takeTex(pool, token)
	used[pool] = used[pool] + 1
	local tex = pools[pool][used[pool]]
	if not tex then
		tex = colorTex(window.scroll.child:CreateTexture(nil, "ARTWORK"), token)
		pools[pool][used[pool]] = tex
	end
	kit().setTexToken(tex, token)
	tex:ClearAllPoints()
	tex:Show()
	return tex
end

local function groupsNow()
	if showAll then return collectBrowse(true) end
	if mode == "update" and updates then return updates end
	return collectBrowse(false)
end

local function versionLabel(g)
	if g.browse then return g.to end
	if g.from then return g.from .. "  \226\128\186  " .. g.to end -- ›
	return g.to .. "  \194\183  new"                               -- ·
end

function WhatsNew.Layout()
	if not window then return end
	used.texts, used.dots, used.lines = 0, 0, 0
	local child = window.scroll.child
	local width = math.max(200, (window.scroll:GetWidth() or (W - 16)) - 12)
	local y = 4

	local function place(px, token, bold, text, indent, gap)
		y = y + (gap or 0)
		local fs = takeText(px, token, bold)
		fs:SetPoint("TOPLEFT", child, "TOPLEFT", indent, -y)
		fs:SetWidth(width - indent)
		fs:SetText(text)
		local h = math.ceil(fs:GetStringHeight() or px)
		y = y + math.max(h, px)
		return fs
	end

	local groups = groupsNow()
	if #groups == 0 then
		place(12, "text.secondary", false, "Nothing new for this character.", 0, 8)
	end
	for gi, g in ipairs(groups) do
		local top = y + (gi > 1 and 14 or 0)
		local title = place(14, "text.primary", true, clean(g.reg.title), 0, gi > 1 and 14 or 0)
		title:SetWidth(width - 150)
		local ver = takeText(11, "text.secondary", false)
		ver:SetPoint("TOPRIGHT", child, "TOPLEFT", width, -(top + 2))
		ver:SetWidth(150)
		ver:SetJustifyH("RIGHT")
		ver:SetText(versionLabel(g))
		local line = takeTex("lines", "panel.border")
		line:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(y + 4))
		line:SetSize(width, 1)
		y = y + 6
		for ei, e in ipairs(g.entries) do
			local head = "Version " .. e.version .. (type(e.date) == "string" and ("  \194\183  " .. e.date) or "")
			place(12, "accent", true, clean(head), 0, ei > 1 and 12 or 6)
			for _, item in ipairs(e.items) do
				local kind, level, text = item[1], tonumber(item[2]) or 0, clean(item[3])
				if kind == "h" then
					place(10, "text.secondary", false, text:upper(), 0, 7)
				elseif kind == "b" then
					local indent = 12 + math.max(0, level - 1) * 14
					local fs = place(11, "text.primary", false, text, indent, 3)
					local dot = takeTex("dots", level > 1 and "text.secondary" or "accent")
					dot:SetSize(3, 3)
					dot:SetPoint("TOPRIGHT", fs, "TOPLEFT", -5, -5)
				else
					place(11, "text.secondary", false, text, level * 14, 4)
				end
			end
		end
	end

	for i = used.texts + 1, #pools.texts do pools.texts[i]:Hide() end
	for i = used.dots + 1, #pools.dots do pools.dots[i]:Hide() end
	for i = used.lines + 1, #pools.lines do pools.lines[i]:Hide() end
	window.scroll:SetContentHeight(y + 10)
	window.toggle.text:SetText(showAll and "Latest only" or "All versions")
	window.head.title:SetText((mode == "update" and not showAll) and "What's New in PathPack" or "PathPack changelog")
end

local function slashText()
	return ns.shortSlashActive and "/pp changelog" or "/pathpack changelog"
end

local function createWindow()
	local k = kit()
	local f = ns.Panel:Create({ key = KEY, name = FRAME_NAME, defaultPoint = { "CENTER", "CENTER", 0, 40 }, strata = "DIALOG" })
	f:SetToplevel(true)
	f:SetSize(W, H)
	window = f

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
	head.close = CreateFrame("Button", nil, head)
	head.close:SetSize(20, 20)
	head.close:SetPoint("RIGHT", head, "RIGHT", -5, 0)
	head.close.text = newText(head.close, 13, "text.secondary")
	head.close.text:SetPoint("CENTER", head.close, "CENTER", 0, 1)
	head.close.text:SetText("x")
	head.close:SetScript("OnClick", function() f:Hide() end)
	f.head = head

	local scroll = k.createScrollArea(f)
	scroll:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -(HEADER_H + 8))
	scroll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -8, FOOTER_H + 4)
	scroll:HookScript("OnSizeChanged", function() WhatsNew.Layout() end)
	f.scroll = scroll

	f.footLine = colorTex(f:CreateTexture(nil, "BORDER"), "panel.border")
	f.footLine:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 1, FOOTER_H)
	f.footLine:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -1, FOOTER_H)
	f.footLine:SetHeight(1)
	f.gotIt = newButton(f, "Got it", 84, { textToken = "accent", tooltip = { "Got it", "Marks these versions as seen and closes the window." } })
	f.gotIt:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 9)
	f.gotIt:SetScript("OnClick", function() f:Hide() end)
	f.toggle = newButton(f, "All versions", 96, { tooltip = { "Versions", "Switch between the latest notes and every version's notes." } })
	f.toggle:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 10, 9)
	f.toggle:SetScript("OnClick", function()
		showAll = not showAll
		scroll:SetScroll(0)
		WhatsNew.Layout()
	end)
	f.foot = newText(f, 10, "text.secondary")
	f.foot:SetPoint("LEFT", f.toggle, "RIGHT", 10, 0)
	f.foot:SetPoint("RIGHT", f.gotIt, "LEFT", -10, 0)

	-- Closing it any way (Got it, Escape, x) marks the versions seen.
	f:HookScript("OnHide", function()
		markSeen()
		mode, showAll, updates = "browse", false, nil
	end)
	if UISpecialFrames then table.insert(UISpecialFrames, FRAME_NAME) end -- Escape closes it

	f:RestorePosition()
	Theme:OnChanged(restyle)
	return f
end

local function show(newMode, groups)
	if not ns.SettingsKit then return false end
	if not window then createWindow() end
	mode, updates, showAll = newMode, groups, false
	window.foot:SetText("Reopen anytime with " .. slashText())
	window:Show()
	window:Raise()
	window.scroll:SetScroll(0)
	WhatsNew.Layout()
	C_Timer.After(0, WhatsNew.Layout) -- string heights settle after the first frame
	return true
end

-- /pathpack changelog: the latest notes of every relevant addon (older versions one click away).
function WhatsNew.Open()
	state.pending = false
	show("browse", nil)
end

function WhatsNew.IsShown()
	return window ~= nil and window:IsShown()
end

---------------------------------------------------------------------------
-- After login: once loading has settled, never in combat or during an encounter
---------------------------------------------------------------------------
local function blockedBy()
	if InCombatLockdown and InCombatLockdown() then return "combat" end
	if UnitAffectingCombat and UnitAffectingCombat("player") then return "combat" end
	if encounterActive or (IsEncounterInProgress and IsEncounterInProgress()) then return "encounter" end
	return nil
end

local function check()
	state.checked = true
	local found = collectUpdates()
	if #found == 0 then
		state.pending, state.waitingFor, state.result = false, nil, "nothing new for this character"
		markSeen() -- e.g. an addon that's no longer relevant gained a version: nothing to show
		return
	end
	if not PathPack:IsFeatureEnabled(MODULE_ID, FEATURE_ID) then
		markSeen()
		state.pending, state.result = false, ("%d addon%s updated; marked seen without showing (Show What's New after updates is off)"):format(#found, #found == 1 and "" or "s")
		return
	end
	local blocked = blockedBy()
	if blocked then
		state.pending, state.waitingFor = true, blocked
		state.result = "waiting for " .. (blocked == "combat" and "combat" or "the encounter") .. " to end"
		return
	end
	if WhatsNew.IsShown() then return end
	state.pending, state.waitingFor, state.shownAuto = false, nil, true
	state.result = ("shown after login (%d addon%s)"):format(#found, #found == 1 and "" or "s")
	show("update", found)
end

local function retryLater()
	if not state.pending then return end
	C_Timer.After(RETRY, function() ns.SafeCall(check) end)
end

ns:On("PLAYER_ENTERING_WORLD", function()
	if state.checked or state.scheduled then return end
	state.scheduled = true
	C_Timer.After(SETTLE, function() ns.SafeCall(check) end)
end)
ns:On("PLAYER_REGEN_ENABLED", retryLater)
ns:On("ENCOUNTER_START", function() encounterActive = true end)
ns:On("ENCOUNTER_END", function()
	encounterActive = false
	retryLater()
end)

---------------------------------------------------------------------------
-- Status, settings page, registration
---------------------------------------------------------------------------
local function getStatus()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
	add("Popup: %s%s", state.pending and "|cffffd100pending|r, " or "", state.result)
	if #order == 0 then add("No changelogs registered.") end
	for _, reg in ipairs(sortedRegs()) do
		local cur = currentVersion(reg)
		local seen = lastSeen(reg)
		local rel, why = relevance(reg)
		local news = ""
		if rel and cur then
			if not seen then
				news = ", never seen: shows its latest entry"
			elseif compareVersions(seen, cur) < 0 then
				local n = 0
				for _, e in ipairs(reg.entries) do
					if compareVersions(e.parsed, seen) > 0 and compareVersions(e.parsed, cur) <= 0 then n = n + 1 end
				end
				news = (", |cff40ff40%d new entr%s|r"):format(n, n == 1 and "y" or "ies")
			else
				news = ", up to date"
			end
		end
		add("%s %s: last seen %s; %s (%s)%s; %d entries", reg.title, cur and versionText(cur) or "?",
			seen and versionText(seen) or "never", rel and "|cff40ff40relevant|r" or "|cff888888not shown|r", why, news, #reg.entries)
	end
	return lines
end

local function buildSettings(page, k)
	local sec = CreateFrame("Frame", nil, page)
	sec:SetHeight(18 + 22 + 8)
	sec.open = k.createButton(sec, "Open What's New", 130, 22, {
		tooltip = { "What's New", "The latest notes for your PathPack addons. Also " .. slashText() .. "." },
	})
	sec.open:SetPoint("TOPLEFT", sec, "TOPLEFT", 0, -18)
	sec.open:SetScript("OnClick", function() WhatsNew.Open() end)
	sec.note = k.newText(sec, 11, "text.secondary")
	sec.note:SetPoint("LEFT", sec.open, "RIGHT", 10, 0)
	sec.Refresh = function(self) self.note:SetText("or type " .. slashText()) end
	return sec
end

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "What's New",
	description = "After a PathPack addon updates, shows what changed, once, with only the notes that apply to this character (class packs only on their class). It waits until loading has settled and never opens in combat.",
	enabledLabel = "Show What's New after updates",
	enabledSub = "Off: new versions are marked as seen without showing",
	defaultEnabled = true,
	storage = "account",
	pageExtra = buildSettings,
	GetStatus = getStatus,
})

PathPack:RegisterChangelog(ADDON_NAME, ns.CHANGELOG or {}, { title = "PathPack" })

ns:On("PLAYER_LOGIN", function()
	ns.Panel:Describe(KEY, {
		title = "What's New",
		order = 95,
		isShown = WhatsNew.IsShown,
		setShown = function(on)
			if on then WhatsNew.Open() elseif window then window:Hide() end
		end,
	})
end)

-- Every registered (so loaded) PathPack addon, core first: { name, title, version, relevant, why }.
-- Used by the About page, with the same relevance rules as the popup.
function WhatsNew.Addons()
	local out = {}
	for _, reg in ipairs(sortedRegs()) do
		local cur = currentVersion(reg)
		local rel, why = relevance(reg)
		out[#out + 1] = { name = reg.name, title = reg.title, version = cur and versionText(cur) or nil,
			relevant = rel and true or false, why = why }
	end
	return out
end

-- Internal view for tests.
WhatsNew.Debug = {
	state = state,
	registry = registry,
	collectUpdates = collectUpdates,
	parseVersion = parseVersion,
	markSeen = markSeen,
	check = check,
	groups = function() return groupsNow() end,
}
