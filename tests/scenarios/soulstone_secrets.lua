-- Soulstone Watch in combat with a fully secret UNIT_AURA payload (Forever). SS_PATH=<file> runs another copy.
-- Run: node tools/run.js mocks/generic.lua scenarios/soulstone_secrets.lua
UIParent = CreateFrame("Frame")
function UnitIsDeadOrGhost() return false end
function UnitIsGhost() return false end
date = function(f, t) return os.date(f, t and math.floor(t)) end
local T = _G.T
local check = T.check
local PathPack = _G.PathPack
PathPack.Theme.Get = function(_, token) if token == "font.primary" then return "f", 12, "" end return 0.5, 0.5, 0.5, 1 end
function PathPack:DebugLog(_, msg) T.debug[#T.debug + 1] = msg end
function PathPack:IsFeatureEnabled() return true end
function PathPack:SetFeatureEnabled() end
PathPackCharDB = {}
T.auras = {}

local combat = false
local ns = {
	PathPack = PathPack, GENERAL_MODULE_ID = "General", dbLoaded = true,
	SafeCall = function(fn, ...) return true, fn(...) end,
	Protect = function(fn) return fn end,
	Panel = PathPack.Panel,
}
function ns:GetOption() return nil end
function ns:SetOption() end
function ns:GetFrameState() return {} end
function ns:NotifyChanged() end
ns.Buffs = {
	CanReadAuras = function() return not combat end,
	InCombat = function() return combat end,
	HasAuraApi = function(name) return name == "GetAuraDataByIndex" end,
	AuraCall = function(_, unit, index, filter)
		if combat then return false, "blocked" end
		return true, C_UnitAuras.GetAuraDataByIndex(unit, index, filter)
	end,
	ClassColor = function() return 1, 1, 1 end,
}
LOAD_FILE(SS_PATH or REPO .. "/PathPack/Features/SoulstoneWatch.lua", ns, "PathPack")
T.feature.OnEnable(T.feature)
-- A soulstone on the player, read out of combat.
T.auras.player = { { name = "Soulstone Resurrection", spellId = 20765, sourceUnit = "player", expirationTime = T.now + 600, duration = 600, auraInstanceID = 77 } }
T.advance(0.5)
local ss = ns.SoulstoneWatch.GetState()
check(ss ~= nil and ss.confirmed, "soulstone found out of combat")

combat = true
T.fire("PLAYER_REGEN_DISABLED")
local payload = { addedAuras = T.secret(), removedAuraInstanceIDs = T.secret(), updatedAuraInstanceIDs = T.secret(), isFullUpdate = T.secret() }
local ok, err = pcall(function()
	for _ = 1, 500 do T.fire("UNIT_AURA", "player", payload) end
	T.fire("UNIT_AURA", "player", T.secret())
	T.fire("UNIT_AURA", "player", nil)
end)
check(ok, "no error on secret payloads: " .. tostring(err))
ss = ns.SoulstoneWatch.GetState()
check(ss ~= nil and not ss.confirmed, "unconfirmed while the payload is secret")
T.advance(5)
check(ns.SoulstoneWatch.GetState() ~= nil, "own timer keeps it")
combat = false
T.fire("PLAYER_REGEN_ENABLED")
T.advance(1.5)
ss = ns.SoulstoneWatch.GetState()
check(ss ~= nil and ss.confirmed, "re-synced after combat")
local lines = T.feature.GetStatus(T.feature)
for _, l in ipairs(lines) do if l:find("payload") then print("    " .. l) end end
print(("\n%d passed, %d failed"):format(T.passes, T.failures))
if T.failures > 0 then error("FAILURES") end
