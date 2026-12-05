-- PathPack core: theme tokens and presets.
--
-- UI code never hardcodes colors or fonts. It asks for a named token instead:
--   local r, g, b, a = PathPack.Theme:Get("panel.background")
--   local file, size, flags = PathPack.Theme:Get("font.primary")
--
-- Color tokens return r, g, b, a (0-1). Font tokens return file, size, flags.
-- Values come from three layers, highest first:
--   1. overrides set with Theme:Set / Theme:Apply (cleared by Theme:Reset)
--   2. the active preset (Theme:SetPreset; saved account-wide in PathPackDB.theme)
--   3. the defaults below (the Dark preset)
-- Listeners registered with Theme:OnChanged are called whenever a value changes, so open windows
-- can re-read their tokens. Keep Get's name, arguments and return values stable.
--
-- Status colors (buff.*), XP source colors (xp.*, 0.5.0; xp.dead unreleased) and danger colors are the same in every preset.
--
-- Font: font.primary is LibSharedMedia-3.0's "Expressway" (registered by ElvUI) when available,
-- otherwise the standard game font. ElvUI may register it after PathPack loads, so it is resolved
-- again on LibSharedMedia_Registered, then listeners are notified.
local _, ns = ...
local PathPack = ns.PathPack

local Theme = {}
PathPack.Theme = Theme

local FONT_SIZE = 12
local LSM_FONT = "Expressway"

---------------------------------------------------------------------------
-- Colors
---------------------------------------------------------------------------
local function hex(h, a)
	return { tonumber(h:sub(2, 3), 16) / 255, tonumber(h:sub(4, 5), 16) / 255, tonumber(h:sub(6, 7), 16) / 255, a or 1 }
end

local function rgba(r, g, b, a)
	return { r / 255, g / 255, b / 255, a }
end

local PRESET_ORDER = { "dark", "alliance", "horde", "light", "class" }

local PRESET_NAMES = { dark = "Dark", alliance = "Alliance", horde = "Horde", light = "Light", class = "Class" }

-- Preset colors as given in the 0.4.0 design. The class preset's accent is filled in at runtime.
local PRESETS = {
	dark = {
		bg = rgba(0, 0, 0, 0.5), border = hex("#3a3a3a"), head = rgba(255, 255, 255, 0.04),
		text = hex("#ffffff"), text2 = hex("#b8b8b8"), accent = hex("#3fc1c9"), accentSoft = rgba(63, 193, 201, 0.16),
		onAccent = hex("#06191a"), field = rgba(255, 255, 255, 0.06), fieldBorder = hex("#4a4a4a"),
		off = rgba(255, 255, 255, 0.16), rowLine = rgba(255, 255, 255, 0.06),
	},
	alliance = {
		bg = rgba(8, 20, 46, 0.84), border = hex("#2c4a80"), head = rgba(40, 74, 140, 0.35),
		text = hex("#f2f4f8"), text2 = hex("#b2bfd9"), accent = hex("#e3b54a"), accentSoft = rgba(227, 181, 74, 0.16),
		onAccent = hex("#241a02"), field = rgba(255, 255, 255, 0.06), fieldBorder = hex("#3a5a92"),
		off = rgba(255, 255, 255, 0.16), rowLine = rgba(255, 255, 255, 0.07),
	},
	horde = {
		bg = rgba(30, 10, 10, 0.84), border = hex("#5c2424"), head = rgba(130, 24, 24, 0.3),
		text = hex("#f6efea"), text2 = hex("#cdb6ac"), accent = hex("#c98a4b"), accentSoft = rgba(201, 138, 75, 0.18),
		onAccent = hex("#2a1405"), field = rgba(255, 255, 255, 0.06), fieldBorder = hex("#6a3228"),
		off = rgba(255, 255, 255, 0.16), rowLine = rgba(255, 255, 255, 0.07),
	},
	light = {
		bg = rgba(234, 228, 212, 0.95), border = hex("#8f846d"), head = rgba(120, 100, 60, 0.14),
		text = hex("#1d1a15"), text2 = hex("#4a443a"), accent = hex("#7a4e12"), accentSoft = rgba(122, 78, 18, 0.14),
		onAccent = hex("#fff8ec"), field = rgba(0, 0, 0, 0.05), fieldBorder = hex("#a39780"),
		off = rgba(0, 0, 0, 0.2), rowLine = rgba(0, 0, 0, 0.08),
	},
	class = {
		bg = rgba(12, 12, 14, 0.72), border = hex("#44444c"), head = rgba(255, 255, 255, 0.05),
		text = hex("#ffffff"), text2 = hex("#bcbcc4"), accent = nil, accentSoft = nil,
		onAccent = hex("#121216"), field = rgba(255, 255, 255, 0.06), fieldBorder = hex("#50505a"),
		off = rgba(255, 255, 255, 0.16), rowLine = rgba(255, 255, 255, 0.06),
	},
}

-- Preset key -> token name.
local PRESET_TOKENS = {
	bg = "panel.background", border = "panel.border", head = "panel.head",
	text = "text.primary", text2 = "text.secondary",
	accent = "accent", accentSoft = "accent.soft", onAccent = "accent.on",
	field = "field", fieldBorder = "field.border", off = "switch.off", rowLine = "row.line",
}

local function classAccent()
	local _, token = UnitClass("player")
	local color
	if type(token) == "string" then
		if C_ClassColor and C_ClassColor.GetClassColor then
			local ok, c = pcall(C_ClassColor.GetClassColor, token)
			if ok and type(c) == "table" then color = c end
		end
		color = color or (RAID_CLASS_COLORS and RAID_CLASS_COLORS[token])
	end
	if color and type(color.r) == "number" then return { color.r, color.g, color.b, 1 } end
	return { 0.8, 0.8, 0.8, 1 } -- class unknown yet (very early load)
end

-- Token map ({ [token] = { r, g, b, a } }) for a preset.
local function presetTokens(id)
	local p = PRESETS[id] or PRESETS.dark
	local out = {}
	for key, token in pairs(PRESET_TOKENS) do
		local value = p[key]
		if id == "class" and key == "accent" then
			value = classAccent()
		elseif id == "class" and key == "accentSoft" then
			local c = classAccent()
			value = { c[1], c[2], c[3], 0.13 }
		end
		if value then out[token] = { value[1], value[2], value[3], value[4] } end
	end
	return out
end

---------------------------------------------------------------------------
-- Fonts
---------------------------------------------------------------------------
local fontSource = "game font"

local function gameFont()
	local file, size, flags
	if GameFontHighlight and GameFontHighlight.GetFont then
		file, size, flags = GameFontHighlight:GetFont()
	end
	file = file or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
	size = (type(size) == "number" and size > 0) and size or FONT_SIZE
	return { file, size, flags or "" }
end

local function getLSM()
	return LibStub and LibStub("LibSharedMedia-3.0", true) or nil
end

-- Returns the font.primary value and sets fontSource.
local function resolveFont()
	local LSM = getLSM()
	if LSM then
		local ok, valid = pcall(LSM.IsValid, LSM, "font", LSM_FONT)
		if ok and valid then
			local okFetch, file = pcall(LSM.Fetch, LSM, "font", LSM_FONT, true)
			if okFetch and type(file) == "string" and file ~= "" then
				fontSource = "Expressway via LibSharedMedia"
				return { file, FONT_SIZE, "" }
			end
		end
		fontSource = "game font (fallback: Expressway isn't registered with LibSharedMedia)"
	else
		fontSource = "game font (fallback: LibSharedMedia-3.0 not loaded)"
	end
	return gameFont()
end

---------------------------------------------------------------------------
-- Tokens
---------------------------------------------------------------------------
local darkTokens = presetTokens("dark")

-- kind is "color" ({ r, g, b, a }) or "font" ({ file, size, flags }).
local DEFAULTS = {
	["font.primary"]     = { kind = "font",  value = gameFont() },
	-- Group buff timers: cell color by remaining fraction (remaining / duration). Same in every preset.
	["buff.good"]        = { kind = "color", value = { 0.20, 0.75, 0.25, 0.85 } }, -- more than 25% left
	["buff.warn"]        = { kind = "color", value = { 0.90, 0.75, 0.15, 0.85 } }, -- 5% to 25% left
	["buff.critical"]    = { kind = "color", value = { 0.85, 0.20, 0.20, 0.90 } }, -- less than 5% left
	["buff.missing"]     = { kind = "color", value = { 0.35, 0.35, 0.35, 0.60 } }, -- doesn't have the buff
	["buff.unknown"]     = { kind = "color", value = { 0.25, 0.30, 0.40, 0.60 } }, -- state hidden (secret)
	["buff.estimated"]   = { kind = "color", value = { 0.82, 0.82, 0.82, 0.80 } }, -- snapshot-driven time: dimmed text + corner dot
	-- TTL History (0.5.0): XP source colors. Same in every preset.
	["xp.quests"]        = { kind = "color", value = hex("#4da3ff") },
	["xp.kills"]         = { kind = "color", value = hex("#e8743b") },
	["xp.exploration"]   = { kind = "color", value = hex("#b07cf0") },
	["xp.other"]         = { kind = "color", value = hex("#8c8c8c") },
	["xp.rested"]        = { kind = "color", value = hex("#6ad0c8") },
	["xp.dead"]          = { kind = "color", value = hex("#5c5c5c") }, -- TTL History: dead time (unreleased)
	-- Destructive actions (confirm strips, "Clear" buttons). Same in every preset.
	["danger"]           = { kind = "color", value = hex("#e05a5a") },
	["danger.soft"]      = { kind = "color", value = { 0.88, 0.35, 0.35, 0.16 } },
}
-- Preset-driven color tokens; the Dark preset is the default.
for token, value in pairs(darkTokens) do DEFAULTS[token] = { kind = "color", value = value } end

local overrides = {}   -- [token] = value table set by Theme:Set / Theme:Apply
local presetValues = {} -- [token] = value table from the active preset
local presetId = "dark"
local listeners = {}

local function copyValue(value)
	local out = {}
	for i = 1, #value do out[i] = value[i] end
	return out
end

local function validate(kind, value)
	if type(value) ~= "table" then return false end
	if kind == "color" then
		for i = 1, 3 do
			if type(value[i]) ~= "number" then return false end
		end
		return value[4] == nil or type(value[4]) == "number"
	elseif kind == "font" then
		return type(value[1]) == "string" and type(value[2]) == "number"
			and (value[3] == nil or type(value[3]) == "string")
	end
	return false
end

local function notify()
	for i = 1, #listeners do ns.SafeCall(listeners[i]) end
end

local function unpackValue(kind, value)
	if kind == "color" then
		return value[1], value[2], value[3], value[4] or 1
	end
	return value[1], value[2], value[3] or ""
end

-- Theme:Get(token) -> r, g, b, a for colors; file, size, flags for fonts. Nothing for unknown tokens.
function Theme:Get(token)
	local entry = DEFAULTS[token]
	if not entry then return end
	return unpackValue(entry.kind, overrides[token] or presetValues[token] or entry.value)
end

-- Theme:GetDefault(token): the built-in default (Dark preset, resolved font), ignoring presets and overrides.
function Theme:GetDefault(token)
	local entry = DEFAULTS[token]
	if not entry then return end
	return unpackValue(entry.kind, entry.value)
end

-- Theme:GetKind(token) -> "color", "font", or nil for unknown tokens.
function Theme:GetKind(token)
	local entry = DEFAULTS[token]
	return entry and entry.kind or nil
end

-- Theme:Set(token, ...) overrides one token: Set("text.primary", 1, 0.9, 0.6, 1).
-- Returns true if the value was accepted.
function Theme:Set(token, ...)
	local entry = DEFAULTS[token]
	local value = { ... }
	if not entry or not validate(entry.kind, value) then return false end
	overrides[token] = value
	notify()
	return true
end

-- Theme:Apply({ [token] = { ... }, ... }) overrides several tokens at once and notifies once.
-- Unknown tokens and invalid values are skipped. Returns the number of tokens applied.
function Theme:Apply(map)
	if type(map) ~= "table" then return 0 end
	local applied = 0
	for token, value in pairs(map) do
		local entry = DEFAULTS[token]
		if entry and validate(entry.kind, value) then
			overrides[token] = copyValue(value)
			applied = applied + 1
		end
	end
	if applied > 0 then notify() end
	return applied
end

-- Theme:Reset([token]) drops one override, or all of them. The active preset stays.
function Theme:Reset(token)
	if token then
		overrides[token] = nil
	else
		overrides = {}
	end
	notify()
end

---------------------------------------------------------------------------
-- Presets
---------------------------------------------------------------------------
-- Theme:GetPresets() -> array of { id, name } in display order.
function Theme:GetPresets()
	local list = {}
	for _, id in ipairs(PRESET_ORDER) do list[#list + 1] = { id = id, name = PRESET_NAMES[id] } end
	return list
end

-- Theme:GetPreset() -> active preset id, name.
function Theme:GetPreset()
	return presetId, PRESET_NAMES[presetId]
end

-- Theme:GetPresetTokens(id) -> { [token] = { r, g, b, a } } for previews (doesn't apply anything).
function Theme:GetPresetTokens(id)
	return presetTokens(id)
end

local function applyPreset(id, silent)
	if not PRESETS[id] then id = "dark" end
	presetId = id
	presetValues = presetTokens(id)
	if not silent then notify() end
end

-- Theme:SetPreset(id) applies a preset live to every PathPack window and saves it account-wide.
function Theme:SetPreset(id)
	if not PRESETS[id] then return false end
	local db = ns:GetAccountDB()
	if db then db.theme = id end
	applyPreset(id)
	return true
end

-- Theme:GetFontSource() -> text describing where font.primary comes from.
function Theme:GetFontSource()
	return fontSource
end

local function refreshFont(silent)
	local before = DEFAULTS["font.primary"].value[1]
	DEFAULTS["font.primary"].value = resolveFont()
	if not silent and before ~= DEFAULTS["font.primary"].value[1] then notify() end
end

DEFAULTS["font.primary"].value = resolveFont()

local lsmHooked = false
local function hookLSM()
	if lsmHooked then return end
	local LSM = getLSM()
	if not (LSM and LSM.RegisterCallback) then return end
	lsmHooked = true
	LSM.RegisterCallback(Theme, "LibSharedMedia_Registered", function(_, mediaType, key)
		if mediaType == "font" and key == LSM_FONT then ns.SafeCall(refreshFont) end
	end)
end
hookLSM()

ns:On("ADDON_LOADED", function(_, name)
	if name == ns.ADDON_NAME then
		local db = ns:GetAccountDB()
		applyPreset(db and db.theme or "dark", true)
	end
	hookLSM()
	refreshFont()
end)

ns:On("PLAYER_LOGIN", function()
	-- The class is certainly known now (class preset accent), and every addon has loaded.
	refreshFont(true)
	applyPreset(presetId)
end)

---------------------------------------------------------------------------
-- Fonts. A FontString created without a font template has no font, and SetText on it errors
-- ("Font not set"). Every PathPack FontString goes through one of these right after creation.
---------------------------------------------------------------------------
local FALLBACK_FONT_OBJECTS = { "GameFontHighlightSmall", "GameFontNormal", "GameFontHighlight" }

local function hasFont(fontString)
	local ok, file = pcall(fontString.GetFont, fontString)
	return ok and file ~= nil
end

-- Sets a safe built-in font object. Returns true if the FontString now has a font.
local function applyFallback(fontString, preferred)
	local candidates = { preferred }
	for _, name in ipairs(FALLBACK_FONT_OBJECTS) do candidates[#candidates + 1] = name end
	for _, name in ipairs(candidates) do
		local object = type(name) == "string" and _G[name] or name
		if type(object) == "table" and pcall(fontString.SetFontObject, fontString, object) and hasFont(fontString) then
			return true
		end
	end
	local file = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
	pcall(fontString.SetFont, fontString, file, 12, "")
	return hasFont(fontString)
end

-- Theme:ApplyFont(fontString, token, sizeDelta) applies a font token (default "font.primary").
-- sizeDelta (optional) is added to the token's size. If the token is missing or SetFont fails,
-- a safe font object is used, so the FontString is never left without a font. Works on EditBoxes too.
function Theme:ApplyFont(fontString, token, sizeDelta)
	if not fontString then return false end
	token = token or "font.primary"
	if Theme:GetKind(token) == "font" then
		local file, size, flags = Theme:Get(token)
		if type(size) == "number" and type(sizeDelta) == "number" then size = math.max(6, size + sizeDelta) end
		local ok, result = pcall(fontString.SetFont, fontString, file, size, flags)
		if ok and result ~= false and hasFont(fontString) then return true end
	end
	return applyFallback(fontString)
end

-- Theme:EnsureFont(fontString [, fontObject]) keeps a FontString's current font (e.g. from a
-- Blizzard template) and only sets a safe font object when it has none.
function Theme:EnsureFont(fontString, fontObject)
	if not fontString then return false end
	if hasFont(fontString) then return true end
	return applyFallback(fontString, fontObject)
end

-- Theme:OnChanged(fn) calls fn() whenever a token value changes.
function Theme:OnChanged(fn)
	if type(fn) == "function" then table.insert(listeners, fn) end
end
