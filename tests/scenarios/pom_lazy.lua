-- PoM click casting when the client creates slot buttons lazily (first time the aura shows), possibly
-- in combat. Run: node tools/run.js mocks/pom.lua scenarios/pom_lazy.lua [LOCKCHILDREN=1]
-- LOCKCHILDREN=1: a locked slot also refuses new children (then the late attach must fail cleanly).
local T = _G.T
local check = T.check
T.lazySlots = true
T.lockChildren = LOCKCHILDREN == "1"
local ns = { ok = true, MODULE_ID = "Priest", PathPack = _G.PathPack }
LOAD_FILE(REPO .. "/PathPack-Priest/Features/PrayerOfMending.lua", ns)
local api = ns.PoMTracker
local C = api.Click
local function setOpt(k, v) PathPack:SetFeatureOption("Priest", "pomTracker", k, v) end
T.units.party1 = { name = "Tanky", class = "WARRIOR" }
T.known[33076] = true
T.known[139] = true
T.options.clickCast = true
T.enable()
T.advance(0.5)
check(#C.buttons == 0, "lazy: no slot buttons yet, so no secure buttons")
T.fire("PLAYER_REGEN_DISABLED"); T.lockdown = true; T.auraBlocked = true
T.setHolder("party1") -- slot created now, in combat
check(C.createdInCombat == 1, "created in combat counted")
check(#T.blocked == 0, "no secure frame created in combat")
local f, cast = T.click()
check(cast == nil, "no click button on a slot created in combat")
check(C.pending, "attach queued for after combat")
T.lockdown = false; T.auraBlocked = false; T.fire("PLAYER_REGEN_ENABLED")
T.advance(0.5)
f, cast = T.click()
if T.lockChildren then
	check(cast == nil and C.attachErr ~= nil, "locked slot refuses a late child: recorded (" .. tostring(C.attachErr) .. ")")
else
	check(cast and cast.unit == "party1" and cast.spell == 139, "late attach after combat: click casts on party1")
end
for _, l in ipairs(T.feature.GetStatus()) do if l:find("Secure buttons") or l:find("Notes:") then print("   " .. l) end end
print(("\n%d passed, %d failed"):format(T.passes, T.failures))
