-- Mock WoW + PathPack environment for the secret-guard scenarios (Gear stats, Soulstone Watch): frames,
-- timers, units, auras and a PathPack core stub. Loaded by tools/run.js before the scenario.
local T = { now = 1000, wall = 1700000000, failures = 0, passes = 0 }
_G.T = T

function T.check(cond, msg)
	if cond then T.passes = T.passes + 1 else T.failures = T.failures + 1; print("  FAIL: " .. msg) end
end

-- Secret values: any inspection errors (arithmetic, ordering, concat, index, len, tostring).
local secretMT = {}
local function boom() error("SECRET VALUE INSPECTED", 2) end
for _, k in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__unm", "__concat", "__lt", "__le", "__len", "__index", "__newindex", "__call" }) do secretMT[k] = boom end
secretMT.__tostring = function() return "<secret>" end
function T.secret(label) return setmetatable({ }, secretMT) end
function issecretvalue(v) return type(v) == "table" and getmetatable(v) == secretMT end
function issecrettable(v) return issecretvalue(v) end

function wipe(t) for k in pairs(t) do t[k] = nil end return t end
unpack = unpack or table.unpack
function GetTime() return T.now end
function time() return T.wall end
UIParent = nil
UNKNOWNOBJECT = "Unknown"
RAID_CLASS_COLORS = { PRIEST = { r = 1, g = 1, b = 1 }, WARRIOR = { r = 0.78, g = 0.61, b = 0.43 }, PALADIN = { r = 0.96, g = 0.55, b = 0.73 } }

-- Frames ------------------------------------------------------------------
local allFrames = {}
local function newObject(kind)
	local o = { kind = kind, shown = (kind ~= "Frame"), scripts = {}, events = {}, text = nil, points = {}, scale = 1 }
	local methods = {}
	function methods:SetScript(k, fn) self.scripts[k] = fn end
	function methods:GetScript(k) return self.scripts[k] end
	function methods:HookScript(k, fn) local old = self.scripts[k]; self.scripts[k] = function(...) if old then old(...) end fn(...) end end
	function methods:RegisterEvent(e) self.events[e] = true end
	function methods:RegisterUnitEvent(e) self.events[e] = true end
	function methods:UnregisterEvent(e) self.events[e] = nil end
	function methods:UnregisterAllEvents() self.events = {} end
	function methods:Show() local was = self.shown; self.shown = true; if not was and self.scripts.OnShow then self.scripts.OnShow(self) end end
	function methods:Hide() local was = self.shown; self.shown = false; if was and self.scripts.OnHide then self.scripts.OnHide(self) end end
	function methods:SetShown(v) if v then self:Show() else self:Hide() end end
	function methods:IsShown() return self.shown end
	function methods:IsVisible() return self.shown end
	function methods:SetText(v) self.text = v end
	function methods:GetText() return self.text end
	function methods:SetPoint(...) self.points[#self.points + 1] = { ... } end
	function methods:ClearAllPoints() self.points = {} end
	function methods:GetPoint(i) local p = self.points[i or 1]; if p then return p[1], p[2], p[3], p[4], p[5] end end
	function methods:SetScale(s) self.scale = s end
	function methods:GetScale() return self.scale end
	function methods:SetValue(v) self.value = v end
	function methods:SetTextColor(r, g, b, a) self.color = { r, g, b, a } end
	function methods:SetStatusBarColor(r, g, b, a) self.barColor = { r, g, b, a } end
	function methods:SetDesaturated(v) self.desat = v end
	function methods:SetAlpha(a) self.alpha = a end
	function methods:GetFont() return self.font end
	function methods:SetFont(f) self.font = f; return true end
	function methods:CreateTexture() return newObject("Texture") end
	function methods:CreateFontString() return newObject("FontString") end
	function methods:GetStatusBarTexture() return newObject("Texture") end
	function methods:GetFrameLevel() return 1 end
	return setmetatable(o, { __index = function(t, k) return methods[k] or function() end end })
end
function CreateFrame(kind) local f = newObject(kind or "Frame"); f.shown = true; allFrames[#allFrames + 1] = f; return f end
GameTooltip = newObject("GameTooltip"); function GameTooltip:IsOwned() return false end

function T.fire(event, ...)
	for _, f in ipairs(allFrames) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end

-- Timers --------------------------------------------------------------------
local timers = {}
C_Timer = { After = function(d, fn) timers[#timers + 1] = { at = T.now + d, fn = fn } end }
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
end

-- Units, group, combat ------------------------------------------------------
T.units = { player = { name = "Pathy", class = "PRIEST" } }
T.inRaid = false
T.lockdown = false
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

-- Spells --------------------------------------------------------------------
T.spells = { [33076] = "Prayer of Mending", [41635] = "Prayer of Mending", [2050] = "Lesser Heal" }
T.known = {}
C_Spell = {
	GetSpellName = function(id) return T.spells[id] end,
	GetSpellTexture = function(id) if T.spells[id] then return 135944 end end,
	GetSpellInfo = function(name) for id, n in pairs(T.spells) do if n == name and T.known[id] then return { spellID = id, name = n } end end end,
}
function IsPlayerSpell(id) return T.known[id] == true end

-- Auras: T.auras[unit] = { aura tables }; T.auraBlocked -> API errors like Forever in combat.
T.auras = {}
T.auraCalls = 0
T.auraBlocked = false
C_UnitAuras = {
	GetAuraDataByIndex = function(unit, index, filter)
		T.auraCalls = T.auraCalls + 1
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
local PathPack = { API_VERSION = 2, VERSION = "0.6.0" }
_G.PathPack = PathPack
function PathPack.IsSecret(v) return issecretvalue(v) end
function PathPack:Print(msg) print("  [print] " .. tostring(msg)) end
T.debug = {}
function PathPack:Debug(msg) T.debug[#T.debug + 1] = msg; if T.verbose then print("  [debug] " .. msg) end end
function PathPack.SafeRegisterEvent(f, e, u) if u then f:RegisterUnitEvent(e, u) else f:RegisterEvent(e) end return true end
function PathPack.Protect(fn) return fn end
function PathPack:RegisterModule() end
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
	local f = CreateFrame("Frame")
	f.shown = false
	f.panelKey = opts.key
	function f:ApplyTheme() end
	function f:RestorePosition() self:ClearAllPoints(); self:SetPoint("CENTER", nil, "CENTER", 0, -170) end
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
function T.resetFrames() for i = #allFrames, 1, -1 do allFrames[i] = nil end; timers = {} end
function T.hasEvent(e) for _, f in ipairs(allFrames) do if f.events[e] then return true end end return false end
function C_Timer.NewTicker(d, fn)
	local t = { cancelled = false }
	local function sched() C_Timer.After(d, function() if not t.cancelled then fn(); sched() end end) end
	sched()
	function t:Cancel() self.cancelled = true end
	return t
end
