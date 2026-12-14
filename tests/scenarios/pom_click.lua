-- PoM Tracker click casting (0.8.0 Click to Renew, 0.8.1 three mouse buttons + dead-click fix).
-- Run: node tools/run.js mocks/pom.lua scenarios/pom_click.lua
local T = _G.T
local check = T.check
local ns = { ok = true, MODULE_ID = "Priest", PathPack = _G.PathPack }
LOAD_FILE(REPO .. "/PathPack-Priest/Features/PrayerOfMending.lua", ns)
local api = ns.PoMTracker
local C, S = api.Click, api.Spells
local function state() return api.DisplayState() end
local function setOpt(k, v) PathPack:SetFeatureOption("Priest", "pomTracker", k, v) end
local function enterCombat() T.fire("PLAYER_REGEN_DISABLED"); T.lockdown = true; T.auraBlocked = true end
local function leaveCombat() T.lockdown = false; T.auraBlocked = false; T.fire("PLAYER_REGEN_ENABLED") end
local function pomAura(left, stacks)
	return { name = "Prayer of Mending", spellId = 41635, sourceUnit = "player", expirationTime = T.now + left,
		duration = 30, applications = stacks, auraInstanceID = 77 }
end
local function secureCount()
	local n = 0
	for _, f in ipairs(T.allFrames) do if f.protected then n = n + 1 end end
	return n
end
local function underTracker(f)
	local p = f.parent
	while p do if p == T.panelFrame then return true end p = p.parent end
	return false
end
local function tipText()
	local out = {}
	for _, l in ipairs(GameTooltip.lines) do out[#out + 1] = issecretvalue(l) and "<secret>" or tostring(l) end
	return table.concat(out, " | ")
end
local function has(list, v) for _, x in ipairs(list or {}) do if x == v then return true end end return false end
local function bindSpell(key, spell, rank)
	local all = T.options.clickBindings or {}
	local copy = {}
	for k, b in pairs(all) do copy[k] = b end
	copy[key] = { spell = spell, rank = rank }
	T.options.clickBindings = copy
	api.RefreshClickSpells("test")
end

T.units.party1 = { name = "Tanky", class = "WARRIOR" }
T.units.party2 = { name = "Healy", class = "PALADIN" }
T.known[33076] = true
for _, id in ipairs({ 139, 6074, 6075, 2061, 9472, 17, 592 }) do T.known[id] = true end

print("1. Defaults: click casting off, no secure frames; bindings resolve to the defaults")
T.enable()
T.fire("PLAYER_ENTERING_WORLD")
T.advance(1.5)
check(state() == "none", "known -> none, got " .. state())
check(#T.containers == 3, "3 containers (player party1 party2), got " .. #T.containers)
check(secureCount() == 0, "no secure frames while the switch is off, got " .. secureCount())
check(S.bound.left and S.bound.left.id == 6075, "left: Renew highest known (6075), got " .. tostring(S.bound.left and S.bound.left.id))
check(S.bound.middle and S.bound.middle.id == 9472, "middle: Flash Heal highest known (9472), got " .. tostring(S.bound.middle and S.bound.middle.id))
check(S.bound.right and S.bound.right.id == 2061, "right: Flash Heal Rank 1 (2061), got " .. tostring(S.bound.right and S.bound.right.id))
check(S.bound.left.rank.level == 20, "Renew rank 3: level 20 from the table")
check(T.options.clickMigrated == true, "migration ran once (nothing to migrate)")
check(S.byKey.shield and #S.byKey.shield.ranks == 2, "Power Word: Shield known with 2 ranks")
check(not S.byKey.greaterHeal, "Greater Heal not known: not listed")

print("2. Overlay frames never take the mouse")
check(api.Overlay.host.mouse == false, "overlay host: mouse off")
for _, c in ipairs(T.containers) do check(c.mouse == false, "container mouse off") end

print("3. Switch on out of combat: one secure button per slot, three bindings, both click directions")
setOpt("clickCast", true)
api.ApplyClickConfig("switch on") -- what the settings switch does after saving
check(#C.buttons == 3, "3 secure buttons, got " .. #C.buttons)
for _, s in ipairs(C.buttons) do
	check(s.attrs.type1 == "spell" and s.attrs.spell1 == 6075, "left: type1 spell, spell1 6075")
	check(s.attrs.type2 == "spell" and s.attrs.spell2 == 2061, "right: type2 spell, spell2 2061")
	check(s.attrs.type3 == "spell" and s.attrs.spell3 == 9472, "middle: type3 spell, spell3 9472")
	check(has(s.clicks, "AnyDown") and has(s.clicks, "AnyUp"), "registered for AnyDown and AnyUp")
	check(s.attrs.useOnKeyDown == false, "useOnKeyDown false: acts once, on release")
	check(s.parent.isSlot, "child of the slot button")
	check(s.mouse == true, "takes the mouse")
	check(not underTracker(s), "not under the tracker frame")
end

print("4. Out of combat, PoM confirmed on party1: the tracker button is on top and casts each binding")
T.fire("UNIT_SPELLCAST_SENT", "player", "Tanky", "Cast-1", 33076)
T.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", 33076)
T.auras.party1 = { pomAura(29, 5) }
T.setHolder("party1")
T.advance(1.2)
check(state() == "confirmed", "confirmed by aura scan, got " .. state())
check(C.fallbackUnit == "party1", "tracker button aimed at party1, got " .. tostring(C.fallbackUnit))
local fb = C.fallback
check(fb.parent == UIParent and fb.points[1] and fb.points[1][2] == UIParent, "tracker button parented and anchored to UIParent")
check(fb.level == T.panelFrame:GetFrameLevel() + 40, "tracker button at tracker + 40, got " .. tostring(fb.level))
check(fb.level > api.Overlay.host:GetFrameLevel() + 5, "above the overlay host and its children")
check(has(fb.clicks, "AnyDown") and has(fb.clicks, "AnyUp") and fb.attrs.useOnKeyDown == false, "tracker button: AnyDown+AnyUp, useOnKeyDown false")
local f, cast = T.click("LeftButton")
check(f == fb and cast and cast.unit == "party1" and cast.spell == 6075, "left: Renew 6075 on party1 via the tracker button")
f, cast = T.click("MiddleButton")
check(cast and cast.unit == "party1" and cast.spell == 9472, "middle: Flash Heal 9472 on party1")
f, cast = T.click("RightButton")
check(cast and cast.unit == "party1" and cast.spell == 2061, "right: Flash Heal 2061 on party1")
T.keyDown = false
f, cast = T.click("LeftButton")
check(cast and cast.spell == 6075, "also casts with ActionButtonUseKeyDown off")
T.keyDown = true
fb.scripts.OnEnter(fb)
local tip = tipText()
check(tip:find("Left: Renew %(Rank 3%) on Tanky"), "tooltip left line: " .. tip)
check(tip:find("Middle: Flash Heal %(Rank 2%) on Tanky %(pops a PoM charge%)"), "tooltip middle line: " .. tip)
check(tip:find("Right: Flash Heal %(Rank 1%) on Tanky"), "tooltip right line: " .. tip)

print("5. The 0.8.0 registration (LeftButtonUp only) never casts while ActionButtonUseKeyDown is on")
local saved = fb.clicks
local savedKD = fb.attrs.useOnKeyDown
fb.clicks, fb.attrs.useOnKeyDown = { "LeftButtonUp" }, nil
f, cast = T.click("LeftButton")
check(f == fb and cast == nil, "old registration: no cast (the in-game symptom)")
fb.clicks, fb.attrs.useOnKeyDown = saved, savedKD

print("6. Combat: tracker button disarmed; the shown slot's button is on top; PoM jumps to party2")
local blockedBefore = #T.blocked
enterCombat()
check(not fb.shown, "tracker button hidden at combat start")
T.auras.party1 = nil
T.setHolder("party2")
T.units.party2.name = T.secret()
T.advance(1)
f, cast = T.click("LeftButton")
check(cast and cast.unit == "party2" and cast.spell == 6075 and f.parent.isSlot, "in combat: left casts on party2 through the slot button")
f, cast = T.click("RightButton")
check(cast and cast.unit == "party2" and cast.spell == 2061, "in combat: right casts on party2")
f.scripts.OnEnter(f)
check(tipText():find("Click casts on:") and tipText():find("<secret>"), "secret holder name only through SetText: " .. tipText())
T.setHolder(nil)
f, cast = T.click()
check(f == T.panelFrame and cast == nil, "no slot shown in combat: the tracker gets the click, no cast")
T.panelFrame.scripts.OnEnter(T.panelFrame)
check(tipText():find("Click unavailable here in combat"), "tracker tooltip says why: " .. tipText())
check(#T.blocked == blockedBefore, "no protected call refused in combat")

print("7. In-combat overlay refresh: every 5 s, UpdateAllAuras on each container; none out of combat")
local r = C.refresh
check(T.liveTickers() == 1, "one ticker in combat")
local calls = T.updateAllCalls or 0
T.advance(5.1)
check(r.ticks == 1 and r.calls == 3, ("1 tick, 3 calls; got %d, %d"):format(r.ticks, r.calls))
check((T.updateAllCalls or 0) - calls == 3, "3 UpdateAllAuras calls")
T.advance(5)
check(r.ticks == 2, "second tick")
T.units.party2.name = "Healy"
T.setHolder("party2")
leaveCombat()
check(T.liveTickers() == 0, "ticker stopped after combat")
local ticks = r.ticks
T.advance(12)
check(r.ticks == ticks, "no refresh out of combat")

print("8. A binding change in combat is queued and applied after combat")
enterCombat()
bindSpell("right", "shield", 0)
check(S.pending, "re-resolve queued in combat")
f, cast = T.click("RightButton")
check(cast and cast.spell == 2061, "still Flash Heal in combat")
leaveCombat()
T.advance(1.5)
check(S.bound.right.id == 592, "right: Power Word: Shield highest (592) after combat, got " .. tostring(S.bound.right.id))
f, cast = T.click("RightButton")
check(cast and cast.spell == 592, "right click now casts 592")
bindSpell("right", "none", 0)
f, cast = T.click("RightButton")
check(cast == nil, "right set to None: no cast")
for _, s in ipairs(C.buttons) do check(s.attrs.type2 == nil and s.attrs.spell2 == nil, "type2/spell2 cleared") end
bindSpell("right", "flashHeal", 1)

print("9. Unlocked frame: drag works, no casts; locked again: casts")
T.fire("UNIT_SPELLCAST_SENT", "player", "Healy", "Cast-2", 33076)
T.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-2", 33076)
T.auras.party2 = { pomAura(29, 5) }
T.advance(1.5)
check(state() == "confirmed" and C.fallbackUnit == "party2", "confirmed on party2, tracker button aimed there")
PathPack.Panel:SetLocked("priestPomTracker", false)
f, cast = T.click()
check(f == T.panelFrame and cast == nil, "unlocked: the tracker gets the click (drag), no cast")
PathPack.Panel:SetLocked("priestPomTracker", true)
T.advance(0.5)
f, cast = T.click()
check(cast and cast.spell == 6075, "locked again: casts")

print("10. /pp pomclick debug: toggles diagnostics, other /pp commands reach the core")
T.slash("pomclick debug")
check(C.debug == true, "debug on")
check(#T.coreSlash == 0, "the core didn't get pomclick")
check(T.hasEvent("GLOBAL_MOUSE_DOWN"), "GLOBAL_MOUSE_DOWN registered in debug")
local seen = C.seen.OnMouseDown
f, cast = T.click()
check(C.seen.OnMouseDown == seen + 1 and C.seen.PostClick >= 1, "our button's scripts are counted")
T.debug = {}
T.mouseOver = T.panelFrame
T.fire("GLOBAL_MOUSE_DOWN", "LeftButton")
T.advance(0.5)
local logged = table.concat(T.debug, "\n")
check(logged:find("click debug: mouse press %(LeftButton%) over the tracker; under the mouse: tracker click button %(PathPackPriestPoMClick%) %[mouse true"), "press logged with the frame under the mouse:\n" .. logged)
check(logged:find("click debug: over the tracker"), "hover logged")
T.mouseOver = nil
T.slash("status")
check(T.coreSlash[#T.coreSlash] == "status", "other commands pass through to the core")
T.slash("pomclick debug")
check(C.debug == false and not T.hasEvent("GLOBAL_MOUSE_DOWN"), "debug off again")

print("11. Settings: master switch above three rows; rows greyed while off; picks a spell and a rank")
local lastSwitch
local kit = {
	newText = function(parent) return parent:CreateFontString() end,
	setTextStyle = function() end,
	colorTex = function(t) return t end,
	addBorder = function() end,
	createButton = function(parent, label) local b = CreateFrame("Button", nil, parent); b.text = b:CreateFontString(); b.text:SetText(label); return b end,
	createSlider = function(parent) local s = CreateFrame("Slider", nil, parent); s.SetValueSilently = function() end; return s end,
	showTooltip = function() end, hideTooltip = function() end,
	newSwitchRow = function(parent, label, sub, onToggle)
		local row = CreateFrame("Button", nil, parent)
		row.label = label
		row.switch = { SetChecked = function(self, v) self.checked = v end, SetSwitchEnabled = function(self, v) self.enabled = v end }
		row.onToggle = onToggle
		lastSwitch = row
		return row
	end,
}
local sec = T.feature.pageExtra(CreateFrame("Frame"), kit)
sec:Refresh(true, true)
check(lastSwitch.label == "Click to cast on the PoM holder", "master switch label")
check(sec.master.switch.checked == true, "switch shows on")
local rows = sec.binds
check(#rows == 3 and rows[1].btn.key == "left" and rows[2].btn.key == "middle" and rows[3].btn.key == "right", "rows: left, middle, right")
check(rows[1].points[1][2] == sec.master, "first row directly under the switch")
check(rows[1].spell.text.text == "Renew" and rows[1].rank.text.text == "Highest known (auto): Rank 3", "left row: " .. rows[1].spell.text.text .. " / " .. rows[1].rank.text.text)
check(rows[2].hint.text == "Direct heals pop a PoM charge on the holder.", "middle row hint: " .. tostring(rows[2].hint.text))
check(rows[1].hint.text == "", "no hint under Renew")
check(rows[3].rank.text.text:find("^Rank 1"), "right row rank: " .. rows[3].rank.text.text)
rows[2].spell.scripts.OnClick(rows[2].spell)
check(sec.menu.shown, "spell list open")
local items = {}
for _, it in ipairs(sec.menu.items) do if it.shown then items[#items + 1] = it.text.text end end
check(items[1] == "None" and has(items, "Renew") and has(items, "Flash Heal") and has(items, "Power Word: Shield"), "spell list: " .. table.concat(items, ", "))
for _, it in ipairs(sec.menu.items) do if it.shown and it.text.text == "Renew" then it.scripts.OnClick(it) end end
check(not sec.menu.shown and S.bound.middle.id == 6075, "middle now Renew 6075")
rows[2].rank.scripts.OnClick(rows[2].rank)
items = {}
for _, it in ipairs(sec.menu.items) do if it.shown then items[#items + 1] = it.text.text end end
check(#items == 4 and items[1] == "Highest known (auto)" and items[2] == "Rank 1 · level 8", "rank list: " .. table.concat(items, ", "))
sec.menu.items[3].scripts.OnClick(sec.menu.items[3])
check(S.bound.middle.id == 6074, "middle now Renew rank 2 (6074)")
check(rows[2].rank.text.text == "Rank 2 · level 14", "middle rank text: " .. rows[2].rank.text.text)
T.advance(0.5)
f, cast = T.click("MiddleButton")
check(cast and cast.spell == 6074, "middle click casts 6074")
lastSwitch.onToggle(false)
check(T.options.clickCast == false, "switch off saved")
check(rows[1].alpha == 0.4, "rows greyed while off")
rows[1].spell.scripts.OnClick(rows[1].spell)
check(not sec.menu.shown, "no list while off")
f, cast = T.click()
check(cast == nil, "off: no cast")
lastSwitch.onToggle(true)
T.advance(0.5)
f, cast = T.click()
check(cast and cast.spell == 6075, "on again: casts")

print("12. Learning a new rank out of combat moves auto bindings up")
T.known[6076] = true
T.fire("LEARNED_SPELL_IN_TAB")
T.advance(0.5)
check(S.bound.left.id == 6076, "left auto -> Renew rank 4, got " .. tostring(S.bound.left.id))
f, cast = T.click()
check(cast and cast.spell == 6076, "left casts rank 4")

print("13. Status lists bindings -> spell IDs and diagnostics")
local text = table.concat(T.feature.GetStatus(), "\n")
check(text:find("Left: Renew %(Rank 4%) %-> spell 6076 %(highest known, auto%)"), "status left binding")
check(text:find("Middle: Renew %(Rank 2%) %-> spell 6074 %(rank 2 chosen%)"), "status middle binding")
check(text:find("Click diagnostics"), "status diagnostics line")
check(text:find("In%-combat overlay refresh %(every 5s%): on %(runs in combat%); 2 ticks, 6 UpdateAllAuras calls"), "status refresh line")

print("14. Refresh errors turn it off for the session")
enterCombat()
T.updateAllFails = true
T.advance(5.1)
check(r.off and r.offWhy:find("errored"), "off after an error: " .. tostring(r.offWhy))
check(T.liveTickers() == 0, "ticker cancelled")
leaveCombat()
T.updateAllFails = false
enterCombat()
check(T.liveTickers() == 0, "stays off next combat")
leaveCombat()
text = table.concat(T.feature.GetStatus(), "\n")
check(text:find("off for this session"), "status says it's off")

print("15. An ADDON_ACTION_BLOCKED from the refresh also turns it off")
r.off, r.offWhy = false, nil
T.updateAllBlocks = true
enterCombat()
T.advance(5.1)
check(r.off and r.offWhy:find("ADDON_ACTION_BLOCKED"), "off after a block: " .. tostring(r.offWhy))
leaveCombat()
T.updateAllBlocks = false

print("16. Nothing protected was refused anywhere; the tracker frame is never protected")
check(#T.blocked == 0, "no refused protected calls, got " .. #T.blocked)
check(not T.panelFrame:IsProtected(), "tracker frame not protected")

print(("\n%d passed, %d failed"):format(T.passes, T.failures))
