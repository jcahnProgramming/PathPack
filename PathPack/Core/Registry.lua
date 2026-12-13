-- PathPack core: module/feature registry and feature lifecycle.
--
-- Class packs call PathPack:RegisterModule and PathPack:RegisterFeature at load time.
-- Once the player has logged in (SavedVariables available, class known), every feature of an
-- available module is enabled according to its saved state. Toggling calls OnEnable/OnDisable
-- immediately; no /reload needed.
local _, ns = ...
local PathPack = ns.PathPack

ns.modules = {}       -- [moduleId] = module
ns.moduleOrder = {}   -- registration order
ns.ready = false      -- true after PLAYER_LOGIN

local function playerClass()
	local _, token = UnitClass("player")
	return token
end

---------------------------------------------------------------------------
-- Registration
---------------------------------------------------------------------------
-- PathPack:RegisterModule(moduleId, { name = "Priest", class = "PRIEST" })
-- class is a class file token, or nil for a general (class-agnostic) module.
function PathPack:RegisterModule(moduleId, info)
	if type(moduleId) ~= "string" or moduleId == "" then
		error("PathPack:RegisterModule(moduleId, info): moduleId must be a non-empty string", 2)
	end
	if info ~= nil and type(info) ~= "table" then
		error("PathPack:RegisterModule(moduleId, info): info must be a table or nil", 2)
	end
	info = info or {}
	if info.class ~= nil and type(info.class) ~= "string" then
		error("PathPack:RegisterModule: info.class must be a class token string (e.g. \"PRIEST\") or nil", 2)
	end

	local module = ns.modules[moduleId]
	if module then
		-- Re-registering is harmless; keep existing features.
		module.name = info.name or module.name
		return module
	end

	module = {
		id = moduleId,
		name = info.name or moduleId,
		class = info.class and info.class:upper() or nil,
		features = {},
		featureOrder = {},
	}
	ns.modules[moduleId] = module
	table.insert(ns.moduleOrder, moduleId)
	ns:NotifyChanged()
	return module
end

-- PathPack:RegisterFeature(moduleId, { id, name, description, defaultEnabled, OnEnable, OnDisable, GetStatus })
-- OnEnable/OnDisable/GetStatus are called with the feature definition table as their only argument.
-- GetStatus (optional) returns an array of strings shown under the feature by /pathpack status.
--
-- Optional settings-tree metadata (0.4.0, additive; API_VERSION stays 2):
--   category = "general" | "race" | "class"   default: "class" in a class module, else "general"
--   group    = display group in the tree        default: the module name for "class"
--   races    = { "Scourge", ... }               race file tokens; a "race" feature is only listed
--                                               for these races (nil = any race)
--   navName  = shorter label for the tree       default: name
--   parent   = featureId in the same module: the feature is shown as a switch on the parent's page
--              (label optionLabel, sub-line optionSub) and only runs while the parent is enabled
--   options  = { { key, label, sub, default, get = fn(), set = fn(value), OnChange = fn(value) } }
--              boolean switches on the feature's page; without get/set the value is saved per
--              character (PathPack:GetFeatureOption / SetFeatureOption)
--   info     = text for an info box at the bottom of the feature's page
--   storage  = "account": the enabled state is saved account-wide (PathPackDB) instead of per character
--   pageExtra = fn(page, kit) -> frame | nil (0.5.0, core-internal): an extra section on the feature's
--              page, below the switches. kit is the settings window's widget kit (ns.SettingsKit).
--              The frame needs a fixed height and may have :Refresh(available, enabled).
--   enabledLabel, enabledSub = text for the feature page's main switch (0.7.0, core-internal; default
--              "Enabled", no sub-line), e.g. "Show What's New after updates"
--   isAvailable = fn() -> boolean (0.7.0): the feature only runs while this returns true (e.g. a racial
--              spell the character has learned). Re-checked at login and on SPELLS_CHANGED,
--              PLAYER_LEVEL_UP and the learned-spell events, so it turns on without a /reload. The
--              saved enabled state is kept either way.
--   unavailableNote = text shown under the entry in the settings tree and on its page while
--              isAvailable returns false, e.g. "Undead racial: shown once learned"
--   statusTag  = extra text for the feature's [category / group] tag in /pathpack status
local CATEGORIES = { general = true, race = true, class = true }

function PathPack:RegisterFeature(moduleId, def)
	local module = ns.modules[moduleId]
	if not module then
		error(("PathPack:RegisterFeature: module %q is not registered; call PathPack:RegisterModule first"):format(tostring(moduleId)), 2)
	end
	if type(def) ~= "table" or type(def.id) ~= "string" or def.id == "" then
		error("PathPack:RegisterFeature(moduleId, def): def.id must be a non-empty string", 2)
	end
	if module.features[def.id] then
		error(("PathPack:RegisterFeature: feature %q is already registered in module %q"):format(def.id, moduleId), 2)
	end
	if def.OnEnable ~= nil and type(def.OnEnable) ~= "function" then
		error("PathPack:RegisterFeature: OnEnable must be a function or nil", 2)
	end
	if def.OnDisable ~= nil and type(def.OnDisable) ~= "function" then
		error("PathPack:RegisterFeature: OnDisable must be a function or nil", 2)
	end
	if def.GetStatus ~= nil and type(def.GetStatus) ~= "function" then
		error("PathPack:RegisterFeature: GetStatus must be a function or nil", 2)
	end
	if def.category ~= nil and not CATEGORIES[def.category] then
		error("PathPack:RegisterFeature: category must be \"general\", \"race\", \"class\" or nil", 2)
	end
	if def.options ~= nil and type(def.options) ~= "table" then
		error("PathPack:RegisterFeature: options must be a list or nil", 2)
	end
	if def.pageExtra ~= nil and type(def.pageExtra) ~= "function" then
		error("PathPack:RegisterFeature: pageExtra must be a function or nil", 2)
	end
	if def.races ~= nil and type(def.races) ~= "table" then
		error("PathPack:RegisterFeature: races must be a list of race tokens or nil", 2)
	end

	local category = def.category or (module.class and "class" or "general")
	local races
	if def.races then
		races = {}
		for _, race in ipairs(def.races) do races[tostring(race):upper()] = true end
	end

	local feature = {
		id = def.id,
		moduleId = moduleId,
		name = def.name or def.id,
		description = def.description,
		defaultEnabled = def.defaultEnabled == true,
		OnEnable = def.OnEnable,
		OnDisable = def.OnDisable,
		GetStatus = def.GetStatus, -- optional: returns an array of lines for /pathpack status
		category = category,
		group = def.group or (category == "class" and module.name or nil),
		races = races,
		navName = def.navName,
		parent = def.parent,
		optionLabel = def.optionLabel,
		optionSub = def.optionSub,
		options = def.options or {},
		info = def.info,
		pageExtra = def.pageExtra,
		enabledLabel = type(def.enabledLabel) == "string" and def.enabledLabel or nil,
		enabledSub = type(def.enabledSub) == "string" and def.enabledSub or nil,
		isAvailable = type(def.isAvailable) == "function" and def.isAvailable or nil,
		unavailableNote = type(def.unavailableNote) == "string" and def.unavailableNote or nil,
		statusTag = type(def.statusTag) == "string" and def.statusTag or nil,
		storage = def.storage == "account" and "account" or nil,
		def = def,
		active = false,
	}
	module.features[def.id] = feature
	table.insert(module.featureOrder, def.id)

	if ns.ready then ns:ApplyFeature(module, feature) end
	ns:NotifyChanged()
	return feature
end

---------------------------------------------------------------------------
-- Queries
---------------------------------------------------------------------------
function ns:IsModuleAvailable(module)
	if not module.class then return true end
	return playerClass() == module.class
end

function PathPack:IsModuleAvailable(moduleId)
	local module = ns.modules[moduleId]
	return module ~= nil and ns:IsModuleAvailable(module)
end

-- Player race file token, upper case ("SCOURGE"), or nil.
function ns:PlayerRace()
	local ok, _, raceFile = pcall(UnitRace, "player")
	if ok and type(raceFile) == "string" and not PathPack.IsSecret(raceFile) then return raceFile:upper() end
	return nil
end

-- True when a feature applies to this character's race (features without `races` always do).
function ns:RaceMatches(feature)
	if not feature.races then return true end
	local race = ns:PlayerRace()
	return race ~= nil and feature.races[race] == true
end

-- True unless the feature has an isAvailable check that doesn't plainly answer true (0.7.0).
function ns:FeatureUsable(feature)
	if not feature.isAvailable then return true end
	local ok, result = pcall(feature.isAvailable, feature.def)
	if not ok or PathPack.IsSecret(result) then return false end
	return result == true
end

-- Saved preference (falls back to defaultEnabled). Independent of class availability.
function PathPack:IsFeatureEnabled(moduleId, featureId)
	local module = ns.modules[moduleId]
	local feature = module and module.features[featureId]
	if not feature then return false end
	local saved = ns:GetSaved(moduleId, featureId, feature.storage)
	if saved == nil then return feature.defaultEnabled end
	return saved
end

-- PathPack:GetFeatureOption(moduleId, featureId, key) -> the option's value (falls back to its default).
function PathPack:GetFeatureOption(moduleId, featureId, key)
	local module = ns.modules[moduleId]
	local feature = module and module.features[featureId]
	if not feature then return nil end
	for _, option in ipairs(feature.options) do
		if option.key == key then
			if option.get then
				local ok, value = pcall(option.get)
				if ok then return value end
				return option.default
			end
			local value = ns:GetOption(moduleId, featureId, key)
			if value == nil then return option.default end
			return value
		end
	end
	return ns:GetOption(moduleId, featureId, key)
end

-- PathPack:SetFeatureOption(moduleId, featureId, key, value): saves it and calls the option's OnChange.
function PathPack:SetFeatureOption(moduleId, featureId, key, value)
	local module = ns.modules[moduleId]
	local feature = module and module.features[featureId]
	if not feature then return false end
	local option
	for _, o in ipairs(feature.options) do
		if o.key == key then option = o break end
	end
	if option and option.set then
		ns.SafeCall(option.set, value)
	else
		ns:SetOption(moduleId, featureId, key, value)
	end
	if option and option.OnChange then ns.SafeCall(option.OnChange, value) end
	ns:NotifyChanged()
	return true
end

-- True while the feature's OnEnable has run and OnDisable hasn't.
function PathPack:IsFeatureActive(moduleId, featureId)
	local module = ns.modules[moduleId]
	local feature = module and module.features[featureId]
	return feature ~= nil and feature.active
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
-- A child feature (def.parent) only runs while its parent is enabled.
local function parentAllows(module, feature)
	if not feature.parent then return true end
	return module.features[feature.parent] == nil or PathPack:IsFeatureEnabled(module.id, feature.parent)
end

function ns:ApplyFeature(module, feature)
	local want = ns.ready and ns:IsModuleAvailable(module) and PathPack:IsFeatureEnabled(module.id, feature.id)
		and parentAllows(module, feature) and ns:FeatureUsable(feature)
	if want and not feature.active then
		feature.active = true
		ns.SafeCall(feature.OnEnable, feature.def)
	elseif not want and feature.active then
		feature.active = false
		ns.SafeCall(feature.OnDisable, feature.def)
	end
end

function ns:ApplyAll()
	for _, moduleId in ipairs(ns.moduleOrder) do
		local module = ns.modules[moduleId]
		for _, featureId in ipairs(module.featureOrder) do
			ns:ApplyFeature(module, module.features[featureId])
		end
	end
end

function PathPack:SetFeatureEnabled(moduleId, featureId, enabled)
	local module = ns.modules[moduleId]
	local feature = module and module.features[featureId]
	if not feature then return false end
	ns:SetSaved(moduleId, featureId, enabled, feature.storage)
	ns:ApplyFeature(module, feature)
	for _, childId in ipairs(module.featureOrder) do
		local child = module.features[childId]
		if child.parent == featureId then ns:ApplyFeature(module, child) end
	end
	ns:NotifyChanged()
	return true
end

ns:On("PLAYER_LOGIN", function()
	ns.ready = true
	ns:ApplyAll()
	ns:NotifyChanged()
end)

-- Features with an isAvailable check (e.g. a spell learned at a level) are re-checked when the
-- character's spells or level change. Event names differ between clients, so each registration is
-- guarded; a level-up re-checks again a moment later, after the new spells arrive.
local availabilityFrame = CreateFrame("Frame")
local recheckPending = false

local function recheckAvailability()
	recheckPending = false
	if not ns.ready then return end
	local changed = false
	for _, moduleId in ipairs(ns.moduleOrder) do
		local module = ns.modules[moduleId]
		for _, featureId in ipairs(module.featureOrder) do
			local feature = module.features[featureId]
			if feature.isAvailable then
				local before = feature.active
				ns:ApplyFeature(module, feature)
				local usable = ns:FeatureUsable(feature)
				if before ~= feature.active or feature.lastUsable ~= usable then changed = true end
				feature.lastUsable = usable
			end
		end
	end
	if changed then ns:NotifyChanged() end
end

local function queueRecheck(delay)
	if recheckPending and not delay then return end
	recheckPending = true
	C_Timer.After(delay or 0.2, function() ns.SafeCall(recheckAvailability) end)
end

for _, event in ipairs({ "SPELLS_CHANGED", "PLAYER_LEVEL_UP", "LEARNED_SPELL_IN_SKILL_LINE", "LEARNED_SPELL_IN_TAB" }) do
	pcall(availabilityFrame.RegisterEvent, availabilityFrame, event)
end
availabilityFrame:SetScript("OnEvent", function(_, event)
	queueRecheck()
	if event == "PLAYER_LEVEL_UP" then queueRecheck(2) end
end)
