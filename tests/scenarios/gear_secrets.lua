-- PathPack - Gear Player.lua with secret stats in combat. PLAYER_PATH=<file> runs another copy of Player.lua.
-- Run: node tools/run.js mocks/generic.lua scenarios/gear_secrets.lua
local T = _G.T
local check = T.check
local rawtype = type
local secretMT = getmetatable(T.secret())
local function isSecretRaw(v) return rawtype(v) == "table" and getmetatable(v) == secretMT end
issecretvalue = isSecretRaw
issecrettable = isSecretRaw
type = function(v) if isSecretRaw(v) then return "number" end return rawtype(v) end -- like Forever

local handlers = {}
local logs = {}
local ns = {
	SafeCall = function(fn, ...) return pcall(fn, ...) end,
	PlayerClass = function() return "PRIEST" end,
	LogOnce = function(key, text) logs[#logs + 1] = text end,
	Log = function(text) logs[#logs + 1] = text end,
}
function ns:On(event, fn) handlers[event] = handlers[event] or {}; table.insert(handlers[event], fn) end
local function fire(event, ...) for _, fn in ipairs(handlers[event] or {}) do fn(event, ...) end end

local secretStats = false
local function stat(v) if secretStats then return T.secret() end return v end
function UnitLevel() return stat(60) end
function UnitStat(_, i) return stat(100), stat(100 + i) end
function UnitArmor() return stat(500), stat(520) end
function UnitPowerMax() return stat(5000) end
function UnitHealthMax() return stat(4000) end
function GetSpellBonusHealing() return stat(800) end
function GetSpellBonusDamage(s) return stat(300 + s) end
function GetManaRegen() return stat(10), stat(3) end
function GetManaRegenFromSpirit() return stat(8) end
function GetSpellCritChance() return stat(5.5) end
function GetCombatRating() return stat(20) end
function GetCombatRatingBonus() return stat(1.5) end
function GetSpellHitModifier() return stat(2) end
function UnitSpellHaste() return stat(1) end
function GetSpellCritChanceFromStat(_, amount) return stat(0.01) end

LOAD_FILE(REPO .. "/PathPack-Gear/Data/Ratings.lua", ns, "PathPack-Gear")
LOAD_FILE(PLAYER_PATH or REPO .. "/PathPack-Gear/Core/Player.lua", ns, "PathPack-Gear")
local Player = ns.Player

print("1. No snapshot yet, stats secret in combat: no line, no error")
secretStats = true
fire("PLAYER_REGEN_DISABLED")
T.lockdown = true
local ok, snap, cached = pcall(Player.Get)
check(ok, "no error: " .. tostring(snap))
check(ok and snap == nil, "nil snapshot (tooltip skips the % line)")

print("2. Out of combat: refreshed on PLAYER_REGEN_ENABLED")
secretStats = false
T.lockdown = false
fire("PLAYER_REGEN_ENABLED")
T.advance(0.6)
local builds = Player.Builds()
check(builds == 1, "snapshot built after combat (builds " .. builds .. ")")
snap, cached = Player.Get()
check(snap and not cached and snap.v.intellect == 104, "plain snapshot, not cached")

print("3. In combat, stats change: cached snapshot, no reads")
secretStats = true
fire("PLAYER_REGEN_DISABLED")
T.lockdown = true
fire("UNIT_AURA", "player")
local ok2, s2, c2 = pcall(Player.Get)
check(ok2 and s2 == snap and c2 == true, "cached last good snapshot")
check(Player.Builds() == builds, "no rebuild in combat")

print("4. Out of combat but stats still secret: keep the last good one")
T.lockdown = false
fire("PLAYER_REGEN_ENABLED")
T.advance(0.6)
local ok3, s3, c3 = pcall(Player.Get)
check(ok3 and s3 == snap and c3 == true, "secret build discarded, cached returned")
check(Player.SecretText():find("UnitStat") ~= nil, "status names the secret APIs: " .. Player.SecretText())
local lines = {}
local ok4 = pcall(Player.DumpLines, function(fmt, ...) lines[#lines + 1] = fmt:format(...) end)
check(ok4 and lines[1]:find("cached") ~= nil, "dump says cached")

print("5. Stats readable again: fresh snapshot")
secretStats = false
fire("PLAYER_EQUIPMENT_CHANGED")
T.advance(0.6)
local s5, c5 = Player.Get()
check(s5 ~= snap and not c5, "rebuilt")

type = rawtype
print(("\n%d passed, %d failed"):format(T.passes, T.failures))
if T.failures > 0 then error("FAILURES") end
