-- Shadow Word: Death Guard (0.9.0): tooltip parsing (percent backlash, the old damage-based wording
-- with the crit multiplier, unparseable text), gray-out through the client's health-percent step
-- curve with health and max health secret, rank discovery, gating, re-parse throttling, secret
-- event payloads, the fallback without the curve API, and sharing button sources with Dark
-- Sacrifice Guard.
-- Run: node tools/run.js mocks/guard.lua scenarios/swd_guard.lua
local T = _G.T
local check = T.check
local PathPack = _G.PathPack

T.features = {}
local register = PathPack.RegisterFeature
function PathPack:RegisterFeature(m, def) T.features[def.id] = def; return register(self, m, def) end

local R1, R2, R4, DS = 1309595, 1309610, 1309636, 1277326
local SWD = "Shadow Word: Death"
local function tip(low, high, pct)
	return ("A word of dark binding that inflicts %d to %d Shadow damage to the target. If your target is not killed by Shadow Word: Death, you take backlash damage equal to %d%% of your maximum health."):format(low, high, pct)
end
T.spells[R1], T.spells[R2], T.spells[R4], T.spells[DS] = SWD, SWD, SWD, "Dark Sacrifice"
T.subtext[R1], T.subtext[R2], T.subtext[R4] = "Rank 1", "Rank 2", "Rank 4"
T.desc[R1], T.desc[R2], T.desc[R4] = tip(293, 311, 30), tip(368, 390, 30), tip(444, 472, 30)
T.desc[DS] = "Drains 360 health over 15 sec."

local ns = { ok = true, PathPack = PathPack, MODULE_ID = "Priest" }
LOAD_FILE(REPO .. "/PathPack-Priest/Core/SelfDamageGuard.lua", ns)
LOAD_FILE(REPO .. "/PathPack-Priest/Features/DarkSacrificeGuard.lua", ns)
LOAD_FILE(REPO .. "/PathPack-Priest/Features/ShadowWordDeathGuard.lua", ns)
local f = T.features.shadowWordDeathGuard
local dsg = T.features.darkSacrificeGuard
local S = ns.ShadowWordDeathGuard

print("Registration and gating")
check(f ~= nil and f.defaultEnabled == true, "registered, default on")
check(f.unavailableNote == "Learned at level 32", "greyed note before level 32")
check(type(f.info) == "string" and f.info:find("may gray out", 1, true) ~= nil, "info line explains worst case")
for _, text in ipairs({ f.info, f.description, f.unavailableNote }) do
	check(not text:find("~", 1, true) and not text:find("\226\134\146", 1, true) and not text:find("\226\128\166", 1, true), "glyph-safe text: " .. text)
end
check(f.isAvailable(f) == false, "not learned: unavailable")
local lines = f.GetStatus(f)
check(lines[1] == "Learned: |cffff4040no|r (priest spell, learned at level 32; the guard turns on once you learn it)", "status before learning: " .. lines[1])
T.spellbook = { { R4, SWD } }
check(f.isAvailable(f) == true, "rank 4 in the spellbook only: available")
T.spellbook = {}
T.known[R1] = true
check(f.isAvailable(f) == true, "rank 1 known: available")
T.spellbook = { { R1, SWD }, { R4, SWD } }
T.known[R4] = true

print("Parser")
local P, TH = S.Parse, S.Threshold
local p = P(tip(444, 472, 30))
check(p.low == 444 and p.high == 472 and math.abs(p.percent - 0.30) < 1e-9 and not p.damageBased, "Forever tooltip: 444 to 472, 30% of max health")
local th = TH(p)
check(th.kind == "percent" and math.abs(th.value - 0.30) < 1e-9, "percent threshold, no crit multiplier")
p = P("|cffffffffA word of dark binding that inflicts 1,450 to 1,522 Shadow damage to the target.|r If the target is not killed by Shadow Word: Death, the caster takes damage equal to the damage inflicted upon the target.")
check(p.low == 1450 and p.high == 1522 and p.damageBased and not p.percent, "old damage-based wording, colour codes, thousands")
th = TH(p)
check(th.kind == "flat" and th.value == 1522 * S.CRIT_MULT, "damage-based: top of range x crit multiplier = " .. tostring(th and th.value))
p = P("Inflicts 444-472 Shadow damage. If your target survives, you take backlash damage equal to 30% of your max health.")
check(p.high == 472 and math.abs(p.percent - 0.30) < 1e-9, "dash range and 'max health'")
p = P("Inflicts 444 to 472 Shadow damage to the target. Hurts you badly if the target survives.")
local none, why = TH(p)
check(none == nil and why == "no backlash rule in the tooltip", "no backlash rule: nothing, with a reason")
check(P("Teaches you something.") == nil, "unrelated text: unparseable")

print("Gray-out through the curve (health and max health secret)")
T.hpSecret, T.maxSecret = true, true
T.hp, T.maxHp = 5242, 5242
T.actions[1] = { "spell", R1 }
T.actions[3] = { "spell", 2050 }
local b1 = T.blizzardButton(1)
local b3 = T.blizzardButton(3)
local ELV = "LibActionButton-1.0-ElvUI"
local lab = T.labButton(ELV, "ElvUI_Bar1Button1", R4)
local labHidden = T.labButton(ELV, "ElvUI_Bar3Button5", R2) -- rank 2: matched by name
labHidden:Hide()
local function states() return T.isGray(b1), T.isGray(lab), T.isGray(labHidden), T.isGray(b3) end
local ok, err = pcall(function()
	f.OnEnable(f)
	T.advance(0.1)
	local a, b, c, d = states()
	check(not a and not b and not c and not d, "full health: normal")
	T.setHealth(1600); a, b = states()
	check(not a and not b, "1600 / 5242 (30.5%): normal")
	T.setHealth(1580); a, b = states()
	check(not a and not b, "1580 (30.14%): normal")
	T.setHealth(1577); a, b, c, d = states()
	check(a and b and c and not d, "1577 (30.08%, within the 0.1% margin): grayed on Blizzard, ElvUI, hidden ElvUI; other spells untouched")
	check(T.barValueIsSecret(b1) == true, "bar value is the client's secret curve result")
	T.setHealth(1000); a, b = states()
	check(a and b, "1000: grayed")
	T.lockdown = true
	T.setHealth(5000); a, b = states()
	check(not a and not b, "healed in combat: normal again")
	T.setHealth(900); a, b = states()
	check(a and b, "dropped in combat: grayed again")
	T.lockdown = false
	T.setHealth(5242)
end)
check(ok, "no error with secret health: " .. tostring(err))

print("Status")
lines = f.GetStatus(f)
for _, line in ipairs(lines) do print("    " .. line) end
local function has(prefix)
	for _, line in ipairs(lines) do if line:sub(1, #prefix) == prefix then return line end end
	return nil
end
check(has("Learned: |cff40ff40yes|r") ~= nil, "status: learned")
check(has("Ranks known: Rank 1 (1309595), Rank 4 (1309636)") ~= nil, "status: ranks")
check(has("Tooltip (Rank 4, ID 1309636): \"A word of dark binding") ~= nil, "status: highest rank's tooltip")
check(has("Parsed damage: 444 to 472 Shadow") ~= nil, "status: parsed damage")
check(has("Backlash rule: 30% of max health if the target survives") ~= nil, "status: backlash rule")
check(has("Worst-case backlash used: 30% of max health, no shield (grays at or below 30.1% health)") ~= nil, "status: worst case")
check(has("Crit assumption: none needed.") ~= nil, "status: crit assumption")
check(has("HP comparison: secret health percent, through a step curve at 30%") ~= nil, "status: HP comparison path")
check(has("Current HP: secret (compared by the client)") ~= nil, "status: HP secret")
check(has("Button sources: Blizzard: active, 2 buttons (2 shown); LAB (ElvUI): active, 2 buttons (1 shown)") ~= nil, "status: sources")
local holding = has("Action buttons holding the spell: 2 - ")
check(holding ~= nil and holding:find("(+1 on hidden bars, not counted)", 1, true) ~= nil, "status: holding buttons")
check(has("Overlay method: statusbar fed by a health-percent step curve") ~= nil, "status: overlay method")
check(lines[#lines] == "State: |cff40ff40active|r", "status: active")
for _, line in ipairs(lines) do
	check(not line:find("~", 1, true) and not line:find("\226\134\146", 1, true), "status glyph-safe: " .. line)
end

print("Re-parse: throttled, out of combat only, secret payloads untouched")
local g = S.guard.State()
local before = g.reparses
ok, err = pcall(function()
	T.lockdown = true
	for _ = 1, 20 do T.fire("UNIT_AURA", "player", T.secret()) end
	T.advance(2)
	check(g.reparses == before, "UNIT_AURA in combat: no re-parse")
	T.lockdown = false
	for _ = 1, 20 do T.fire("UNIT_AURA", "player", T.secret()) end
	T.fire("PLAYER_EQUIPMENT_CHANGED", 5, true)
	T.advance(2)
	check(g.reparses == before + 1, "21 changes out of combat: one throttled re-parse (got " .. (g.reparses - before) .. ")")
	T.fire("SPELL_TEXT_UPDATE", T.secret())
	T.advance(0.1)
	-- A new tooltip (rule changed to 40%) is picked up on level-up.
	T.desc[R1], T.desc[R4] = tip(293, 311, 40), tip(444, 472, 40)
	T.fire("PLAYER_LEVEL_UP", 60)
	T.advance(2)
	T.setHealth(2000) -- 38%
	check(T.isGray(b1) and T.isGray(lab), "tooltip says 40% after re-parse: 38% health grayed")
	T.setHealth(5242)
	T.desc[R1], T.desc[R4] = tip(293, 311, 30), tip(444, 472, 30)
	T.fire("PLAYER_LEVEL_UP", 60)
	T.advance(2)
end)
check(ok, "no error on secret payloads / event args: " .. tostring(err))

print("Unparseable tooltip: nothing drawn, status explains")
T.desc[R1], T.desc[R4] = "Inflicts 444 to 472 Shadow damage. Hurts you badly if the target survives.", "Inflicts 444 to 472 Shadow damage. Hurts you badly if the target survives."
T.fire("SPELLS_CHANGED")
T.advance(0.1)
T.setHealth(100)
check(not T.isGray(b1) and not T.isGray(lab), "no rule: never grayed")
lines = f.GetStatus(f)
check(lines[#lines] == "State: inactive (no backlash rule in the tooltip)", "status says why: " .. lines[#lines])
T.desc[R1], T.desc[R4] = tip(293, 311, 30), tip(444, 472, 30)
T.fire("SPELLS_CHANGED")
T.advance(0.1)

print("No curve API: plain max health, or nothing")
f.OnDisable(f)
T.removeCurveApi()
T.maxSecret = false
f.OnEnable(f)
T.advance(0.1)
T.setHealth(1574)
check(not T.isGray(b1), "fallback: 1574 > ceil(30% of 5242) = 1573: normal")
T.setHealth(1573)
check(T.isGray(b1), "fallback: 1573: grayed")
lines = f.GetStatus(f)
check(has("HP comparison: secret health into a statusbar at 1573 health (30% of plain max health") ~= nil, "status: fallback path")
T.maxSecret = true
T.fire("UNIT_MAXHEALTH", "player")
T.advance(0.1)
check(not T.isGray(b1), "fallback with secret max health: nothing drawn")
lines = f.GetStatus(f)
check(lines[#lines] == "State: inactive (no health-percent curve API on this client and max health is secret)", "status says why: " .. lines[#lines])
f.OnDisable(f)
T.installCurveApi()
T.setHealth(5242)

print("Shared button sources with Dark Sacrifice Guard")
T.known[DS] = true
T.actions[2] = { "spell", DS }
local b2 = T.blizzardButton(2)
dsg.OnEnable(dsg)
f.OnEnable(f)
T.advance(0.1)
local lib = T.libs[ELV]
check(lib.listenerCount("OnButtonContentsChanged") == 1, "one LAB registration shared by both guards")
T.setHealth(300)
check(T.isGray(b2) and T.isGray(b1), "both guards gray their own spell")
dsg.OnDisable(dsg)
check(lib.listenerCount("OnButtonContentsChanged") == 1, "disabling one guard keeps the other's LAB callbacks")
check(not T.isGray(b2) and T.isGray(b1), "Dark Sacrifice overlay gone, SW:D stays")
lab.spellID = 2050
lib.fire("OnButtonContentsChanged")
T.advance(0.1)
check(not T.isGray(lab), "SW:D still refreshes on LAB changes")
f.OnDisable(f)
check(lib.listenerCount("OnButtonContentsChanged") == 0, "last guard off: LAB callbacks unregistered")
check(not T.isGray(b1), "disabled: overlays hidden")

print(("\n%d passed, %d failed"):format(T.passes, T.failures))
if T.failures > 0 then error("FAILURES") end
