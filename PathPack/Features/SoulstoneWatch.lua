-- PathPack General: Soulstone Watch (0.6.0, all classes).
--
-- Tells you when a Soulstone is on you, who put it there, how long it has left and how it ended.
--
-- Detection
--   The player's helpful auras are scanned for Soulstone Resurrection, by spell ID first
--   (20707, 20762, 20763, 20764, 20765: ranks 1-5, from the Minor to the Major Soulstone) and by its
--   localized name as a fallback (the names of those IDs, read from the client). On WoW Forever the
--   buff always lasts 10 minutes, so the expiry is the last seen application + 600 s. When the aura's
--   own expirationTime is readable it is used instead (it is the same number, but it also covers a
--   soulstone that was already up at login). The caster comes from the aura's sourceUnit (name and
--   class color); a caster that isn't in a unit token shows as unknown.
--   Every aura call goes through the core's aura guard (Buffs.AuraCall): no aura API is ever called in
--   combat, during lockdown, or for a while after an aura API error.
--
-- Restricted aura data (combat, encounters)
--   On Forever, tainted addon code can't read auras in combat (PathPack 0.3.3 found every aura API
--   erroring with "Auras cannot be accessed when secret while tainted"). The client also has the
--   Midnight-era restriction APIs (C_Secrets, C_RestrictedActions). What they report is probed and
--   logged to the debug log at login, and again at the first combat and the first encounter.
--   While aura reads are blocked:
--     * our own timer keeps counting from the last seen application (+ 600 s);
--     * UNIT_AURA payloads are used where their fields are plain (not secret): a readable added
--       Soulstone is an application, a readable removal or refresh of our aura instance ID is seen;
--     * state that can't be confirmed that way shows a small "?" on the icon ("unconfirmed - will
--       re-sync after combat");
--     * PLAYER_REGEN_ENABLED, ENCOUNTER_END (and ADDON_RESTRICTION_STATE_CHANGED, if the client has
--       it) re-read the real aura and re-sync: a reapply we missed, a consumption, or an expiry.
--   If the own timer reaches 0 while blocked, the soulstone counts as expired (with the alert); a
--   re-sync that still finds it brings it back as an application.
--
-- How a soulstone ends
--   * expired: gone within 3 s of (or after) its expiry;
--   * used: gone around your death, and you came back without releasing (the client's self-res call,
--     UseSoulstone or C_DeathInfo.UseSelfResurrectOption, is hooked when present; without a hook, a
--     revive in place with no resurrect request from someone else counts as used);
--   * gone: anything else (removed early, or you died and released / took another res).
--
-- Alerts are a themed toast next to the icon (+ an optional sound), never chat. Each one has a switch.
-- Diagnostics go to the debug log (PathPack:DebugLog, source "PathPack"), never chat.
--
-- Saved (per character): PathPackCharDB.soulstone = { expiresWall, appliedWall, caster, casterClass,
-- spellId, savedWall }, so a /reload (also in combat) keeps the timer. Options in
-- PathPackCharDB.options.General.soulstoneWatch; icon position, lock and tooltips in
-- PathPackCharDB.frames.soulstoneWatch.
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme
local IsSecret = PathPack.IsSecret

local MODULE_ID = ns.GENERAL_MODULE_ID
local FEATURE_ID = "soulstoneWatch"
local PANEL_KEY = "soulstoneWatch"
local LOG_SOURCE = "PathPack"

local DURATION = 600               -- seconds; the Soulstone Resurrection buff on WoW Forever
local SPELL_IDS = { 20707, 20762, 20763, 20764, 20765 } -- Soulstone Resurrection, ranks 1-5
-- The "Use Soulstone" self-resurrect spells the buff grants (3026 for 20707, 20758-20761 for ranks
-- 2-5). Forever hotfixes these (client DBCache); they're only used for the status text.
local USE_SPELL_IDS = { 3026, 20758, 20759, 20760, 20761 }
local FALLBACK_ICON = "Interface\\Icons\\Spell_Shadow_SoulGem"

local TICK = 0.25                  -- seconds between countdown redraws while shown
local EXPIRE_SLACK = 3             -- gone this close to the expiry = expired
local DEATH_SLACK = 1              -- a death this close before the removal counts
local SCAN_DELAY = 0.05            -- UNIT_AURA bursts are coalesced
local RESYNC_DELAYS = { 0.2, 1.0 } -- after combat / an encounter (lockdown can outlast the event)
local REFRESH_SLACK = 2            -- a later expiry by more than this = reapplied
local MAX_AURAS = 40

local WARN_MIN, WARN_MAX, WARN_STEP, WARN_DEFAULT = 15, 180, 15, 60
local SCALE_MIN, SCALE_MAX, SCALE_STEP, SCALE_DEFAULT = 50, 200, 5, 100
local TEST_EXTRA = 20              -- a test soulstone starts this many seconds above the warning time

local ICON_SIZE = 38
local PAD = 3
local TEXT_H = 15
local DEFAULT_POINT = { "CENTER", "CENTER", 0, 180 }

local TOAST_SHOW, TOAST_FADE = 4.5, 0.6
local TOAST_W_MIN, TOAST_H = 150, 30

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local running = false
local eventFrame = CreateFrame("Frame")
local icon, toast, ticker

-- Current soulstone (nil when none). Timestamps are GetTime().
--   { spellId, name, texture, caster, casterClass, appliedAt, expiresAt, instanceID, confirmed,
--     confirmedAt, how = "aura" | "payload" | "saved" | "test", warned, test }
local ss
-- Death tracking for "used" vs "gone".
local death = { deadAt = nil, usedAt = nil, resRequestAt = nil, releasedAt = nil, pending = nil }
-- Session diagnostics for /pathpack status.
local diag = {
	scans = 0, blockedScans = 0, lastScan = nil, lastScanResult = "not scanned yet",
	matchedBy = nil, secretIdentity = 0,
	payloadEvents = 0, payloadRemovals = nil, -- nil unknown, true readable, false secret (in restriction)
	payloadFields = {},                         -- [field] = { readable, secret, absent }
	restrictedSince = nil, lastResync = nil, resyncs = 0,
	probe = nil,                                -- login probe summary line
	hooks = {},                                 -- names of hooked self-res functions
	lastEvent = nil,                            -- { text, at }
	encounter = false, encounterName = nil,
	secretsBaseline = nil,                      -- C_Secrets.ShouldAurasBeSecret() at login, out of combat
}
local logged = {}

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function log(text)
	PathPack:DebugLog(LOG_SOURCE, "Soulstone Watch: " .. tostring(text))
end

local function logOnce(key, text)
	if logged[key] then return end
	logged[key] = true
	log(text)
end

-- issecrettable(t): a table whose contents are secret (Midnight-era API). False when missing.
local function isSecretTable(t)
	if IsSecret(t) then return true end
	if type(issecrettable) ~= "function" then return false end
	local ok, secret = pcall(issecrettable, t)
	return ok and not IsSecret(secret) and secret == true
end

local function safeValue(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, value = pcall(fn, ...)
	if not ok or IsSecret(value) then return nil end
	return value
end

-- Secret checks always come first: on Forever even `secret == nil` errors ("attempt to compare
-- ... a secret value"), so a secret is never compared, negated or tested for truthiness (0.6.1).
local function plain(value)
	if IsSecret(value) or value == nil then return nil end
	return value
end

local function getField(t, key)
	if IsSecret(t) or isSecretTable(t) then return nil, true end
	if t == nil then return nil, true end
	local ok, value = pcall(function() return t[key] end)
	if not ok then return nil, true end
	if IsSecret(value) then return nil, true end
	return value, false
end

-- t[key] as it is (secret or not); nil when it can't be read.
local function rawField(t, key)
	if IsSecret(t) or isSecretTable(t) or t == nil then return nil end
	local ok, value = pcall(function() return t[key] end)
	if not ok then return nil end
	return value
end

local function formatClock(seconds)
	seconds = max(0, ceil((seconds or 0) - 0.001))
	return ("%d:%02d"):format(floor(seconds / 60), seconds % 60)
end

local function colorEscape(r, g, b)
	local function byte(v) return floor(max(0, min(1, v or 1)) * 255 + 0.5) end
	return ("|cff%02x%02x%02x"):format(byte(r), byte(g), byte(b))
end

local function classColored(name, classFile)
	if not name then return nil end
	local r, g, b = ns.Buffs and ns.Buffs.ClassColor and ns.Buffs.ClassColor(classFile)
	if r then return colorEscape(r, g, b) .. name .. "|r" end
	return name
end

local function isSoulstoneID(spellId)
	if type(spellId) ~= "number" then return false end
	for _, id in ipairs(SPELL_IDS) do
		if id == spellId then return true end
	end
	return false
end

local function spellName(spellId)
	if C_Spell and C_Spell.GetSpellName then
		local name = safeValue(C_Spell.GetSpellName, spellId)
		if type(name) == "string" and name ~= "" then return name end
	end
	if GetSpellInfo then
		local name = safeValue(GetSpellInfo, spellId)
		if type(name) == "string" and name ~= "" then return name end
	end
	return nil
end

local function spellTexture(spellId)
	if C_Spell and C_Spell.GetSpellTexture then
		local texture = safeValue(C_Spell.GetSpellTexture, spellId)
		if texture then return texture end
	end
	if GetSpellTexture then
		local texture = safeValue(GetSpellTexture, spellId)
		if texture then return texture end
	end
	return nil
end

-- Localized names of the soulstone IDs (the name fallback). Filled lazily: the spell cache may
-- not be ready at load.
local names = {}
local namesReady = false
local function soulstoneNames()
	if namesReady then return names end
	local found = 0
	for _, id in ipairs(SPELL_IDS) do
		local name = spellName(id)
		if name then
			if not names[name] then found = found + 1 end
			names[name] = id
		end
	end
	if next(names) then namesReady = true end
	return names
end

local function displayName()
	return spellName(SPELL_IDS[1]) or "Soulstone Resurrection"
end

local function defaultTexture()
	return spellTexture(SPELL_IDS[1]) or FALLBACK_ICON
end

---------------------------------------------------------------------------
-- Options (per character)
---------------------------------------------------------------------------
local function option(key)
	return PathPack:GetFeatureOption(MODULE_ID, FEATURE_ID, key)
end

local function getWarnSeconds()
	local v = tonumber(ns:GetOption(MODULE_ID, FEATURE_ID, "warnSeconds"))
	if not v then return WARN_DEFAULT end
	return max(WARN_MIN, min(WARN_MAX, floor(v / WARN_STEP + 0.5) * WARN_STEP))
end

local function getScale()
	local v = tonumber(ns:GetOption(MODULE_ID, FEATURE_ID, "scale"))
	if not v then return SCALE_DEFAULT end
	return max(SCALE_MIN, min(SCALE_MAX, floor(v / SCALE_STEP + 0.5) * SCALE_STEP))
end

---------------------------------------------------------------------------
-- Aura access: is it restricted right now?
---------------------------------------------------------------------------
local function restrictionState(which)
	local get = C_RestrictedActions and C_RestrictedActions.GetAddOnRestrictionState
	local enum = Enum and Enum.AddOnRestrictionType
	if type(get) ~= "function" or type(enum) ~= "table" or enum[which] == nil then return nil end
	local ok, state = pcall(get, enum[which])
	if not ok or IsSecret(state) or type(state) ~= "number" then return nil end
	return state
end

local function cvarBool(name)
	if C_CVar and C_CVar.GetCVarBool then return safeValue(C_CVar.GetCVarBool, name) end
	if GetCVarBool then return safeValue(GetCVarBool, name) end
	return nil
end

local function shouldAurasBeSecret()
	if not (C_Secrets and type(C_Secrets.ShouldAurasBeSecret) == "function") then return nil end
	local ok, value = pcall(C_Secrets.ShouldAurasBeSecret)
	if not ok or IsSecret(value) then return nil end
	return value and true or false
end

-- Returns restricted, reason.
local function auraRestriction()
	local Buffs = ns.Buffs
	if Buffs and not Buffs:CanReadAuras() then
		if Buffs.InCombat() then return true, "combat" end
		return true, "aura guard cooldown after an aura API error"
	end
	if diag.encounter then
		local state = restrictionState("Encounter")
		-- Without the restriction API, an encounter counts as restricted (re-sync at ENCOUNTER_END).
		if state == nil or state > 0 then return true, "encounter" end
	end
	-- C_Secrets.ShouldAurasBeSecret() is only trusted if it was false at login (out of combat), when
	-- reads are known to work; a client that always says true would otherwise block every read.
	if diag.secretsBaseline == false and shouldAurasBeSecret() == true then
		return true, "C_Secrets.ShouldAurasBeSecret()"
	end
	return false, nil
end

local function isRestricted()
	return (auraRestriction())
end

---------------------------------------------------------------------------
-- Reading the player's auras (through the aura guard)
---------------------------------------------------------------------------
local function readAura(index)
	local Buffs = ns.Buffs
	if Buffs.HasAuraApi("GetAuraDataByIndex") then
		return Buffs.AuraCall("GetAuraDataByIndex", "player", index, "HELPFUL")
	elseif Buffs.HasAuraApi("GetBuffDataByIndex") then
		return Buffs.AuraCall("GetBuffDataByIndex", "player", index)
	elseif Buffs.HasAuraApi("UnitAura") then
		local ok, name, texture, _, _, duration, expirationTime, sourceUnit, _, _, spellId = Buffs.AuraCall("UnitAura", "player", index, "HELPFUL")
		if not ok then return false, name end
		if not IsSecret(name) and name == nil then return true, nil end
		return true, { name = name, icon = texture, duration = duration, expirationTime = expirationTime,
			sourceUnit = sourceUnit, spellId = spellId }
	end
	return false, "missing"
end

-- Is this aura (table) a soulstone? Returns spellId-or-true, matchedBy, identitySecret.
local function matchAura(aura)
	local spellId, idSecret = getField(aura, "spellId")
	if isSoulstoneID(spellId) then return spellId, "spell ID", false end
	local name, nameSecret = getField(aura, "name")
	if type(name) == "string" then
		local id = soulstoneNames()[name]
		if id then return (type(spellId) == "number" and spellId) or id, "name", false end
	end
	return nil, nil, idSecret and (nameSecret or name == nil)
end

-- Reads the soulstone off an aura table into a plain table.
local function auraInfo(aura, spellId, matchedBy)
	local info = { spellId = type(spellId) == "number" and spellId or SPELL_IDS[1], matchedBy = matchedBy }
	info.name = plain((getField(aura, "name"))) or spellName(info.spellId) or displayName()
	info.texture = plain((getField(aura, "icon"))) or spellTexture(info.spellId) or FALLBACK_ICON
	local expirationTime = getField(aura, "expirationTime")
	local duration = getField(aura, "duration")
	if type(expirationTime) == "number" and expirationTime > 0 then info.expiresAt = expirationTime end
	if type(duration) == "number" and duration > 0 then info.duration = duration end
	local instanceID = getField(aura, "auraInstanceID")
	if type(instanceID) == "number" then info.instanceID = instanceID end
	local sourceUnit = getField(aura, "sourceUnit")
	if type(sourceUnit) == "string" then
		info.sourceUnit = sourceUnit
		if safeValue(UnitIsUnit, sourceUnit, "player") then
			info.caster = safeValue(UnitName, "player")
			info.self = true
		else
			info.caster = safeValue(UnitName, sourceUnit)
		end
		local _, _, classFile = pcall(UnitClass, sourceUnit) -- ok, localized name, class file
		if type(classFile) == "string" and not IsSecret(classFile) then info.casterClass = classFile end
		if type(info.caster) ~= "string" then info.caster = nil end
	end
	return info
end

-- Full scan. Returns "found", info | "none" | "incomplete" (secret identities, can't rule it out) |
-- "blocked", reason.
local function scanPlayer()
	if isRestricted() then
		diag.blockedScans = diag.blockedScans + 1
		return "blocked", select(2, auraRestriction())
	end
	diag.scans = diag.scans + 1
	diag.lastScan = GetTime()
	local incomplete = false
	for index = 1, MAX_AURAS do
		local ok, aura = readAura(index)
		if not ok then return "blocked", tostring(aura) end
		if not isSecretTable(aura) and aura == nil then break end
		local spellId, matchedBy, secret = matchAura(aura)
		if spellId then
			diag.matchedBy = matchedBy
			return "found", auraInfo(aura, spellId, matchedBy)
		end
		if secret then
			incomplete = true
			diag.secretIdentity = diag.secretIdentity + 1
		end
	end
	if incomplete then
		logOnce("secretIdentity", "an aura's spell ID and name were both secret outside combat; a missing soulstone can't be ruled out then.")
		return "incomplete"
	end
	return "none"
end

---------------------------------------------------------------------------
-- Saving across /reload
---------------------------------------------------------------------------
local function save()
	if not ns.dbLoaded or type(PathPackCharDB) ~= "table" then return end
	if not ss or ss.test then
		PathPackCharDB.soulstone = nil
		return
	end
	local now = GetTime()
	local wall = time()
	PathPackCharDB.soulstone = {
		expiresWall = wall + (ss.expiresAt - now),
		appliedWall = wall - (now - ss.appliedAt),
		caster = ss.caster,
		casterClass = ss.casterClass,
		spellId = ss.spellId,
		savedWall = wall,
	}
end

local function restoreSaved()
	local saved = ns.dbLoaded and type(PathPackCharDB) == "table" and PathPackCharDB.soulstone
	if type(saved) ~= "table" or type(saved.expiresWall) ~= "number" then return false end
	local left = saved.expiresWall - time()
	if left <= 0 or left > DURATION + 5 then
		PathPackCharDB.soulstone = nil
		return false
	end
	local now = GetTime()
	ss = {
		spellId = tonumber(saved.spellId) or SPELL_IDS[1],
		caster = type(saved.caster) == "string" and saved.caster or nil,
		casterClass = type(saved.casterClass) == "string" and saved.casterClass or nil,
		expiresAt = now + left,
		appliedAt = now + left - DURATION,
		confirmed = false,
		how = "saved",
		warned = left <= getWarnSeconds(),
	}
	ss.name = spellName(ss.spellId) or displayName()
	ss.texture = spellTexture(ss.spellId) or defaultTexture()
	log(("restored from the last session: %s left, from %s (unconfirmed until the first aura read)."):format(
		formatClock(left), tostring(ss.caster or "unknown")))
	return true
end

---------------------------------------------------------------------------
-- Toast
---------------------------------------------------------------------------
local TOAST_TOKENS = {
	applied = "buff.good", refreshed = "buff.good", used = "buff.good",
	warning = "buff.warn", expired = "danger", gone = "danger",
}

local SOUNDS = {
	applied = { "ALARM_CLOCK_WARNING_3", "READY_CHECK" },
	refreshed = { "ALARM_CLOCK_WARNING_3", "READY_CHECK" },
	used = { "ALARM_CLOCK_WARNING_3", "READY_CHECK" },
	warning = { "RAID_WARNING" },
	expired = { "UI_RAID_BOSS_WHISPER_WARNING", "RAID_WARNING" },
	gone = { "UI_RAID_BOSS_WHISPER_WARNING", "RAID_WARNING" },
}

local function playAlertSound(kind)
	if not option("sound") or not (PlaySound and SOUNDKIT) then return end
	for _, key in ipairs(SOUNDS[kind] or {}) do
		local id = SOUNDKIT[key]
		if id then
			pcall(PlaySound, id, "Master")
			return
		end
	end
end

local function applyToastTheme()
	if not toast then return end
	toast.bg:SetColorTexture(Theme:Get("panel.background"))
	local token = TOAST_TOKENS[toast.kind] or "panel.border"
	for _, edge in ipairs(toast.edges) do edge:SetColorTexture(Theme:Get(token)) end
	toast.bar:SetColorTexture(Theme:Get(token))
	Theme:ApplyFont(toast.text, "font.primary", 1)
	toast.text:SetTextColor(Theme:Get("text.primary"))
	Theme:ApplyFont(toast.sub, "font.primary", -1)
	toast.sub:SetTextColor(Theme:Get("text.secondary"))
end

local function createToast()
	local f = CreateFrame("Frame", "PathPackSoulstoneToast", UIParent)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetSize(TOAST_W_MIN, TOAST_H)
	f:EnableMouse(false)
	f:Hide()
	f.bg = f:CreateTexture(nil, "BACKGROUND")
	f.bg:SetAllPoints(f)
	f.edges = {}
	for i = 1, 4 do f.edges[i] = f:CreateTexture(nil, "BORDER") end
	f.edges[1]:SetPoint("TOPLEFT"); f.edges[1]:SetPoint("TOPRIGHT"); f.edges[1]:SetHeight(1)
	f.edges[2]:SetPoint("BOTTOMLEFT"); f.edges[2]:SetPoint("BOTTOMRIGHT"); f.edges[2]:SetHeight(1)
	f.edges[3]:SetPoint("TOPLEFT"); f.edges[3]:SetPoint("BOTTOMLEFT"); f.edges[3]:SetWidth(1)
	f.edges[4]:SetPoint("TOPRIGHT"); f.edges[4]:SetPoint("BOTTOMRIGHT"); f.edges[4]:SetWidth(1)
	f.bar = f:CreateTexture(nil, "ARTWORK")
	f.bar:SetPoint("TOPLEFT", 1, -1); f.bar:SetPoint("BOTTOMLEFT", 1, 1); f.bar:SetWidth(3)
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetSize(20, 20)
	f.icon:SetPoint("LEFT", f, "LEFT", 9, 0)
	f.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	f.text = f:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.text, "font.primary", 1)
	f.text:SetJustifyH("LEFT")
	f.sub = f:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.sub, "font.primary", -1)
	f.sub:SetJustifyH("LEFT")
	f:SetScript("OnUpdate", function(self)
		local age = GetTime() - (self.shownAt or 0)
		if age >= TOAST_SHOW + TOAST_FADE then
			self:Hide()
		elseif age > TOAST_SHOW then
			self:SetAlpha(1 - (age - TOAST_SHOW) / TOAST_FADE)
		else
			self:SetAlpha(1)
		end
	end)
	return f
end

local function anchorToast()
	toast:ClearAllPoints()
	if not icon then
		toast:SetPoint("TOP", UIParent, "TOP", 0, -200)
		return
	end
	-- Below the icon, or above it when the icon sits in the lower half of the screen. Works while
	-- the icon is hidden too (its position is still valid).
	local _, y = icon:GetCenter()
	local screenH = UIParent:GetHeight() or 768
	local below = not y or (y * (icon:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)) > screenH / 2
	if below then
		toast:SetPoint("TOP", icon, "BOTTOM", 0, -6)
	else
		toast:SetPoint("BOTTOM", icon, "TOP", 0, 6)
	end
end

-- showToast(kind, text, sub): a themed toast next to the icon; replaces the one showing.
local function showToast(kind, text, sub)
	if not toast then toast = createToast() end
	toast.kind = kind
	applyToastTheme()
	toast.icon:SetTexture((ss and ss.texture) or defaultTexture())
	toast.icon:SetDesaturated(kind == "expired" or kind == "gone")
	toast.text:SetText(text)
	toast.sub:SetText(sub or "")
	toast.text:ClearAllPoints()
	toast.sub:ClearAllPoints()
	if sub and sub ~= "" then
		toast.text:SetPoint("TOPLEFT", toast.icon, "TOPRIGHT", 8, 2)
		toast.sub:SetPoint("TOPLEFT", toast.text, "BOTTOMLEFT", 0, -2)
		toast.sub:Show()
	else
		toast.text:SetPoint("LEFT", toast.icon, "RIGHT", 8, 0)
		toast.sub:Hide()
	end
	local textW = max(toast.text:GetStringWidth() or 0, (sub and sub ~= "") and (toast.sub:GetStringWidth() or 0) or 0)
	toast:SetSize(max(TOAST_W_MIN, ceil(textW) + 9 + 20 + 8 + 12), (sub and sub ~= "") and TOAST_H + 8 or TOAST_H)
	toast:SetScale((getScale() / 100))
	anchorToast()
	toast.shownAt = GetTime()
	toast:SetAlpha(1)
	toast:Show()
end

-- alert(kind, text, sub): honors the alert's switch; logs every alert.
local ALERT_OPTION = {
	applied = "alertApplied", refreshed = "alertApplied",
	warning = "alertWarning",
	expired = "alertExpired",
	used = "alertConsumed", gone = "alertConsumed",
}

local function alert(kind, text, sub)
	diag.lastEvent = { text = text .. ((sub and sub ~= "") and (" (" .. sub .. ")") or ""), at = time() }
	local key = ALERT_OPTION[kind]
	local on = key == nil or option(key)
	log(("alert %s%s: %s%s"):format(kind, on and "" or " (switched off, not shown)", text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""),
		(sub and sub ~= "") and (" / " .. sub) or ""))
	if not on then return end
	showToast(kind, text, sub)
	playAlertSound(kind)
end

---------------------------------------------------------------------------
-- Icon
---------------------------------------------------------------------------
local function borderToken()
	if not ss then return "panel.border" end
	local left = ss.expiresAt - GetTime()
	if left <= getWarnSeconds() then return "buff.warn" end
	return "panel.border"
end

local function render()
	if not icon then return end
	if not ss then
		if icon:IsShown() then
			if GameTooltip:IsOwned(icon) then GameTooltip:Hide() end
			icon:Hide()
		end
		return
	end
	local left = ss.expiresAt - GetTime()
	icon.tex:SetTexture(ss.texture or defaultTexture())
	icon.time:SetText(formatClock(left))
	local token = borderToken()
	if icon.ringToken ~= token then
		icon.ringToken = token
		for _, edge in ipairs(icon.ring) do edge:SetColorTexture(Theme:Get(token)) end
		icon.time:SetTextColor(Theme:Get(token == "buff.warn" and "buff.warn" or "text.primary"))
	end
	icon.unconfirmed:SetShown(not ss.confirmed and not ss.test)
	icon.testTag:SetShown(ss.test and true or false)
	if not icon:IsShown() then icon:Show() end
end

local function applyIconTheme()
	if not icon then return end
	icon:ApplyTheme()
	icon.ringToken = nil
	for _, edge in ipairs(icon.ring) do edge:SetColorTexture(Theme:Get("panel.border")) end
	Theme:ApplyFont(icon.time, "font.primary", 0)
	icon.time:SetTextColor(Theme:Get("text.primary"))
	Theme:ApplyFont(icon.mark, "font.primary", 0)
	icon.mark:SetTextColor(Theme:Get("text.primary"))
	icon.markBg:SetColorTexture(Theme:Get("buff.unknown"))
	Theme:ApplyFont(icon.testText, "font.primary", -3)
	icon.testText:SetTextColor(Theme:Get("accent.on"))
	icon.testBg:SetColorTexture(Theme:Get("accent"))
	render()
end

local function tooltipLine(label, value)
	local sr, sg, sb = Theme:Get("text.secondary")
	local pr, pg, pb = Theme:Get("text.primary")
	GameTooltip:AddDoubleLine(label, value, sr, sg, sb, pr, pg, pb)
end

local function fillTooltip(owner)
	if not owner:TooltipsEnabled() or not ss then return end
	GameTooltip:SetOwner(owner, "ANCHOR_NONE")
	GameTooltip:ClearAllPoints()
	local _, y = owner:GetCenter()
	if y and y * (owner:GetEffectiveScale() or 1) > (UIParent:GetHeight() or 768) * (UIParent:GetEffectiveScale() or 1) / 2 then
		GameTooltip:SetPoint("TOP", owner, "BOTTOM", 0, -4)
	else
		GameTooltip:SetPoint("BOTTOM", owner, "TOP", 0, 4)
	end
	GameTooltip:SetText(ss.name or displayName(), Theme:Get("text.primary"))
	local caster = ss.caster and classColored(ss.caster, ss.casterClass) or "unknown"
	if ss.self then caster = caster .. " (you)" end
	tooltipLine("From", caster)
	tooltipLine("Time left", formatClock(ss.expiresAt - GetTime()))
	tooltipLine("Applied", formatClock(GetTime() - ss.appliedAt) .. " ago")
	local sr, sg, sb = Theme:Get("text.secondary")
	if ss.test then
		GameTooltip:AddLine("Test soulstone from the settings. Click Test again to stop it.", sr, sg, sb, true)
	elseif not ss.confirmed then
		local wr, wg, wb = Theme:Get("buff.warn")
		GameTooltip:AddLine("Unconfirmed - will re-sync after combat.", wr, wg, wb, true)
		local _, reason = auraRestriction()
		if reason then GameTooltip:AddLine("Aura data is restricted (" .. reason .. "); counting down on PathPack's own timer.", sr, sg, sb, true) end
	end
	if not ns.Panel:IsLocked(PANEL_KEY) then GameTooltip:AddLine("Drag to move.", sr, sg, sb) end
	GameTooltip:Show()
end

local function createIcon()
	local f = ns.Panel:Create({
		key = PANEL_KEY,
		name = "PathPackSoulstoneWatchFrame",
		defaultPoint = DEFAULT_POINT,
		strata = "MEDIUM",
	})
	f:SetSize(ICON_SIZE + PAD * 2, ICON_SIZE + PAD * 2 + TEXT_H)
	f.tex = f:CreateTexture(nil, "ARTWORK")
	f.tex:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -PAD)
	f.tex:SetSize(ICON_SIZE, ICON_SIZE)
	f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	-- 2px ring around the icon: the panel border color, the warning color under the threshold.
	f.ring = {}
	for i = 1, 4 do f.ring[i] = f:CreateTexture(nil, "OVERLAY") end
	local t = f.tex
	f.ring[1]:SetPoint("BOTTOMLEFT", t, "TOPLEFT", -2, 0); f.ring[1]:SetPoint("BOTTOMRIGHT", t, "TOPRIGHT", 2, 0); f.ring[1]:SetHeight(2)
	f.ring[2]:SetPoint("TOPLEFT", t, "BOTTOMLEFT", -2, 0); f.ring[2]:SetPoint("TOPRIGHT", t, "BOTTOMRIGHT", 2, 0); f.ring[2]:SetHeight(2)
	f.ring[3]:SetPoint("TOPRIGHT", t, "TOPLEFT", 0, 0); f.ring[3]:SetPoint("BOTTOMRIGHT", t, "BOTTOMLEFT", 0, 0); f.ring[3]:SetWidth(2)
	f.ring[4]:SetPoint("TOPLEFT", t, "TOPRIGHT", 0, 0); f.ring[4]:SetPoint("BOTTOMLEFT", t, "BOTTOMRIGHT", 0, 0); f.ring[4]:SetWidth(2)
	f.time = f:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.time, "font.primary", 0)
	f.time:SetPoint("TOP", t, "BOTTOM", 0, -2)
	f.time:SetJustifyH("CENTER")
	-- "?" = state unconfirmed while aura data is restricted.
	f.unconfirmed = CreateFrame("Frame", nil, f)
	f.unconfirmed:SetSize(13, 13)
	f.unconfirmed:SetPoint("TOPRIGHT", t, "TOPRIGHT", 1, 1)
	f.unconfirmed:SetFrameLevel(f:GetFrameLevel() + 3)
	f.markBg = f.unconfirmed:CreateTexture(nil, "BACKGROUND")
	f.markBg:SetAllPoints(f.unconfirmed)
	f.mark = f.unconfirmed:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.mark, "font.primary", 0)
	f.mark:SetPoint("CENTER", f.unconfirmed, "CENTER", 0, 0)
	f.mark:SetText("?")
	f.unconfirmed:Hide()
	-- "TEST" tag while a test soulstone shows.
	f.testTag = CreateFrame("Frame", nil, f)
	f.testTag:SetSize(26, 10)
	f.testTag:SetPoint("TOPLEFT", t, "TOPLEFT", -1, 1)
	f.testTag:SetFrameLevel(f:GetFrameLevel() + 3)
	f.testBg = f.testTag:CreateTexture(nil, "BACKGROUND")
	f.testBg:SetAllPoints(f.testTag)
	f.testText = f.testTag:CreateFontString(nil, "OVERLAY")
	Theme:ApplyFont(f.testText, "font.primary", -3)
	f.testText:SetPoint("CENTER", f.testTag, "CENTER", 0, 0)
	f.testText:SetText("TEST")
	f.testTag:Hide()
	f:SetScript("OnEnter", fillTooltip)
	f:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return f
end

-- Applies the scale option, keeping the icon where it is on screen.
local function applyScale()
	if not icon then return end
	local newScale = getScale() / 100
	local oldScale = icon:GetScale() or 1
	if math.abs(newScale - oldScale) < 0.001 then return end
	local point, _, relativePoint, x, y = icon:GetPoint(1)
	icon:SetScale(newScale)
	if point then
		icon:ClearAllPoints()
		icon:SetPoint(point, UIParent, relativePoint or point, (x or 0) * oldScale / newScale, (y or 0) * oldScale / newScale)
		local state = ns:GetFrameState(PANEL_KEY)
		if state and state.point then icon:SavePosition() end
	end
end

---------------------------------------------------------------------------
-- Ticker (runs only while something is shown)
---------------------------------------------------------------------------
local tick -- forward

local function ensureTicker()
	if ticker or not ss then return end
	ticker = C_Timer.NewTicker(TICK, function() ns.SafeCall(tick) end)
end

local function stopTicker()
	if ticker then
		ticker:Cancel()
		ticker = nil
	end
end

---------------------------------------------------------------------------
-- State changes
---------------------------------------------------------------------------
local function casterText(info)
	if not info.caster then return nil end
	return classColored(info.caster, info.casterClass) .. (info.self and " (you)" or "")
end

-- A soulstone was seen (scan or payload). how: "aura" | "payload" | "resync".
local function onSeen(info, how)
	local now = GetTime()
	local expiresAt = info.expiresAt
	if not expiresAt then
		-- No readable expiry: the same instance keeps ours; anything new is a fresh application.
		if ss and not ss.test and not info.fresh and (not info.instanceID or info.instanceID == ss.instanceID) then
			expiresAt = ss.expiresAt
		else
			expiresAt = now + DURATION
		end
	elseif expiresAt <= now then
		expiresAt = now + 0.5 -- still listed at its expiry (server lag); about to go
	end
	local alive = safeValue(UnitIsDeadOrGhost, "player") ~= true
	if info.duration and math.abs(info.duration - DURATION) > 1 then
		logOnce("duration:" .. tostring(info.duration), ("the client reports a %ds soulstone (expected %ds); the client's expiry is used."):format(info.duration, DURATION))
	end
	local wasTest = ss and ss.test
	if wasTest then ss = nil end

	if not ss then
		ss = {}
		ss.appliedAt = expiresAt - DURATION
		ss.warned = false -- found with less than the warning time left: warn on the next tick
		local who = casterText(info)
		ss.spellId, ss.name, ss.texture = info.spellId, info.name, info.texture
		ss.caster, ss.casterClass, ss.self = info.caster, info.casterClass, info.self
		ss.expiresAt, ss.instanceID = expiresAt, info.instanceID
		ss.confirmed, ss.confirmedAt, ss.how = true, now, how
		if alive then ss.aliveConfirmedAt = now end
		log(("applied (%s, matched by %s): spell %s, %s left, from %s, instance %s."):format(how, tostring(info.matchedBy or "payload"),
			tostring(info.spellId), formatClock(expiresAt - now), tostring(info.caster or "unknown"), tostring(info.instanceID or "n/a")))
		alert("applied", who and ("Soulstone on you — from " .. who) or "Soulstone on you",
			how == "resync" and "seen after combat" or nil)
	else
		local reapplied = (info.instanceID and ss.instanceID and info.instanceID ~= ss.instanceID)
			or (expiresAt - ss.expiresAt > REFRESH_SLACK)
		ss.spellId, ss.name, ss.texture = info.spellId or ss.spellId, info.name or ss.name, info.texture or ss.texture
		if info.caster then ss.caster, ss.casterClass, ss.self = info.caster, info.casterClass, info.self end
		ss.instanceID = info.instanceID or ss.instanceID
		ss.expiresAt = expiresAt
		ss.confirmed, ss.confirmedAt, ss.how = true, now, how
		if alive then ss.aliveConfirmedAt = now end
		if reapplied then
			ss.appliedAt = expiresAt - DURATION
			ss.warned = false
			local who = casterText(info)
			log(("refreshed (%s): %s left, from %s."):format(how, formatClock(expiresAt - now), tostring(info.caster or "unknown")))
			alert("refreshed", who and ("Soulstone refreshed by " .. who) or "Soulstone refreshed",
				how == "resync" and "seen after combat" or nil)
		end
	end
	save()
	ensureTicker()
	render()
end

-- How did it end? Returns kind, sub (or "pending" while you're dead and it isn't decided yet).
-- A death counts when it came after the last time the soulstone was seen while you were alive, so
-- it works whether the client drops the buff at death or only when the self-res is used.
local function classifyEnd(now)
	local dead = safeValue(UnitIsDeadOrGhost, "player") == true
	local since = (ss.aliveConfirmedAt or ss.appliedAt) - DEATH_SLACK
	local diedSince = death.deadAt ~= nil and death.deadAt >= since
	if diedSince and death.usedAt and death.usedAt >= death.deadAt then return "used" end
	if dead then return "pending" end
	if now >= ss.expiresAt - EXPIRE_SLACK then return "expired" end
	if diedSince then
		-- You died and are alive again (found after the revive, or at a re-sync).
		if death.releasedAt and death.releasedAt >= death.deadAt then return "gone", "you released your spirit" end
		if death.resRequestAt and death.resRequestAt >= death.deadAt then return "gone", "you took another resurrection" end
		return "used"
	end
	return "gone", "removed early"
end

local function finishEnd(kind, sub, detail)
	if kind == "used" then
		alert("used", "Soulstone used — you were resurrected", sub)
	elseif kind == "expired" then
		alert("expired", "Soulstone expired", sub)
	else
		alert("gone", "Soulstone gone", sub)
	end
	log(("ended: %s%s."):format(kind, detail and (" (" .. detail .. ")") or ""))
end

-- The soulstone is gone. by: "aura" (a full scan), "payload", "resync", "timer".
local function onGone(by)
	if not ss then return end
	local now = GetTime()
	if ss.test then
		ss = nil
		save()
		render()
		stopTicker()
		ns:NotifyChanged()
		return
	end
	local kind, sub = classifyEnd(now)
	local ended = ss
	ss = nil
	save()
	render()
	stopTicker()
	if kind == "pending" then
		death.pending = { at = now, spellId = ended.spellId }
		log(("removed while you're dead (%s); waiting to see whether the soulstone is used."):format(by))
		return
	end
	if by == "timer" then
		sub = sub or "aura data restricted; by PathPack's timer"
	elseif by == "resync" and kind ~= "expired" then
		sub = sub and (sub .. ", seen after combat") or "seen after combat"
	end
	finishEnd(kind, sub, "found by " .. by)
end

-- Resolves a soulstone that was removed while you were dead.
local function resolvePending(outcome)
	local pending = death.pending
	if not pending then return end
	death.pending = nil
	if outcome == "revived" then
		if death.usedAt and death.usedAt >= (death.deadAt or 0) then
			finishEnd("used", nil, "self-res call seen")
		elseif death.resRequestAt and death.resRequestAt >= (death.deadAt or 0) then
			finishEnd("gone", "you took another resurrection", "revived after a resurrect request")
		else
			finishEnd("used", nil, "revived in place with no resurrect request (inferred)")
		end
	elseif outcome == "released" then
		finishEnd("gone", "you released your spirit", "released")
	end
end

---------------------------------------------------------------------------
-- Scanning and re-sync
---------------------------------------------------------------------------
local scanPending = false

local function applyScan(result, info, by)
	diag.lastScanResult = result
	if result == "found" then
		onSeen(info, by == "resync" and "resync" or "aura")
	elseif result == "none" then
		if ss and not ss.test then onGone(by == "resync" and "resync" or "aura") end
	elseif result == "incomplete" then
		if ss and not ss.test then ss.confirmed = false end
		render()
	end
end

local function scanNow(by)
	if not running then return end
	local result, info = scanPlayer()
	if result == "blocked" then
		diag.lastScanResult = "blocked (" .. tostring(info) .. ")"
		if ss and not ss.test then ss.confirmed = false end
		render()
		return
	end
	-- A re-sync is "resync" only while something was unconfirmed or we were waiting for one.
	if by == "resync" and not (diag.resyncWanted or (ss and not ss.confirmed)) then by = "aura" end
	applyScan(result, info, by)
	if by == "resync" then
		diag.resyncs = diag.resyncs + 1
		diag.lastResync = time()
		diag.resyncWanted = false
		log(("re-sync after restricted aura data: %s."):format(result))
	end
end

local function scheduleScan()
	if scanPending then return end
	scanPending = true
	C_Timer.After(SCAN_DELAY, function()
		scanPending = false
		ns.SafeCall(scanNow, "aura")
	end)
end

local function scheduleResync(why)
	diag.resyncWanted = diag.resyncWanted or (ss ~= nil) or diag.missedPayload
	for _, delay in ipairs(RESYNC_DELAYS) do
		C_Timer.After(delay, function()
			ns.SafeCall(function()
				if running and not isRestricted() then scanNow("resync") end
			end)
		end)
	end
	log("re-sync scheduled (" .. why .. ").")
end

---------------------------------------------------------------------------
-- UNIT_AURA while aura reads are restricted: use only what the payload says
---------------------------------------------------------------------------
local function recordField(field, status)
	local f = diag.payloadFields[field]
	if not f then
		f = { readable = 0, secret = 0, absent = 0 }
		diag.payloadFields[field] = f
	end
	f[status] = f[status] + 1
	if status == "secret" then
		logOnce("payloadSecret:" .. field, ("UNIT_AURA %s is secret while aura data is restricted."):format(field))
	elseif status == "readable" then
		logOnce("payloadReadable:" .. field, ("UNIT_AURA %s is readable while aura data is restricted."):format(field))
	end
end

-- Plain copy of a payload list, or nil + "secret"/"absent".
local function plainList(list)
	if isSecretTable(list) then return nil, "secret" end
	if list == nil then return nil, "absent" end
	if type(list) ~= "table" then return nil, "secret" end
	local out, secret = {}, false
	local ok = pcall(function()
		for i, v in ipairs(list) do
			if IsSecret(v) then secret = true end
			out[i] = v
		end
	end)
	if not ok or secret then return nil, "secret" end
	return out, "readable"
end

local function containsID(list, id)
	if not id then return false end
	for _, v in ipairs(list) do
		if v == id then return true end
	end
	return false
end

local function processPayload(updateInfo)
	diag.payloadEvents = diag.payloadEvents + 1
	-- On Forever the whole payload is secret in combat (0.6.1): every field is checked with
	-- IsSecret before anything else. Secret = unknown: unconfirmed, own timer, re-sync later.
	local secretInfo = isSecretTable(updateInfo)
	if secretInfo or updateInfo == nil or type(updateInfo) ~= "table" then
		recordField("updateInfo", secretInfo and "secret" or "absent")
		if ss then ss.confirmed = false end
		diag.missedPayload = true
		return
	end
	local full = rawField(updateInfo, "isFullUpdate")
	if IsSecret(full) then
		recordField("isFullUpdate", "secret")
		if ss then ss.confirmed = false end
		diag.missedPayload = true
		return
	end
	if full == true then
		if ss then ss.confirmed = false end
		diag.missedPayload = true
		return
	end

	-- Added auras: a readable soulstone is an application.
	local added, addedStatus = plainList(rawField(updateInfo, "addedAuras"))
	if addedStatus ~= "absent" then recordField("addedAuras", addedStatus) end
	if addedStatus == "secret" then
		diag.missedPayload = true
		if ss then ss.confirmed = false end
	elseif added then
		for _, aura in ipairs(added) do
			local spellId, matchedBy, secret = matchAura(aura)
			if spellId then
				local info = auraInfo(aura, spellId, matchedBy)
				info.fresh = true -- an added aura is a new application
				onSeen(info, "payload")
				if ss then ss.confirmed = info.instanceID ~= nil end
			elseif secret then
				diag.missedPayload = true
				if ss then ss.confirmed = false end -- could be a reapply we can't see
			end
		end
	end

	if not ss then return end

	-- Removed: our instance ID in a readable list means it's gone.
	local removed, removedStatus = plainList(rawField(updateInfo, "removedAuraInstanceIDs"))
	if removedStatus ~= "absent" then
		recordField("removedAuraInstanceIDs", removedStatus)
		diag.payloadRemovals = removedStatus == "readable"
	end
	if removedStatus == "secret" then
		ss.confirmed = false
	elseif removed and containsID(removed, ss.instanceID) then
		onGone("payload")
		return
	end

	-- Updated: our instance ID refreshed (a reapply that kept the instance).
	local updated, updatedStatus = plainList(rawField(updateInfo, "updatedAuraInstanceIDs"))
	if updatedStatus ~= "absent" then recordField("updatedAuraInstanceIDs", updatedStatus) end
	if updatedStatus == "secret" then
		ss.confirmed = false
	elseif updated and containsID(updated, ss.instanceID) then
		onSeen({ spellId = ss.spellId, name = ss.name, texture = ss.texture, instanceID = ss.instanceID,
			expiresAt = GetTime() + DURATION, matchedBy = "payload (refresh)" }, "payload")
		if ss then ss.confirmed = false end -- the caster isn't known until the re-sync
	end
	render()
end

-- Entering restriction: still "confirmed" only if removals were readable in an earlier
-- restricted period and we know our instance ID.
local function onRestrictionStart(why)
	diag.restrictedSince = diag.restrictedSince or GetTime()
	if ss and not ss.test then
		ss.confirmed = (diag.payloadRemovals == true) and ss.instanceID ~= nil
	end
	render()
	logOnce("firstRestriction:" .. why, ("first %s this session: aura reads blocked (%s); C_Secrets.ShouldAurasBeSecret=%s, restriction state Combat=%s Encounter=%s. Own timer + UNIT_AURA payload until it ends."):format(
		why, tostring(select(2, auraRestriction()) or "not blocked yet"), tostring(shouldAurasBeSecret()),
		tostring(restrictionState("Combat")), tostring(restrictionState("Encounter"))))
end

local function onRestrictionEnd(why)
	diag.restrictedSince = nil
	scheduleResync(why)
end

---------------------------------------------------------------------------
-- Ticker body
---------------------------------------------------------------------------
local lastExpiryScan = 0

tick = function()
	if not running or not ss then
		stopTicker()
		render()
		return
	end
	local now = GetTime()
	local left = ss.expiresAt - now
	local warnAt = getWarnSeconds()
	if not ss.warned and left > 0 and left <= warnAt then
		ss.warned = true
		alert("warning", ("Soulstone: %s left"):format(formatClock(warnAt)), ss.test and "test" or nil)
	end
	if left <= 0 then
		if ss.test then
			alert("expired", "Soulstone expired", "test")
			onGone("aura")
			return
		end
		if isRestricted() then
			onGone("timer")
			diag.resyncWanted = true
			return
		end
		-- Readable: the aura scan decides (at most once a second, in case the clocks differ a little).
		if now - lastExpiryScan >= 1 then
			lastExpiryScan = now
			scanNow("aura")
		end
	end
	render()
	if icon and GameTooltip:IsOwned(icon) then fillTooltip(icon) end
end

---------------------------------------------------------------------------
-- Test
---------------------------------------------------------------------------
local function isTesting()
	return ss ~= nil and ss.test == true
end

local function startTest()
	if not running then return end
	if ss and not ss.test then
		log("test not started: a real soulstone is up.")
		return
	end
	local now = GetTime()
	local left = getWarnSeconds() + TEST_EXTRA
	local name = safeValue(UnitName, "player")
	local _, _, classFile = pcall(UnitClass, "player") -- ok, localized name, class file
	ss = {
		spellId = SPELL_IDS[1], name = displayName(), texture = defaultTexture(),
		caster = name, casterClass = (type(classFile) == "string" and not IsSecret(classFile)) and classFile or nil, self = true,
		appliedAt = now + left - DURATION, expiresAt = now + left, confirmed = true, confirmedAt = now,
		how = "test", warned = false, test = true,
	}
	log(("test started: %s left (warning at %s)."):format(formatClock(left), formatClock(getWarnSeconds())))
	alert("applied", "Soulstone on you — from " .. (casterText(ss) or "you"), "test")
	ensureTicker()
	render()
	ns:NotifyChanged()
end

local function stopTest()
	if not isTesting() then return end
	ss = nil
	stopTicker()
	render()
	log("test stopped.")
	ns:NotifyChanged()
end

---------------------------------------------------------------------------
-- Death tracking and self-res hooks
---------------------------------------------------------------------------
local hooked = false

local function selfResOptions()
	local parts = {}
	if C_DeathInfo and type(C_DeathInfo.GetSelfResurrectOptions) == "function" then
		local ok, options = pcall(C_DeathInfo.GetSelfResurrectOptions)
		if ok and type(options) == "table" and not IsSecret(options) then
			for _, o in ipairs(options) do
				local name = getField(o, "name")
				parts[#parts + 1] = tostring(name)
			end
		end
	end
	if type(HasSoulstone) == "function" then
		local text = safeValue(HasSoulstone)
		if text then parts[#parts + 1] = "HasSoulstone: " .. tostring(text) end
	end
	return #parts > 0 and table.concat(parts, ", ") or "none"
end

-- Marks the self-res as used; the revive (PLAYER_ALIVE) or the next scan turns it into the alert.
local function onUsed(source)
	death.usedAt = GetTime()
	log("self-res used (" .. source .. ").")
end

local function installHooks()
	if hooked or type(hooksecurefunc) ~= "function" then return end
	hooked = true
	if type(_G.UseSoulstone) == "function" then
		hooksecurefunc("UseSoulstone", function() ns.SafeCall(onUsed, "UseSoulstone") end)
		diag.hooks[#diag.hooks + 1] = "UseSoulstone"
	end
	if C_DeathInfo and type(C_DeathInfo.UseSelfResurrectOption) == "function" then
		hooksecurefunc(C_DeathInfo, "UseSelfResurrectOption", function() ns.SafeCall(onUsed, "C_DeathInfo.UseSelfResurrectOption") end)
		diag.hooks[#diag.hooks + 1] = "C_DeathInfo.UseSelfResurrectOption"
	end
end

---------------------------------------------------------------------------
-- Login probe: which aura-restriction case applies on this client
---------------------------------------------------------------------------
local function probe()
	local secrets = shouldAurasBeSecret()
	diag.secretsBaseline = secrets
	local hasState = C_RestrictedActions and type(C_RestrictedActions.GetAddOnRestrictionState) == "function"
	local parts = {
		("issecretvalue %s"):format(type(issecretvalue) == "function" and "present" or "missing"),
		("C_Secrets.ShouldAurasBeSecret %s"):format(secrets == nil and "missing" or ("= " .. tostring(secrets) .. " now")),
		("C_RestrictedActions.GetAddOnRestrictionState %s"):format(hasState and ("present (Combat=" .. tostring(restrictionState("Combat"))
			.. ", Encounter=" .. tostring(restrictionState("Encounter")) .. " now)") or "missing"),
		("CVars addonCombatRestrictionsForced=%s addonEncounterRestrictionsForced=%s"):format(
			tostring(cvarBool("addonCombatRestrictionsForced")), tostring(cvarBool("addonEncounterRestrictionsForced"))),
	}
	local restrictedCase = (type(issecretvalue) == "function") or hasState or secrets ~= nil
	diag.probe = restrictedCase
		and "RESTRICTED: this client has secret aura values and blocks aura reads for addons in combat (and encounters); PathPack keeps its own 600s timer, reads UNIT_AURA payloads where plain, shows \"?\" when unsure and re-syncs on PLAYER_REGEN_ENABLED / ENCOUNTER_END."
		or "UNRESTRICTED: no secret-value APIs; auras are read live (the aura guard still skips combat)."
	log("aura restriction probe at login: " .. table.concat(parts, "; ") .. ".")
	log("case: " .. diag.probe)
	if secrets == true then
		log("C_Secrets.ShouldAurasBeSecret() is true out of combat, so it isn't used as a block signal on this client.")
	end
	local names = {}
	for name, id in pairs(soulstoneNames()) do names[#names + 1] = ("%s (%d)"):format(name, id) end
	table.sort(names)
	local useNames = {}
	for _, id in ipairs(USE_SPELL_IDS) do useNames[#useNames + 1] = ("%d %s"):format(id, tostring(spellName(id) or "?")) end
	log(("watching spell IDs %s; name fallback: %s; self-res spells: %s; hooks: %s; ADDON_RESTRICTION_STATE_CHANGED %s."):format(
		table.concat(SPELL_IDS, ", "), #names > 0 and table.concat(names, ", ") or "names not cached yet",
		table.concat(useNames, ", "), #diag.hooks > 0 and table.concat(diag.hooks, ", ") or "none (inferring use from the revive)",
		diag.restrictionEvent and "registered" or "not available"))
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local EVENTS = {
	"PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
	"ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST",
	"RESURRECT_REQUEST", "PLAYER_LOGOUT",
}

eventFrame:SetScript("OnEvent", ns.Protect(function(_, event, ...)
	if not running then return end
	if event == "UNIT_AURA" then
		local unit, updateInfo = ...
		if IsSecret(unit) or unit ~= "player" then return end
		if isRestricted() then
			processPayload(updateInfo)
		else
			scheduleScan()
		end
	elseif event == "PLAYER_ENTERING_WORLD" then
		if not isRestricted() then scheduleScan() end
	elseif event == "PLAYER_REGEN_DISABLED" then
		onRestrictionStart("combat")
	elseif event == "PLAYER_REGEN_ENABLED" then
		onRestrictionEnd("combat ended")
	elseif event == "ENCOUNTER_START" then
		local _, encounterName = ...
		diag.encounter = true
		diag.encounterName = plain(encounterName)
		onRestrictionStart("encounter")
	elseif event == "ENCOUNTER_END" then
		diag.encounter = false
		onRestrictionEnd("encounter ended")
	elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
		if isRestricted() then
			onRestrictionStart("restriction change")
		else
			onRestrictionEnd("restriction lifted")
		end
	elseif event == "PLAYER_DEAD" then
		death.deadAt = GetTime()
		death.usedAt, death.releasedAt, death.resRequestAt = nil, nil, nil
		log(("you died%s; self-res options: %s."):format(ss and (" with a soulstone up (" .. formatClock(ss.expiresAt - GetTime()) .. " left)") or "",
			selfResOptions()))
		if ss and not isRestricted() then C_Timer.After(0.3, function() ns.SafeCall(scanNow, "aura") end) end
	elseif event == "RESURRECT_REQUEST" then
		death.resRequestAt = GetTime()
	elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
		local ghost = safeValue(UnitIsGhost, "player") == true
		local dead = safeValue(UnitIsDeadOrGhost, "player") == true
		if ghost then
			death.releasedAt = GetTime()
			resolvePending("released")
		elseif not dead then
			if event == "PLAYER_UNGHOST" then
				resolvePending("released")
			else
				resolvePending("revived")
			end
		end
		if not isRestricted() then scheduleScan() end
	elseif event == "PLAYER_LOGOUT" then
		save()
	end
end))

Theme:OnChanged(function()
	applyIconTheme()
	applyToastTheme()
end)

---------------------------------------------------------------------------
-- Status
---------------------------------------------------------------------------
local function soulstoneLine()
	if not running then return "Soulstone: watch off" end
	if death.pending then return "Soulstone: removed while you're dead; waiting to see whether it's used" end
	if not ss then return "Soulstone: none" end
	local left = formatClock(ss.expiresAt - GetTime())
	local caster = ss.caster or "unknown caster"
	if ss.test then return ("Soulstone: TEST, %s left"):format(left) end
	if ss.confirmed then
		return ("Soulstone: active, %s left, from %s, |cff40ff40confirmed|r (%s, %ds ago)"):format(left, caster, tostring(ss.how),
			floor(GetTime() - (ss.confirmedAt or GetTime())))
	end
	return ("Soulstone: active, ~%s left by own timer, from %s, |cffffd100unconfirmed|r (will re-sync after combat)"):format(left, caster)
end

local function getStatus()
	local lines = { soulstoneLine() }
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
	local restricted, reason = auraRestriction()
	add("Aura data now: %s", restricted and ("|cffffd100restricted|r (" .. tostring(reason) .. ")") or "readable")
	add("Restriction case on this client: %s", tostring(diag.probe or "not probed yet"))
	add("Detection: spell IDs %s, name fallback %s; last match by %s", table.concat(SPELL_IDS, ", "),
		namesReady and "ready" or "not cached yet", tostring(diag.matchedBy or "none yet"))
	add("Scans: %d (%d blocked), last result %s; secret aura identities seen: %d", diag.scans, diag.blockedScans,
		tostring(diag.lastScanResult), diag.secretIdentity)
	local fields = {}
	for field, f in pairs(diag.payloadFields) do
		fields[#fields + 1] = ("%s %d readable/%d secret"):format(field, f.readable, f.secret)
	end
	table.sort(fields)
	add("Restricted UNIT_AURA payloads: %d events%s", diag.payloadEvents, #fields > 0 and ("; " .. table.concat(fields, "; ")) or "")
	add("Re-syncs after combat/encounters: %d%s", diag.resyncs, diag.lastResync and (", last at " .. date("%H:%M:%S", diag.lastResync)) or "")
	add("Self-res hooks: %s", #diag.hooks > 0 and table.concat(diag.hooks, ", ") or "none (use is inferred from a revive in place)")
	if diag.lastEvent then add("Last alert: %s at %s", diag.lastEvent.text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), date("%H:%M:%S", diag.lastEvent.at)) end
	local on = {}
	for _, key in ipairs({ "alertApplied", "alertWarning", "alertExpired", "alertConsumed", "sound" }) do
		on[#on + 1] = key .. (option(key) and "+" or "-")
	end
	add("Options: %s; warning at %s; icon scale %d%%; %s", table.concat(on, " "), formatClock(getWarnSeconds()), getScale(),
		ns.Panel:IsLocked(PANEL_KEY) and "locked" or "unlocked")
	local state = ns:GetFrameState(PANEL_KEY)
	if state and state.point then
		add("Icon position: saved (%s, %.0f, %.0f)", tostring(state.point), state.x or 0, state.y or 0)
	else
		add("Icon position: default")
	end
	return lines
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local function onEnable()
	running = true
	if not icon then icon = createIcon() end
	icon:SetScale(getScale() / 100)
	icon:RestorePosition()
	applyIconTheme()
	installHooks()
	for _, event in ipairs(EVENTS) do PathPack.SafeRegisterEvent(eventFrame, event) end
	PathPack.SafeRegisterEvent(eventFrame, "UNIT_AURA", "player")
	diag.restrictionEvent = PathPack.SafeRegisterEvent(eventFrame, "ADDON_RESTRICTION_STATE_CHANGED")
	diag.encounter = false
	if not ss then restoreSaved() end
	if not logged.probe then
		logged.probe = true
		-- A moment after login, so the spell cache and the restriction state have settled.
		C_Timer.After(2, function() ns.SafeCall(probe) end)
	end
	if isRestricted() then
		onRestrictionStart("reload in combat")
	else
		scheduleScan()
	end
	ensureTicker()
	render()
end

local function onDisable()
	save()
	running = false
	eventFrame:UnregisterAllEvents()
	stopTicker()
	ss = nil -- picked up again from the aura (or the save) when switched back on
	death.pending = nil
	if icon then
		if GameTooltip:IsOwned(icon) then GameTooltip:Hide() end
		icon:Hide()
	end
	if toast then toast:Hide() end
end

---------------------------------------------------------------------------
-- Settings page section (pageExtra): warning time, icon scale, lock, test, reset
---------------------------------------------------------------------------
local function sliderRow(sec, kit, label, sub, minV, maxV, step, format, onChange, tooltip)
	local row = CreateFrame("Frame", nil, sec)
	row:SetHeight(40)
	row.label = kit.newText(row, 12, "text.primary")
	row.label:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -6)
	row.label:SetText(label)
	row.sub = kit.newText(row, 11, "text.secondary")
	row.sub:SetPoint("TOPLEFT", row.label, "BOTTOMLEFT", 0, -4)
	row.sub:SetText(sub)
	row.value = kit.newText(row, 12, "text.primary")
	row.value:SetJustifyH("RIGHT")
	row.value:SetWidth(44)
	row.value:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.format = format
	row.slider = kit.createSlider(row, 120, minV, maxV, step, function(value)
		onChange(value)
		row.value:SetText(format(value))
	end)
	row.slider:SetPoint("RIGHT", row.value, "LEFT", -8, 0)
	row.slider:SetScript("OnEnter", function(self) kit.showTooltip(self, label, tooltip()) end)
	row.slider:SetScript("OnLeave", function() kit.hideTooltip() end)
	row.line = kit.colorTex(row:CreateTexture(nil, "BACKGROUND"), "row.line")
	row.line:SetPoint("BOTTOMLEFT"); row.line:SetPoint("BOTTOMRIGHT"); row.line:SetHeight(1)
	return row
end

local function buildSettings(page, kit)
	local sec = CreateFrame("Frame", nil, page)
	sec:SetHeight(18 + 14 + 40 + 18 + 14 + 40 + 40 + 8 + 20 + 4)

	sec.alertLabel = kit.newText(sec, 10, "text.secondary")
	sec.alertLabel:SetPoint("TOPLEFT", sec, "TOPLEFT", 0, -18)
	sec.alertLabel:SetText("WARNING TIME")

	sec.warn = sliderRow(sec, kit, "Warning time", "The warning alert fires at this much time left",
		WARN_MIN, WARN_MAX, WARN_STEP, formatClock,
		function(value)
			ns:SetOption(MODULE_ID, FEATURE_ID, "warnSeconds", value)
			if ss and (ss.expiresAt - GetTime()) > value then ss.warned = false end
			render()
		end,
		function() return ("%s left. 0:15 to 3:00, saved per character."):format(formatClock(getWarnSeconds())) end)
	sec.warn:SetPoint("TOPLEFT", sec.alertLabel, "BOTTOMLEFT", 0, -4)
	sec.warn:SetPoint("RIGHT", sec, "RIGHT", 0, 0)

	sec.iconLabel = kit.newText(sec, 10, "text.secondary")
	sec.iconLabel:SetPoint("TOPLEFT", sec.warn, "BOTTOMLEFT", 0, -18)
	sec.iconLabel:SetText("ICON")

	sec.scale = sliderRow(sec, kit, "Icon scale", "Size of the soulstone icon and its alerts",
		SCALE_MIN, SCALE_MAX, SCALE_STEP, function(v) return ("%d%%"):format(v) end,
		function(value)
			ns:SetOption(MODULE_ID, FEATURE_ID, "scale", value)
			applyScale()
		end,
		function() return ("%d%%. 50%% to 200%%, saved per character."):format(getScale()) end)
	sec.scale:SetPoint("TOPLEFT", sec.iconLabel, "BOTTOMLEFT", 0, -4)
	sec.scale:SetPoint("RIGHT", sec, "RIGHT", 0, 0)

	sec.lock = kit.newSwitchRow(sec, "Lock icon", "Same as Lock for Soulstone Watch on the Windows page", function(on)
		ns.Panel:SetLocked(PANEL_KEY, on)
	end)
	sec.lock:SetPoint("TOPLEFT", sec.scale, "BOTTOMLEFT", 0, 0)
	sec.lock:SetPoint("RIGHT", sec, "RIGHT", 0, 0)

	sec.test = kit.createButton(sec, "Test", 90, 20, {
		tooltip = { "Test", "Shows a fake soulstone (with its alerts) so you can position the icon. Click again to stop." },
	})
	sec.test:SetPoint("TOPLEFT", sec.lock, "BOTTOMLEFT", 0, -8)
	sec.test:SetScript("OnClick", function()
		if isTesting() then stopTest() else startTest() end
		sec:Refresh(sec.available, sec.enabled)
	end)
	sec.reset = kit.createButton(sec, "Reset position", 110, 20, {
		tooltip = { "Reset position", "Moves the soulstone icon back to its default spot." },
	})
	sec.reset:SetPoint("LEFT", sec.test, "RIGHT", 8, 0)
	sec.reset:SetScript("OnClick", function() ns.Panel:ResetPosition(PANEL_KEY) end)
	sec.note = kit.newText(sec, 11, "text.secondary")
	sec.note:SetPoint("LEFT", sec.reset, "RIGHT", 10, 0)

	sec.Refresh = function(self, available, enabled)
		self.available, self.enabled = available, enabled
		local on = available and enabled
		self.warn.slider:SetValueSilently(getWarnSeconds())
		self.warn.value:SetText(formatClock(getWarnSeconds()))
		self.scale.slider:SetValueSilently(getScale())
		self.scale.value:SetText(("%d%%"):format(getScale()))
		self.lock.switch:SetChecked(ns.Panel:IsLocked(PANEL_KEY))
		self.lock.switch:SetSwitchEnabled(on)
		self.warn:SetAlpha(on and 1 or 0.6)
		self.scale:SetAlpha(on and 1 or 0.6)
		self.lock:SetAlpha(on and 1 or 0.6)
		local real = ss ~= nil and not ss.test
		self.test.text:SetText(isTesting() and "Stop test" or "Test")
		self.test:SetEnabled(on and not real)
		self.test:SetAlpha((on and not real) and 1 or 0.5)
		self.reset:SetAlpha(on and 1 or 0.6)
		self.note:SetText(real and "A real Soulstone is up." or (not on and "Turn Soulstone Watch on to test." or ""))
	end
	return sec
end

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Soulstone Watch",
	description = "A small icon while a Soulstone is on you: time left, the warlock who cast it (hover), and a warning color near the end. Toast alerts when it's applied or refreshed, near the end, when it expires, and when it's used or gone. Works in combat on its own 10-minute timer and re-syncs after combat.",
	defaultEnabled = true,
	options = {
		{ key = "alertApplied", label = "Applied alert", sub = "\"Soulstone on you — from <Warlock>\", also on a refresh", default = true },
		{ key = "alertWarning", label = "Warning alert", sub = "\"Soulstone: 1:00 left\", at the warning time below", default = true },
		{ key = "alertExpired", label = "Expired alert", sub = "\"Soulstone expired\"", default = true },
		{ key = "alertConsumed", label = "Used / gone alert", sub = "\"Soulstone used\" after a soulstone res; \"Soulstone gone\" otherwise", default = true },
		{ key = "sound", label = "Alert sound", sub = "Play a sound with each alert", default = true },
	},
	pageExtra = buildSettings,
	info = "Aura data is restricted in combat and encounters on this client. Soulstone Watch then counts down on its own timer (10 minutes from the last application), shows a small \"?\" when it can't confirm the soulstone, and re-reads the real aura when combat or the encounter ends.",
	OnEnable = onEnable,
	OnDisable = onDisable,
	GetStatus = getStatus,
})

ns.Panel:Describe(PANEL_KEY, {
	title = "Soulstone Watch",
	order = 45,
	isShown = function() return PathPack:IsFeatureEnabled(MODULE_ID, FEATURE_ID) end,
	setShown = function(show) PathPack:SetFeatureEnabled(MODULE_ID, FEATURE_ID, show) end,
})

-- Read-only view for other core code and tests (internal).
ns.SoulstoneWatch = {
	GetState = function() return ss end,
	IsRestricted = isRestricted,
	SpellIDs = SPELL_IDS,
	StartTest = startTest,
	StopTest = stopTest,
}
