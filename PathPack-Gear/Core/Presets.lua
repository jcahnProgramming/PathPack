-- PathPack - Gear: the preset registry (per class: specs, each with play-style presets).
--
-- Weight files (Data/Weights/<Class>.lua) register one class each:
--   ns.Presets.RegisterClass("PRIEST", {
--     source = "placeholder" | "generic" | "researched",  -- default for its presets
--     specs = {
--       { name = "Holy", role = "healer", presets = {
--           { name = "Raid – Renew",
--             weights = { spellHealing = 1.0, ... },  -- internal stat -> value per point
--             caps = {},                               -- reserved for the 0.2.0 stat engine
--             notes = "",
--             source = nil },                          -- overrides the class default
--           ... } },
--       ... },
--   })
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
			preset.caps = preset.caps or {}
			preset.notes = preset.notes or ""
			list[#list + 1] = preset
		end
	end
	def.list = list
	classes[classFile] = def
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
