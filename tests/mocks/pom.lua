-- Mock WoW + PathPack environment for PathPack-Priest/Features/PrayerOfMending.lua.
-- A frame tree with protected-frame rules, AuraContainer slots that lock after initializeFrame (as
-- Plater documents on Forever), secure action buttons with per-mouse-button attributes and the
-- template's click-direction filter, mouse routing by frame level, timers, tickers and slash commands.
local T = { now = 1000, wall = 1700000000, failures = 0, passes = 0 }
_G.T = T

function T.check(cond, msg)
	if cond then T.passes = T.passes + 1 else T.failures = T.failures + 1; print("  FAIL: " .. msg) end
end

-- Secret values: any inspection errors (arithmetic, ordering, concat, index, len, tostring is allowed for prints).
local secretMT = {}
local function boom() error("SECRET VALUE INSPECTED", 2) end
for _, k in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__unm", "__concat", "__lt", "__le", "__len", "__index", "__newindex", "__call" }) do secretMT[k] = boom end
secretMT.__tostring = function() return "<secret>" end
function T.secret(label) return setmetatable({ label = nil }, secretMT) end
function issecretvalue(v) return type(v) == "table" and getmetatable(v) == secretMT end
function issecrettable(v) return issecretvalue(v) end

function wipe(t) for k in pairs(t) do t[k] = nil end return t end
unpack = unpack or table.unpack
function GetTime() return T.now end
function time() return T.wall end
UNKNOWNOBJECT = "Unknown"
RAID_CLASS_COLORS = { PRIEST = { r = 1, g = 1, b = 1 }, WARRIOR = { r = 0.78, g = 0.61, b = 0.43 }, PALADIN = { r = 0.96, g = 0.55, b = 0.73 } }
T.lockdown = false

-- Frames ------------------------------------------------------------------
local allFrames = {}
T.allFrames = allFrames
T.blocked = {}      -- protected calls refused in combat: { method, frameKind }
T.lockErrors = {}   -- calls refused because a slot is locked
T.strictLock = false -- true: descendants of a locked slot refuse SetAttribute/EnableMouse too

local function protectedTree(f)
	if f.protected then return true end
	for _, c in ipairs(f.children) do if protectedTree(c) then return true end end
	return false
end
local function lockedChain(f)
	local p = f
	while p do
		if p.locked then return true end
		p = p.parent
	end
	return false
end
local function effectivelyShown(f)
	local p = f
	while p do
		if not p.shown then return false end
		p = p.parent
	end
	return true
end
T.effectivelyShown = effectivelyShown

local PROTECTED_METHODS = { Show = true, Hide = true, SetShown = true, SetPoint = true, ClearAllPoints = true, SetAllPoints = true,
	SetSize = true, SetScale = true, SetFrameLevel = true, SetAttribute = true, EnableMouse = true, SetParent = true,
	RegisterForClicks = true, SetFrameStrata = true }
local LOCK_LAYOUT = { SetPoint = true, ClearAllPoints = true, SetAllPoints = true, SetSize = true, SetParent = true }
local LOCK_STRICT = { SetAttribute = true, EnableMouse = true }

-- Every addon call goes through guard(): combat protection first (silently refused + ADDON_ACTION_BLOCKED),
-- then the slot lock (an error, like a refused call on a locked frame).
local function guard(f, method)
	if f.native then return true end
	if T.lockdown and PROTECTED_METHODS[method] and protectedTree(f) then
		T.blocked[#T.blocked + 1] = { method = method, kind = f.kind }
		T.fireBlocked = T.fireBlocked or {}
		T.fireBlocked[#T.fireBlocked + 1] = method
		return false
	end
	if LOCK_LAYOUT[method] and f.locked then
		T.lockErrors[#T.lockErrors + 1] = method
		error("frame is locked: " .. method)
	end
	if T.strictLock and LOCK_STRICT[method] and f.parent and lockedChain(f.parent) then
		T.lockErrors[#T.lockErrors + 1] = method
		error("frame is locked (anchored to a locked slot): " .. method)
	end
	return true
end

local newObject
local function makeMethods()
	local m = {}
	function m:SetScript(k, fn) self.scripts[k] = fn end
	function m:GetScript(k) return self.scripts[k] end
	function m:HookScript(k, fn) local old = self.scripts[k]; self.scripts[k] = function(...) if old then old(...) end fn(...) end end
	function m:RegisterEvent(e) self.events[e] = true end
	function m:RegisterUnitEvent(e) self.events[e] = true end
	function m:UnregisterEvent(e) self.events[e] = nil end
	function m:UnregisterAllEvents() self.events = {} end
	function m:Show() if not guard(self, "Show") then return end local was = self.shown; self.shown = true; if not was and self.scripts.OnShow then self.scripts.OnShow(self) end end
	function m:Hide() if not guard(self, "Hide") then return end local was = self.shown; self.shown = false; if was and self.scripts.OnHide then self.scripts.OnHide(self) end end
	function m:SetShown(v) if v then self:Show() else self:Hide() end end
	function m:IsShown() return self.shown end
	function m:IsVisible() return effectivelyShown(self) end
	function m:SetText(v) self.text = v end
	function m:GetText() return self.text end
	function m:SetPoint(...) if not guard(self, "SetPoint") then return end self.points[#self.points + 1] = { ... } end
	function m:SetAllPoints(t) if not guard(self, "SetAllPoints") then return end self.points = { { "ALL", t } } end
	function m:ClearAllPoints() if not guard(self, "ClearAllPoints") then return end self.points = {} end
	function m:GetPoint(i) local p = self.points[i or 1]; if p then return p[1], p[2], p[3], p[4], p[5] end end
	function m:SetSize(w, h) if not guard(self, "SetSize") then return end self.w, self.h = w, h end
	function m:SetWidth(w) self.w = w end
	function m:SetHeight(h) self.h = h end
	function m:GetWidth() return self.w or 0 end
	function m:GetHeight() return self.h or 0 end
	function m:SetScale(s) if not guard(self, "SetScale") then return end self._scale = s end
	function m:GetScale() return self._scale end
	function m:GetEffectiveScale() return (self._scale or 1) * (self.parent and self.parent:GetEffectiveScale() or 1) end
	function m:SetFrameLevel(l) if not guard(self, "SetFrameLevel") then return end self.level = l end
	function m:GetFrameLevel() if self.level then return self.level end; return self.parent and (self.parent:GetFrameLevel() + 1) or 1 end
	function m:SetFrameStrata(s) if not guard(self, "SetFrameStrata") then return end self.strata = s end
	function m:EnableMouse(v) if not guard(self, "EnableMouse") then return end self.mouse = v and true or false end
	function m:IsMouseEnabled() return self.mouse end
	function m:SetMouseMotionEnabled(v) self.motion = v end
	function m:SetMouseClickEnabled(v) if not guard(self, "EnableMouse") then return end if not v then self.mouse = false end end
	function m:IsMouseOver() return T.mouseOver == self end
	function m:GetFrameStrata() return self.strata or "MEDIUM" end
	function m:RegisterForClicks(...) if not guard(self, "RegisterForClicks") then return end self.clicks = { ... } end
	function m:SetAttribute(k, v) if not guard(self, "SetAttribute") then return end self.attrs[k] = v end
	function m:GetAttribute(k) return self.attrs[k] end
	function m:IsProtected() return protectedTree(self), self.protected end
	function m:SetValue(v) self.value = v end
	function m:SetTextColor(r, g, b, a) self.color = { r, g, b, a } end
	function m:SetStatusBarColor(r, g, b, a) self.barColor = { r, g, b, a } end
	function m:SetDesaturated(v) self.desat = v end
	function m:SetAlpha(a) self.alpha = a end
	function m:GetFont() return self.font end
	function m:SetFont(f) self.font = f; return true end
	function m:CreateTexture() return newObject("Texture", self) end
	function m:CreateFontString() return newObject("FontString", self) end
	function m:GetStatusBarTexture() return newObject("Texture", self) end
	function m:GetParent() return self.parent end
	function m:GetName() return self.name end
	-- AuraContainer slot button wiring (client draws)
	function m:SetIcon() end
	function m:SetDurationBar() end
	function m:SetDurationCooldown() end
	function m:SetApplicationCount() end
	return m
end
local methods = makeMethods()

newObject = function(kind, parent, template, name)
	local o = { kind = kind, shown = true, scripts = {}, events = {}, text = nil, points = {}, _scale = 1, children = {},
		attrs = {}, parent = parent, template = template, name = name, mouse = (kind == "Button"), id = #allFrames + 1 }
	if template and template:find("Secure") then o.protected = true end
	if parent then parent.children[#parent.children + 1] = o end
	allFrames[#allFrames + 1] = o
	return setmetatable(o, { __index = function(t, k)
		if methods[k] then return methods[k] end
		if type(k) == "string" and k:match("^%u") then return function() end end -- unknown widget method: no-op
		return nil -- fields (ppClick, level...) are nil until set
	end })
end

-- AuraContainer --------------------------------------------------------------
T.containers = {}
local function newContainer(parent, template)
	local c = newObject("AuraContainer", parent, template)
	c.mouse = true -- pessimistic: assume the container template takes the mouse unless told not to
	c.enabled = false
	c.slots = {}
	function c:SetUnit(u) self.unit = u; T.refreshSlots() end
	function c:SetEnabled(v) self.enabled = v; T.refreshSlots() end
	function c:SetAuraSlotCandidateFilters(key, f) self.filters = f end
	function c:UpdateAllAuras()
		T.updateAllCalls = (T.updateAllCalls or 0) + 1
		if T.updateAllFails then error("UpdateAllAuras: not allowed") end
		if T.updateAllBlocks and T.lockdown then
			T.fireBlocked = T.fireBlocked or {}
			T.fireBlocked[#T.fireBlocked + 1] = "AuraContainer:UpdateAllAuras()"
			return
		end
		T.refreshSlots()
	end
	function c:AddAuraSlot(key, filter, opts)
		self.filters = opts.candidateFilters
		if T.lazySlots then
			self.pendingInit = opts.initializeFrame
			return nil
		end
		local b = newObject("Button", self, "CustomAuraButtonTemplate")
		b.shown = false
		b.isSlot = true
		self.slots[#self.slots + 1] = b
		opts.initializeFrame(b)
		b.locked = true -- "a slot frame is locked as soon as its initializeFrame returns"
		T.refreshSlots() -- the client fills the new slot at once
		return b
	end
	T.containers[#T.containers + 1] = c
	return c
end

function CreateFrame(kind, name, parent, template)
	if T.lockdown and template and template:find("Secure") then
		T.blocked[#T.blocked + 1] = { method = "CreateFrame", kind = kind }
		T.fireBlocked = T.fireBlocked or {}
		T.fireBlocked[#T.fireBlocked + 1] = "CreateFrame"
	end
	if parent and parent.locked and T.lockChildren then error("can't parent to a locked slot") end
	if kind == "AuraContainer" then return newContainer(parent, template) end
	local f = newObject(kind or "Frame", parent, template, name)
	if name then _G[name] = f end
	return f
end
UIParent = newObject("Frame", nil, nil, "UIParent")

-- The client (native, never blocked): shows the slot of every enabled, shown container whose unit
-- holds the aura (T.holder), hides the others. Lazy mode creates the slot button on first show.
T.holder = nil
function T.refreshSlots()
	for _, c in ipairs(T.containers) do
		local has = c.enabled and c.unit ~= nil and T.holder ~= nil and UnitIsUnit(c.unit, T.holder)
		if has and c.pendingInit and #c.slots == 0 then
			local b = newObject("Button", c, "CustomAuraButtonTemplate")
			b.shown = false
			b.isSlot = true
			c.slots[1] = b
			c.pendingInit(b)
			b.locked = true
		end
		for _, b in ipairs(c.slots) do b.shown = has and true or false end
	end
end
function T.setHolder(unit) T.holder = unit; T.refreshSlots() end

-- Click routing: the topmost effectively shown, mouse-enabled frame among the tracker, the fallback and
-- everything under the overlay host (they all cover the tracker's rectangle).
local function underHost(f)
	local p = f
	while p do
		if p.name == "PathPackPriestPoMOverlay" then return true end
		p = p.parent
	end
	return false
end
function T.topFrame()
	local best, bestLevel
	for _, f in ipairs(allFrames) do
		local candidate = (f == T.panelFrame) or (f.name == "PathPackPriestPoMClick") or underHost(f)
		if candidate and f.mouse and effectivelyShown(f) then
			local level = f:GetFrameLevel()
			if not best or level > bestLevel or (level == bestLevel and f.id > best.id) then best, bestLevel = f, level end
		end
	end
	return best
end
T.casts = {}
T.keyDown = true -- the CVar ActionButtonUseKeyDown (on by default)
local BUTTON_N = { LeftButton = 1, RightButton = 2, MiddleButton = 3 }
local function registered(f, button, dir)
	for _, r in ipairs(f.clicks or {}) do
		if r == "Any" .. dir or r == button .. dir then return true end
	end
	return false
end
-- A mouse click (press + release) on whatever is on top: what the secure template would do.
-- The template acts on the press when ActionButtonUseKeyDown is on and the button's useOnKeyDown
-- attribute isn't false, else on the release; either way only if that direction is registered.
-- Spell: type<n> / spell<n> (n: 1 left, 2 right, 3 middle) before the plain type / spell.
function T.click(button)
	button = button or "LeftButton"
	local f = T.topFrame()
	if not f then return nil end
	local function fireScript(name, ...) if f.scripts[name] then f.scripts[name](f, ...) end end
	fireScript("OnMouseDown", button)
	local dir = (T.keyDown and f.attrs.useOnKeyDown ~= false) and "Down" or "Up"
	fireScript("OnMouseUp", button)
	if not (f.protected and registered(f, button, dir)) then return f, nil end
	local n = BUTTON_N[button]
	local kind = f.attrs["type" .. n] or f.attrs.type
	if kind ~= "spell" then return f, nil end
	fireScript("PreClick", button, dir == "Down")
	local cast = { spell = f.attrs["spell" .. n] or f.attrs.spell, unit = f.attrs.unit, frame = f, button = button }
	T.casts[#T.casts + 1] = cast
	fireScript("PostClick", button, dir == "Down")
	return f, cast
end

-- Tooltip ----------------------------------------------------------------------
GameTooltip = newObject("GameTooltip")
GameTooltip.lines = {}
function GameTooltip:SetOwner(o) self.owner = o; self.lines = {} end
function GameTooltip:IsOwned(o) return self.owner == o and self.shown end
function GameTooltip:SetText(t) if issecretvalue(t) then error("secret into GameTooltip:SetText") end self.lines = { t } end
function GameTooltip:AddLine(t) if issecretvalue(t) then error("secret into GameTooltip:AddLine") end self.lines[#self.lines + 1] = t end
function GameTooltip:NumLines() return #self.lines end
function GameTooltip:Show() self.shown = true end
function GameTooltip:Hide() self.shown = false; self.owner = nil end
setmetatable(_G, { __index = function(_, k)
	local n = type(k) == "string" and tonumber(k:match("^GameTooltipTextLeft(%d+)$"))
	if n then
		return { SetText = function(_, v) GameTooltip.lines[n] = v end }
	end
end })

function T.fire(event, ...)
	for _, f in ipairs(allFrames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end
-- Blocked calls fire ADDON_ACTION_BLOCKED (after the call, like the client).
function T.flushBlocked()
	local list = T.fireBlocked or {}
	T.fireBlocked = {}
	for _, m in ipairs(list) do T.fire("ADDON_ACTION_BLOCKED", "PathPack-Priest", m) end
end

-- Timers --------------------------------------------------------------------
local timers = {}
C_Timer = { After = function(d, fn) timers[#timers + 1] = { at = T.now + d, fn = fn } end }
T.tickers = {}
function C_Timer.NewTicker(d, fn)
	local tk = { cancelled = false }
	function tk:Cancel() self.cancelled = true end
	local function again()
		if tk.cancelled then return end
		fn(tk)
		if not tk.cancelled then C_Timer.After(d, again) end
	end
	C_Timer.After(d, again)
	T.tickers[#T.tickers + 1] = tk
	return tk
end
function T.liveTickers() local n = 0; for _, tk in ipairs(T.tickers) do if not tk.cancelled then n = n + 1 end end return n end

-- Slash commands as the core registers them; the chat box's cache of typed commands.
SlashCmdList = {}
hash_SlashCmdList = {}
T.coreSlash = {}
SlashCmdList.PATHPACK = function(msg) T.coreSlash[#T.coreSlash + 1] = msg end
SlashCmdList.PATHPACK_SHORT = SlashCmdList.PATHPACK
hash_SlashCmdList["/PP"] = SlashCmdList.PATHPACK
-- Typing "/pp <msg>": the cached handler if there is one, like ChatEdit_ParseText.
function T.slash(msg) return (hash_SlashCmdList["/PP"] or SlashCmdList.PATHPACK_SHORT)(msg) end

-- Mouse focus
function GetMouseFoci() local f = T.topFrame(); return { f } end
function T.advance(dt, step)
	step = step or 0.05
	local target = T.now + dt
	while T.now < target - 1e-9 do
		T.now = math.min(target, T.now + step)
		T.wall = T.wall + step
		local due = {}
		for i = #timers, 1, -1 do if timers[i].at <= T.now then table.insert(due, 1, table.remove(timers, i)) end end
		for _, t in ipairs(due) do t.fn() end
		for _, f in ipairs(allFrames) do if f.shown and f.scripts.OnUpdate then f.scripts.OnUpdate(f, step) end end
	end
	T.flushBlocked()
end

-- Units, group, combat ------------------------------------------------------
T.units = { player = { name = "Pathy", class = "PRIEST" } }
T.inRaid = false
function UnitName(u) local d = T.units[u]; if not d then return nil end; return d.name end
function UnitClass(u) local d = T.units[u]; if not d then return nil end; return "Class", d.class end
function UnitExists(u) return T.units[u] ~= nil end
function UnitIsUnit(a, b)
	if a == b then return true end
	local da, db = T.units[a], T.units[b]
	return da ~= nil and da == db
end
function IsInRaid() return T.inRaid end
function GetNumGroupMembers() local n = 0; for k in pairs(T.units) do if k:match("^raid") then n = n + 1 end end; return n end
function GetNumSubgroupMembers() local n = 0; for k in pairs(T.units) do if k:match("^party") then n = n + 1 end end; return n end
function InCombatLockdown() return T.lockdown end
AuraContainerSortMethod = { Default = 0 }
AuraContainerSortDirection = { Normal = 0 }

-- Spells --------------------------------------------------------------------
T.spells = { [33076] = "Prayer of Mending", [41635] = "Prayer of Mending", [588] = "Inner Fire" }
for _, id in ipairs({ 139, 6074, 6075, 6076, 6077, 6078, 10927, 10928, 10929, 25315 }) do T.spells[id] = "Renew" end
for _, id in ipairs({ 2061, 9472, 9473, 9474, 10915, 10916, 10917 }) do T.spells[id] = "Flash Heal" end
for _, id in ipairs({ 2050, 2052, 2053 }) do T.spells[id] = "Lesser Heal" end
for _, id in ipairs({ 17, 592, 600 }) do T.spells[id] = "Power Word: Shield" end
T.known = {}
C_Spell = {
	GetSpellName = function(id) return T.spells[id] end,
	GetSpellTexture = function(id) if T.spells[id] then return 135944 end end,
	GetSpellInfo = function(name) for id, n in pairs(T.spells) do if n == name and T.known[id] then return { spellID = id, name = n } end end end,
}
function IsPlayerSpell(id) if T.secretKnown then return T.secret() end return T.known[id] == true end

-- Auras
T.auras = {}
T.auraBlocked = false
C_UnitAuras = {
	GetAuraDataByIndex = function(unit, index, filter)
		if T.auraBlocked then error("Auras cannot be accessed when secret while tainted") end
		local list = {}
		for _, a in ipairs(T.auras[unit] or {}) do
			if not (filter and filter:find("PLAYER") and a.sourceUnit ~= "player") then list[#list + 1] = a end
		end
		return list[index]
	end,
}

-- PathPack core mock -------------------------------------------------------------
local features, options = {}, {}
local panelState = {}
local panelListeners = {}
T.options = options
T.panelState = panelState
local PathPack = { API_VERSION = 2, VERSION = "0.7.0" }
_G.PathPack = PathPack
function PathPack.IsSecret(v) return issecretvalue(v) end
function PathPack:Print(msg) print("  [print] " .. tostring(msg)) end
T.debug = {}
function PathPack:Debug(msg) T.debug[#T.debug + 1] = msg; if T.verbose then print("  [debug] " .. msg) end end
function PathPack.SafeRegisterEvent(f, e, u) if u then f:RegisterUnitEvent(e, u) else f:RegisterEvent(e) end return true end
function PathPack.Protect(fn) return fn end
function PathPack:RegisterFeature(mod, def) features[def.id] = def; T.feature = def end
function PathPack:GetFeatureOption(m, f, key)
	local def = features[f]
	for _, o in ipairs(def and def.options or {}) do
		if o.key == key then
			if o.get then return o.get() end
			if options[key] == nil then return o.default end
			return options[key]
		end
	end
	return options[key]
end
function PathPack:SetFeatureOption(m, f, key, value)
	local def = features[f]
	for _, o in ipairs(def and def.options or {}) do
		if o.key == key then
			if o.set then o.set(value) else options[key] = value end
			if o.OnChange then o.OnChange(value) end
			return true
		end
	end
	options[key] = value
	return true
end
PathPack.Theme = {
	Get = function(_, token)
		if token == "font.primary" then return "Fonts\\Expressway.ttf", 12, "" end
		return 0.5, 0.5, 0.5, 1
	end,
	ApplyFont = function(_, fs) fs.font = "Expressway"; return true end,
	OnChanged = function() end,
}
local Panel = {}
PathPack.Panel = Panel
function Panel:Create(opts)
	local f = CreateFrame("Frame", opts.name, UIParent)
	f.shown = false
	f.mouse = true
	f.panelKey = opts.key
	function f:ApplyTheme() end
	function f:RestorePosition() self:ClearAllPoints(); self:SetPoint("CENTER", UIParent, "CENTER", 0, -170) end
	function f:SavePosition() end
	function f:TooltipsEnabled() return true end
	T.panelFrame = f
	return f
end
function Panel:IsLocked(key) return panelState[key] == true end
function Panel:SetLocked(key, v) panelState[key] = v and true or nil; for _, fn in ipairs(panelListeners) do fn() end end
function Panel:OnChanged(fn) panelListeners[#panelListeners + 1] = fn end
function Panel:Describe() end
function Panel:ResetPosition() end

function T.enable() T.feature.OnEnable(T.feature) end
function T.disable() T.feature.OnDisable(T.feature) end
function T.hasEvent(e) for _, f in ipairs(allFrames) do if f.events[e] then return true end end return false end
