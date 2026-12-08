-- PathPack - Gear: the preset registry (per class: specs, each with play-style presets).
--
-- Weight files (Data/Weights/<Class>.lua) register one class each:
--   ns.Presets.RegisterClass("PRIEST", {
--     source = "placeholder" | "generic" | "researched",  -- default for its presets
--     specs = {
--       { name = "Holy", role = "healer", presets = {
--           { name = "Raid – Renew",
--             weights = { spellHealing = 1.0, ... },  -- internal stat -> value per item point
--             caps = {                                 -- optional (Core/Engine.lua)
--               hit = { cap = 16, unit = "pct", overCapFactor = 0, label = "hit cap vs bosses" },
--             },
--             breakpoints = {                          -- optional
--               { stat = "defense", at = 440, unit = "skill", bonusBelow = 0.5, label = "..." },
--             },
--             pressure = { resource = "mana", level = 0.5,   -- optional, 0..1
--                          stats = { spirit = 0.5, mp5 = 0.5, intellect = 0.25 } },  -- weight x (1 + level x scale)
--             mainStat = "spellHealing" | { ... },     -- optional; default: the highest weight(s)
--             flavor = "spell" | "melee" | "ranged",   -- optional; which hit/crit/haste the preset
--                                                      -- measures (default from the role)
--             notes = "",
--             source = nil },                          -- overrides the class default
--           ... } },
--       ... },
--   })
-- Cap units: "pct" (hit/crit/haste %, expertise as GetExpertise reports it), "skill" (defense
-- skill) or "points" (the item's own units). Every cap and breakpoint is `assumed` (shown as
-- ASSUMED in the dumps) unless the preset is "researched" or it sets assumed = false.
-- Order matters: the first preset of the first spec is the class default. Registering a class
-- again replaces it (class files load after Generic.lua, so they override the generic set).
--
-- A preset's id is "<spec> · <name>" ("Holy · Raid – Renew"); that's what's saved per character.
-- Spec auto-detect from talents arrives in 0.4.0; until then the player picks with
-- /ppgear preset <name> or the settings page.
local _, ns = ...

local Presets = {}
ns.Presets = Presets

local classes = {} -- [classFile] = def

local SOURCES = { placeholder = true, generic = true, researched = true }

function Presets.RegisterClass(classFile, def)
	assert(type(classFile) == "string" and type(def) == "table" and type(def.specs) == "table",
		"Presets.RegisterClass(classFile, { specs = {...} })")
	local list = {}
	for _, spec in ipairs(def.specs) do
		assert(type(spec.name) == "string" and type(spec.presets) == "table", "spec needs name and presets")
		for _, preset in ipairs(spec.presets) do
			assert(type(preset.name) == "string" and type(preset.weights) == "table", "preset needs name and weights")
			preset.spec = spec.name
			preset.role = preset.role or spec.role
			preset.class = classFile
			preset.id = spec.name .. " · " .. preset.name
			preset.source = preset.source or def.source or "placeholder"
			if not SOURCES[preset.source] then preset.source = "placeholder" end
			Presets.Normalize(preset)
			list[#list + 1] = preset
		end
	end
	def.list = list
	classes[classFile] = def
end

local UNITS = { pct = true, skill = true, points = true }

-- Fills defaults for caps, breakpoints and pressure and drops malformed entries (logged once).
function Presets.Normalize(preset)
	local assumedDefault = preset.source ~= "researched"
	local function bad(what)
		ns.LogOnce("badPreset:" .. preset.id .. what, ("preset %s: %s ignored"):format(preset.id, what))
	end
	local caps = {}
	for stat, c in pairs(preset.caps or {}) do
		if type(c) == "table" and type(c.cap) == "number" then
			c.unit = UNITS[c.unit] and c.unit or "pct"
			c.overCapFactor = math.max(0, math.min(1, tonumber(c.overCapFactor) or 0))
			c.label = c.label or (ns.StatKeys.Label(stat):lower() .. " cap")
			if c.assumed == nil then c.assumed = assumedDefault end
			caps[stat] = c
		else
			bad("cap for " .. tostring(stat) .. " (needs cap = <number>)")
		end
	end
	preset.caps = caps
	local bps = {}
	for i, bp in ipairs(preset.breakpoints or {}) do
		if type(bp) == "table" and type(bp.stat) == "string" and type(bp.at) == "number" and type(bp.bonusBelow) == "number" then
			if bp.unit ~= nil and not UNITS[bp.unit] then bp.unit = nil end
			if bp.assumed == nil then bp.assumed = assumedDefault end
			bps[#bps + 1] = bp
		else
			bad("breakpoint " .. i .. " (needs stat, at, bonusBelow)")
		end
	end
	preset.breakpoints = bps
	if preset.pressure ~= nil then
		local p = preset.pressure
		if type(p) == "table" then
			p.resource = p.resource or "mana"
			p.level = math.max(0, math.min(1, tonumber(p.level) or 0))
		else
			bad("pressure (needs a table)")
			preset.pressure = nil
		end
	end
	preset.notes = preset.notes or ""
end

-- Presets.ForClass(classFile) -> ordered array of presets (may be empty).
function Presets.ForClass(classFile)
	local def = classes[classFile or ns.PlayerClass()]
	return def and def.list or {}
end

function Presets.Get(classFile, id)
	for _, preset in ipairs(Presets.ForClass(classFile)) do
		if preset.id == id then return preset end
	end
end

-- Presets.Current() -> the player's preset (saved choice, else the class's first), or nil.
function Presets.Current()
	local classFile = ns.PlayerClass()
	local list = Presets.ForClass(classFile)
	if #list == 0 then return nil end
	local charDB = ns:GetCharDB()
	local saved = charDB and charDB.preset
	if type(saved) == "table" and saved.class == classFile and saved.id then
		local preset = Presets.Get(classFile, saved.id)
		if preset then return preset end
		ns.LogOnce("missingPreset:" .. tostring(saved.id), ("saved preset %q no longer exists for %s; using %q"):format(
			tostring(saved.id), classFile, list[1].id))
	end
	return list[1]
end

function Presets.Set(preset)
	local charDB = ns:GetCharDB()
	if not (charDB and preset) then return false end
	charDB.preset = { class = preset.class, id = preset.id }
	ns.Log(("preset set to %s (%s weights)"):format(preset.id, preset.source))
	ns:NotifyChanged("preset")
	return true
end

-- Lowercase, en/em dashes -> "-", "·" -> " ", spaces collapsed: so "raid - renew" finds
-- "Raid – Renew" when typed in chat.
local function normalize(s)
	s = tostring(s or ""):lower()
	s = s:gsub("\226\128\147", "-"):gsub("\226\128\148", "-"):gsub("\194\183", " ")
	s = s:gsub("%s*%-%s*", " - "):gsub("%s+", " ")
	return strtrim(s)
end

-- Presets.Find(query) -> preset | nil, matches. Exact id, then exact name, then a unique
-- substring of the id; `matches` lists the candidates when the query is ambiguous.
function Presets.Find(query)
	local q = normalize(query)
	if q == "" then return nil, {} end
	local list = Presets.ForClass()
	for _, p in ipairs(list) do
		if normalize(p.id) == q then return p, { p } end
	end
	local byName = {}
	for _, p in ipairs(list) do
		if normalize(p.name) == q then byName[#byName + 1] = p end
	end
	if #byName == 1 then return byName[1], byName end
	local partial = {}
	for _, p in ipairs(list) do
		if normalize(p.id):find(q, 1, true) then partial[#partial + 1] = p end
	end
	if #partial == 1 then return partial[1], partial end
	return nil, (#byName > 1) and byName or partial
end

-- Weight helper for data files: a copy of `base` with `overrides` applied.
function Presets.Merge(base, overrides)
	local t = {}
	for k, v in pairs(base) do t[k] = v end
	for k, v in pairs(overrides or {}) do t[k] = v end
	return t
end
