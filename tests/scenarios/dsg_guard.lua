-- Dark Sacrifice Guard on the shared self-damage guard engine (0.9.0): grays out at health <= drain
-- on Blizzard and LibActionButton (ElvUI) bars, health stays secret, status and debug line text.
-- Run: node tools/run.js mocks/guard.lua scenarios/dsg_guard.lua
-- DSG_OLD=<file> loads a standalone pre-0.9.0 DarkSacrificeGuard.lua instead of engine + definition,
-- to compare transcripts (the TRANSCRIPT lines) between the two.
local T = _G.T
local check = T.check
local PathPack = _G.PathPack

T.features = {}
local register = PathPack.RegisterFeature
function PathPack:RegisterFeature(m, def) T.features[def.id] = def; return register(self, m, def) end

local DS = 1277326
T.spells[DS] = "Dark Sacrifice"
T.desc[DS] = "Drains 360 health over 15 sec."
T.known[DS] = true
T.actions[1] = { "spell", DS }
T.actions[2] = { "spell", 2050 }
local b1 = T.blizzardButton(1)
local b2 = T.blizzardButton(2)
local ELV = "LibActionButton-1.0-ElvUI"
local lab = T.labButton(ELV, "ElvUI_Bar1Button3", DS)
local labHidden = T.labButton(ELV, "ElvUI_Bar2Button1", DS)
labHidden:Hide()

local ns = { ok = true, PathPack = PathPack, MODULE_ID = "Priest" }
if DSG_OLD then
	LOAD_FILE(DSG_OLD, ns)
else
	LOAD_FILE(REPO .. "/PathPack-Priest/Core/SelfDamageGuard.lua", ns)
	LOAD_FILE(REPO .. "/PathPack-Priest/Features/DarkSacrificeGuard.lua", ns)
end
local f = T.features.darkSacrificeGuard
check(f ~= nil, "feature registered as darkSacrificeGuard (saved setting key unchanged)")
check(f.defaultEnabled == true and f.name == "Dark Sacrifice Guard", "same name and default")

local function gray() return { b1 = T.isGray(b1), b2 = T.isGray(b2), lab = T.isGray(lab), hidden = T.isGray(labHidden) } end
local function snap(label)
	local g = gray()
	print(("  TRANSCRIPT %s: b1=%s b2=%s lab=%s labHidden=%s"):format(label, tostring(g.b1), tostring(g.b2), tostring(g.lab), tostring(g.hidden)))
	return g
end

check(f.isAvailable(f) == true, "learned")
T.hp = 1000
local g
local ok, err = pcall(function()
	f.OnEnable(f)
	T.advance(0.1)
	g = snap("hp1000")
	check(not g.b1 and not g.lab, "full health: nothing grayed")
	T.setHealth(361); g = snap("hp361")
	check(not g.b1 and not g.lab, "361 > 360 drain: not grayed")
	check(T.barValueIsSecret(b1) == true, "bar value is the secret health, passed straight through")
	T.setHealth(360); g = snap("hp360")
	check(g.b1 and g.lab and g.hidden and not g.b2, "360 <= drain: grayed on Blizzard, ElvUI and hidden ElvUI bars only")
	T.lockdown = true
	T.setHealth(50); g = snap("combat hp50")
	check(g.b1 and g.lab, "in combat: still grayed")
	T.setHealth(900); g = snap("combat hp900")
	check(not g.b1 and not g.lab, "in combat: un-grays on heal")
	T.lockdown = false
	T.actions[1] = { "spell", 2050 }
	T.actions[2] = { "spell", DS }
	T.fire("ACTIONBAR_SLOT_CHANGED", 1)
	T.advance(0.1)
	T.setHealth(200); g = snap("moved hp200")
	check(not g.b1 and g.b2, "follows the spell to another slot")
	T.actions[1] = { "macro", 5 }
	T.macroSpell[5] = DS
	T.fire("UPDATE_MACROS")
	T.advance(0.1)
	g = snap("macro hp200")
	check(g.b1, "macro casting Dark Sacrifice is grayed")
	lab.spellID = 2050
	T.libs[ELV].fire("OnButtonContentsChanged")
	T.advance(0.1)
	g = snap("lab swapped")
	check(not g.lab and g.hidden, "LAB button swapped to another spell: un-grayed")
	T.advance(11)
end)
check(ok, "no error with secret health: " .. tostring(err))

for _, line in ipairs(T.debug) do print("  TRANSCRIPT debug: " .. line) end
local lines = f.GetStatus(f)
for _, line in ipairs(lines) do print("  TRANSCRIPT status: " .. line) end
local expected = {
	"Learned: |cff40ff40yes|r (the guard can run)",
	"Spell resolved: yes, ID 1277326 (by spell ID)",
	"Spell known: yes (IsPlayerSpell)",
	"Tooltip: \"Drains 360 health over 15 sec.\"",
	"Parsed drain: 360 health",
	"Current HP: secret (compared by the client)",
}
for i, want in ipairs(expected) do check(lines[i] == want, "status line " .. i .. ": " .. tostring(lines[i])) end
check(lines[#lines] == "State: |cff40ff40active|r", "status: active")
check(T.debug[1] == "Dark Sacrifice: spell 1277326 (by spell ID), known: yes, IsPlayerSpell. Tooltip: \"Drains 360 health over 15 sec.\". Parsed drain: 360 health.",
	"one-time debug line unchanged: " .. tostring(T.debug[1]))

f.OnDisable(f)
g = snap("disabled")
check(not g.b1 and not g.b2 and not g.hidden, "disabled: every overlay hidden")

-- Parser (new layout only: the old file kept it private).
if not DSG_OLD then
	local P = ns.DarkSacrificeGuard.Parse
	local function flat(text) local th = ns.DarkSacrificeGuard.Threshold(P(text)); return th and th.value end
	check(flat("Drains 24 health every 3 sec for 15 sec.") == 120, "every-N-sec drain")
	check(flat("Drains 24 health per second for 15 sec.") == 360, "per-second drain")
	check(flat("Drains 1,200 health over 15 sec.") == 1200, "thousands separator")
	check(flat("Drains 20% of your maximum health over 15 sec.") == nil, "percent drain stays unsupported (as before)")
end

print(("\n%d passed, %d failed"):format(T.passes, T.failures))
if T.failures > 0 then error("FAILURES") end
