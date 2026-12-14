-- PoM click casting: 0.8.0 settings ("clickRenew", "renewRank" = a Renew spell ID) move to 0.8.1's
-- master switch and the left button. Run: node tools/run.js mocks/pom.lua scenarios/pom_migrate.lua
local T = _G.T
local check = T.check
local ns = { ok = true, MODULE_ID = "Priest", PathPack = _G.PathPack }
LOAD_FILE(REPO .. "/PathPack-Priest/Features/PrayerOfMending.lua", ns)
local api = ns.PoMTracker
local S = api.Spells
T.known[33076] = true
for _, id in ipairs({ 139, 6074, 6075, 2061 }) do T.known[id] = true end

print("1. 0.8.0: Click to Renew on, Renew rank 2 (6074) chosen")
T.options.clickRenew = true
T.options.renewRank = 6074
T.enable()
T.advance(0.5)
check(T.options.clickCast == true, "clickRenew -> clickCast on")
check(T.options.clickBindings and T.options.clickBindings.left.spell == "renew" and T.options.clickBindings.left.rank == 2, "renewRank 6074 -> left Renew rank 2")
check(T.options.clickBindings.middle.spell == "flashHeal" and T.options.clickBindings.middle.rank == 0, "middle keeps its default")
check(T.options.clickBindings.right.spell == "flashHeal" and T.options.clickBindings.right.rank == 1, "right keeps its default")
check(T.options.clickRenew == nil and T.options.renewRank == nil, "old keys cleared")
check(S.bound.left.id == 6074, "left resolves to 6074")
check(S.bound.middle.id == 2061 and S.bound.right.id == 2061, "Flash Heal rank 1 is the only one known")

print("2. Runs once: a later change isn't overwritten")
T.options.clickCast = false
T.options.clickRenew = true
api.Migrate()
check(T.options.clickCast == false, "not migrated again")

print("3. 0.8.0 with the defaults (off, highest): nothing saved but the flag")
for k in pairs(T.options) do T.options[k] = nil end
T.options.clickRenew = false
T.options.renewRank = 0
api.Migrate()
check(T.options.clickCast == nil and T.options.clickBindings == nil and T.options.clickMigrated == true, "defaults stay defaults")

print(("\n%d passed, %d failed"):format(T.passes, T.failures))
