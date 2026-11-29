-- PathPack core: theme tokens.
--
-- UI code never hardcodes colors or fonts. It asks for a named token instead:
--   local r, g, b, a = PathPack.Theme:Get("panel.background")
--   local file, size, flags = PathPack.Theme:Get("font.primary")
--
-- Color tokens return r, g, b, a (0-1). Font tokens return file, size, flags.
-- A future theme system replaces token values with Theme:Set or Theme:Apply; listeners registered
-- with Theme:OnChanged are then called so open windows can re-read their tokens.
-- Keep Get's name, arguments and return values stable: features depend on them.
local _, ns = ...
local PathPack = ns.PathPack

local Theme = {}
PathPack.Theme = Theme

local function defaultFont()
	local file, size, flags
	if GameFontHighlight and GameFontHighlight.GetFont then
		file, size, flags = GameFontHighlight:GetFont()
	end
	file = file or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
	size = (type(size) == "number" and size > 0) and size or 12
	return { file, size, flags or "" }
end

-- kind is "color" ({ r, g, b, a }) or "font" ({ file, size, flags }).
local DEFAULTS = {
	["panel.background"] = { kind = "color", value = { 0, 0, 0, 0.5 } },
	["panel.border"]     = { kind = "color", value = { 0.2, 0.2, 0.2, 0.9 } },
	["text.primary"]     = { kind = "color", value = { 1, 1, 1, 1 } },
	["text.secondary"]   = { kind = "color", value = { 0.75, 0.75, 0.75, 1 } },
	["font.primary"]     = { kind = "font",  value = defaultFont() },
}

local overrides = {}   -- [token] = value table set by a theme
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

-- Theme:Get(token) -> r, g, b, a for colors; file, size, flags for fonts. Nothing for unknown tokens.
function Theme:Get(token)
	local entry = DEFAULTS[token]
	if not entry then return end
	local value = overrides[token] or entry.value
	if entry.kind == "color" then
		return value[1], value[2], value[3], value[4] or 1
	end
	return value[1], value[2], value[3] or ""
end

-- Theme:GetDefault(token): same as Get, ignoring any theme override.
function Theme:GetDefault(token)
	local entry = DEFAULTS[token]
	if not entry then return end
	local value = entry.value
	if entry.kind == "color" then
		return value[1], value[2], value[3], value[4] or 1
	end
	return value[1], value[2], value[3] or ""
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

-- Theme:Reset([token]) drops one override, or all of them.
function Theme:Reset(token)
	if token then
		overrides[token] = nil
	else
		overrides = {}
	end
	notify()
end

-- Theme:OnChanged(fn) calls fn() whenever a token value changes.
function Theme:OnChanged(fn)
	if type(fn) == "function" then table.insert(listeners, fn) end
end
