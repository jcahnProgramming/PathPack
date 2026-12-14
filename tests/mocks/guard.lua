-- Mock client for the self-damage guards (Dark Sacrifice Guard, Shadow Word: Death Guard): extends
-- mocks/generic.lua with action buttons (Blizzard bars and LibActionButton registries), a client
-- that evaluates StatusBars, health as secrets that carry a hidden value only the "client" reads,
-- spell tooltips, a spellbook and the C_CurveUtil / UnitHealthPercent curve API.
-- Loaded by tools/run.js before the scenario.
dofile(REPO .. "/tests/mocks/generic.lua")
local T = _G.T

UIParent = CreateFrame("Frame")
Enum = Enum or {}
Enum.LuaCurveType = { Linear = 0, Step = 1 }

-- Secrets with a hidden value: addon code can't inspect them (generic's metatable errors), the
-- mocked client can.
local hidden = setmetatable({}, { __mode = "k" })
function T.secretValue(v) local s = T.secret(); hidden[s] = v; return s end
function T.reveal(v) if issecretvalue(v) then return hidden[v] end return v end

-- Health ---------------------------------------------------------------------
T.hp, T.maxHp = 1000, 1000
T.hpSecret, T.maxSecret = true, true
function UnitHealth(u) if T.hpSecret then return T.secretValue(T.hp) end return T.hp end
function UnitHealthMax(u) if T.maxSecret then return T.secretValue(T.maxHp) end return T.maxHp end
T.curveApi = true
local function curveEval(curve, x)
	local y = nil
	for _, p in ipairs(curve.points) do if x >= p[1] then y = p[2] end end
	return y or curve.points[1][2]
end
function T.installCurveApi()
	C_CurveUtil = {
		CreateCurve = function()
			local c = { points = {} }
			function c:SetType(t) self.type = t end
			function c:AddPoint(x, y) self.points[#self.points + 1] = { x, y }; table.sort(self.points, function(a, b) return a[1] < b[1] end) end
			function c:Evaluate(x) return curveEval(self, x) end
			return c
		end,
	}
	UnitHealthPercent = function(unit, usePredicted, curve)
		local frac = T.hp / T.maxHp
		if curve then return T.secretValue(curveEval(curve, frac)) end
		return T.secretValue(frac)
	end
end
function T.removeCurveApi() C_CurveUtil = nil; UnitHealthPercent = nil end
T.installCurveApi()

-- Spells: names, tooltips, subtext, known, spellbook -----------------------------
T.desc = {}
T.subtext = {}
T.descCalls = 0
T.spellbook = {} -- { { spellID, name } } extra entries the spellbook scan sees
C_Spell.GetSpellDescription = function(id) T.descCalls = T.descCalls + 1; return T.desc[id] end
C_Spell.GetSpellSubtext = function(id) return T.subtext[id] end
C_Spell.DoesSpellExist = function(id) return T.spells[id] ~= nil end
C_SpellBook = {
	GetNumSpellBookSkillLines = function() return 1 end,
	GetSpellBookSkillLineInfo = function() return { itemIndexOffset = 0, numSpellBookItems = #T.spellbook } end,
	GetSpellBookItemInfo = function(slot) local e = T.spellbook[slot]; if e then return { spellID = e[1], name = e[2] } end end,
}

-- Action bars ------------------------------------------------------------------
T.actions = {} -- [slot] = { "spell", id } | { "macro", macroIndex, "spell"? }
T.macroSpell = {}
function HasAction(slot) return T.actions[slot] ~= nil end
function GetActionInfo(slot) local a = T.actions[slot]; if a then return a[1], a[2], a[3] end end
function GetMacroSpell(i) return T.macroSpell[i] end
function hooksecurefunc(a, b, c)
	if type(a) == "table" then
		local old = a[b]
		a[b] = function(...) local r = old(...); c(...); return r end
	end
end

local function newTexture(owner)
	local t = CreateFrame("Texture")
	t.owner = owner
	function t:SetTexture(v) self.tex = v end
	function t:GetTexture() return self.tex end
	function t:GetTexCoord() return 0.08, 0.92, 0.08, 0.92 end
	function t:SetDrawLayer(l, s) self.layer, self.sublevel = l, s end
	function t:GetDrawLayer() return self.layer or "BACKGROUND", self.sublevel or 0 end
	return t
end

local function newButton(name)
	local b = CreateFrame("CheckButton")
	b.name = name
	b.textures = {}
	function b:GetName() return self.name end
	function b:CreateTexture()
		local t = newTexture(self)
		self.textures[#self.textures + 1] = t
		return t
	end
	b.icon = newTexture(b)
	b.icon:SetTexture(136000)
	b.icon:SetDrawLayer("BACKGROUND", 0)
	return b
end

-- Blizzard button: ActionButton<i> holding action slot i.
function T.blizzardButton(i, prefix)
	local name = (prefix or "ActionButton") .. i
	local b = newButton(name)
	b.action = i
	function b:Update() end
	_G[name] = b
	return b
end

-- LibActionButton libraries: T.labButton(major, name, spellID) adds a button to that library.
T.libs = {}
function LibStub(major, silent) return T.libs[major] end
function T.lab(major)
	local lib = T.libs[major]
	if lib then return lib end
	lib = { buttonRegistry = {}, callbacks = {} }
	function lib.RegisterCallback(owner, event, fn) lib.callbacks[event] = lib.callbacks[event] or {}; lib.callbacks[event][owner] = fn end
	function lib.UnregisterCallback(owner, event) if lib.callbacks[event] then lib.callbacks[event][owner] = nil end end
	function lib.fire(event) for _, fn in pairs(lib.callbacks[event] or {}) do fn() end end
	function lib.listenerCount(event) local n = 0; for _ in pairs(lib.callbacks[event] or {}) do n = n + 1 end; return n end
	T.libs[major] = lib
	return lib
end
function T.labButton(major, name, spellID)
	local lib = T.lab(major)
	local b = newButton(name)
	b.spellID = spellID
	function b:GetSpellId() return self.spellID end
	lib.buttonRegistry[b] = true
	return b
end

-- StatusBars are frames with min/max; the "client" evaluates them -----------------
local origCreateFrame = CreateFrame
function CreateFrame(kind, ...)
	local f = origCreateFrame(kind, ...)
	if kind == "StatusBar" then
		f.fillTex = newTexture(f)
		f.fillTex.bar = f
		function f:SetMinMaxValues(a, b) self.min, self.max = a, b end
		function f:GetStatusBarTexture() return self.fillTex end
	end
	return f
end

-- What the player sees: is the gray copy on this button covering the icon? The gray texture is
-- anchored from the bar's fill to the icon's right edge, so it covers the icon unless the fill is
-- full. The client reads the secret value; nothing here goes through addon code.
function T.isGray(button)
	for _, t in ipairs(button.textures or {}) do
		local p = t.points[1]
		local fill = p and p[2]
		if t.desat and t.shown and fill and fill.bar then
			local bar = fill.bar
			if bar.shown then
				local v = T.reveal(bar.value)
				local frac = (v - bar.min) / (bar.max - bar.min)
				if frac < 1 then return true end
			end
		end
	end
	return false
end

-- Overlay bars currently fed a secret (proof the addon passed health through untouched).
function T.barValueIsSecret(button)
	for _, t in ipairs(button.textures or {}) do
		local fill = t.points[1] and t.points[1][2]
		if t.shown and fill and fill.bar and fill.bar.shown then return issecretvalue(fill.bar.value) end
	end
	return nil
end

-- Sets health and fires the health events the client would.
function T.setHealth(hp, maxHp)
	T.hp = hp
	if maxHp then T.maxHp = maxHp; T.fire("UNIT_MAXHEALTH", "player") end
	T.fire("UNIT_HEALTH", "player")
end
