-- PathPack - Gear: scoring and slot comparison.
--
-- score(item) = Σ weight × stat, with the current preset's weights (Core/Presets.lua). 0.2.0
-- replaces the flat weights with values computed against the player's current stats.
--
-- Score.Evaluate(link [, tooltip, blizzardLines]) -> result | nil (nil = not gear). result.kind:
--   "pct"      filled slot: pct = (new - old) / old × 100 (an item with no weighted stats
--              against one that has some is -100%)
--   "empty"    empty slot:  pct = new / total equipped score × 100
--   "unweighted" the compared item has no weighted stats (score 0) but the rest of the gear
--              does: pct = new / total equipped score × 100, like an empty slot
--   "nostats"  the total equipped score is genuinely 0 (naked, or nothing weighted):
--              "New — no comparable stats yet"
--   "loading"  the item or an item it's compared with isn't loaded yet; never cached, and the
--              tooltip is rebuilt when the data arrives (Core/Tooltip.lua)
--   "level"    level = required level ("Usable at level N")
--   "cantuse"  reason = why
-- plus preset, newScore, oldScore, total, against (for the why line), items (the equipped items
-- compared with: { slot, link, score }) and why = { stat, delta }. A raw score is never shown.
--
-- Slots (inventory slot ids): head 1, neck 2, shoulder 3, chest 5, waist 6, legs 7, feet 8,
-- wrist 9, hands 10, rings 11/12, trinkets 13/14, back 15, main hand 16, off hand 17,
-- ranged/relic 18. Shirts, tabards, bags and ammo aren't scored.
--   - Rings and trinkets: compared with the weaker equipped one (an empty one counts as empty).
--   - Two-hander: compared with main hand + off hand together.
--   - One-hander: with the main hand; while dual wielding, with the weaker weapon of the two;
--     while a two-hander is equipped, with the two-hander.
--   - Main-hand-only: with the main hand (or the two-hander).
--   - Off hand / shield / held in off hand: with the off hand; while a two-hander is
--     equipped, with the two-hander.
--   - Ranged, thrown, wands, relics (librams, idols, totems): with slot 18.
--
-- Results are cached per item link together with a hash of the equipped gear and the preset id;
-- the cache is cleared on equipment, level, talent, skill and preset changes.
local _, ns = ...

local Score = {}
ns.Score = Score

local MH, OH, RANGED = 16, 17, 18
local GEAR_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }

-- equipLoc -> { slots, rule }
local SLOT_RULES = {
	INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 },
	INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
	INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_CLOAK = { 15 },
	INVTYPE_FINGER = { 11, 12, rule = "paired", label = "ring" },
	INVTYPE_TRINKET = { 13, 14, rule = "paired", label = "trinket" },
	INVTYPE_2HWEAPON = { MH, rule = "twohand" },
	INVTYPE_WEAPON = { MH, rule = "onehand" },
	INVTYPE_WEAPONMAINHAND = { MH, rule = "mainhand" },
	INVTYPE_WEAPONOFFHAND = { OH, rule = "offhand" },
	INVTYPE_SHIELD = { OH, rule = "offhand" },
	INVTYPE_HOLDABLE = { OH, rule = "offhand" },
	INVTYPE_RANGED = { RANGED }, INVTYPE_RANGEDRIGHT = { RANGED }, INVTYPE_THROWN = { RANGED },
	INVTYPE_RELIC = { RANGED },
}
Score.SLOT_RULES = SLOT_RULES

local NEUTRAL_PCT = 0.5 -- within ±0.5% shows gray

---------------------------------------------------------------------------
-- Scoring
---------------------------------------------------------------------------
-- Score.Of(stats, weights) -> total
function Score.Of(stats, weights)
	local total = 0
	for stat, value in pairs(stats) do
		local w = weights[stat]
		if w then total = total + w * value end
	end
	return total
end

-- -> info | nil, link | nil, state ("ready" | "loading" | "invalid" | "empty")
local function equipped(slot)
	local link = GetInventoryItemLink("player", slot)
	if not link then return nil, nil, "empty" end
	local info, state = ns.Stats.Get(link)
	return info, link, state
end
Score.Equipped = equipped

local function equipLocOf(slot)
	local link = GetInventoryItemLink("player", slot)
	if not link then return nil end
	local info = ns.Stats.Info(link)
	return info and info.equipLoc
end

-- Sum of several stat tables.
local function sumStats(list)
	local out = {}
	for _, stats in ipairs(list) do
		for k, v in pairs(stats) do out[k] = (out[k] or 0) + v end
	end
	return out
end

-- Total score of everything equipped (slots 1-18 except the shirt), or nil while an equipped
-- item isn't loaded yet (never counted as 0).
function Score.TotalEquipped(weights)
	local total = 0
	for _, slot in ipairs(GEAR_SLOTS) do
		local info, link = equipped(slot)
		if link and not info then return nil end
		if info then total = total + Score.Of(info.stats, weights) end
	end
	return total
end
Score.GEAR_SLOTS = GEAR_SLOTS

---------------------------------------------------------------------------
-- What to compare against
---------------------------------------------------------------------------
-- -> baseline = { stats, score, against } | nil (= empty slot), pending (true when an equipped
-- item isn't loaded yet: don't show or cache anything this time)
local function baselineFor(rule, slots, weights)
	local function one(slot, against)
		local info, link = equipped(slot)
		if not link then return nil end
		if not info then return nil, true end -- loading (or unreadable): never a 0 baseline
		local score = Score.Of(info.stats, weights)
		return { stats = info.stats, score = score, against = against, items = { { slot = slot, link = link, score = score } } }
	end

	local mhLoc = equipLocOf(MH)
	local twoHandEquipped = mhLoc == "INVTYPE_2HWEAPON"

	if rule == "paired" then
		local a, pa = one(slots[1], "your weaker " .. slots.label)
		local b, pb = one(slots[2], "your weaker " .. slots.label)
		if pa or pb then return nil, true end
		if not a or not b then return nil end -- a free slot: it's an empty-slot gain
		return (a.score <= b.score) and a or b
	elseif rule == "twohand" then
		local m, pm = one(MH)
		local o, po = one(OH)
		if pm or po then return nil, true end
		if not m and not o then return nil end
		if twoHandEquipped then
			m.against = "your two-hander"
			return m
		end
		local parts, score, items = {}, 0, {}
		if m then parts[#parts + 1] = m.stats; score = score + m.score; items[#items + 1] = m.items[1] end
		if o then parts[#parts + 1] = o.stats; score = score + o.score; items[#items + 1] = o.items[1] end
		return { stats = sumStats(parts), score = score, items = items,
			against = (m and o) and "main + off hand" or (m and "your main hand" or "your off hand") }
	elseif rule == "onehand" then
		if twoHandEquipped then return one(MH, "your two-hander") end
		local m, pm = one(MH, "your main hand")
		if pm then return nil, true end
		local ohLoc = equipLocOf(OH)
		local dualWielding = CanDualWield and CanDualWield() and (ohLoc == "INVTYPE_WEAPON" or ohLoc == "INVTYPE_WEAPONOFFHAND")
		if dualWielding and m then
			local o, po = one(OH, "your weaker weapon")
			if po then return nil, true end
			if o and o.score < m.score then return o end
			m.against = "your weaker weapon"
		end
		return m
	elseif rule == "mainhand" then
		return one(MH, twoHandEquipped and "your two-hander" or "your main hand")
	elseif rule == "offhand" then
		if twoHandEquipped then return one(MH, "your two-hander") end
		return one(OH, "your off hand")
	end
	return one(slots[1], "equipped")
end

---------------------------------------------------------------------------
-- Why line (until 0.2.0: the stat whose weighted change is largest)
---------------------------------------------------------------------------
local function biggestDelta(newStats, oldStats, weights)
	local best, bestValue, bestDelta
	local seen = {}
	local function consider(stat)
		if seen[stat] then return end
		seen[stat] = true
		local delta = (newStats[stat] or 0) - ((oldStats and oldStats[stat]) or 0)
		if delta == 0 then return end
		local value = math.abs(delta * (weights[stat] or 0))
		if value > 0 and (not bestValue or value > bestValue) then
			best, bestValue, bestDelta = stat, value, delta
		end
	end
	for stat in pairs(newStats) do consider(stat) end
	if oldStats then for stat in pairs(oldStats) do consider(stat) end end
	if not best then return nil end
	return { stat = best, delta = bestDelta }
end

---------------------------------------------------------------------------
-- Cache
---------------------------------------------------------------------------
local cache = {}
local gearHash

local function currentGearHash()
	if gearHash then return gearHash end
	local parts = {}
	for _, slot in ipairs(GEAR_SLOTS) do
		parts[#parts + 1] = GetInventoryItemLink("player", slot) or "-"
	end
	gearHash = table.concat(parts, ";")
	return gearHash
end

function Score.ClearCache()
	wipe(cache)
	gearHash = nil
end

function Score.CacheCount()
	local n = 0
	for _ in pairs(cache) do n = n + 1 end
	return n
end

ns:OnChanged(function(reason)
	if reason == "preset" or reason == "gear" then Score.ClearCache() end
end)

-- Throttled: equipment events come in bursts (a set swap fires one per slot).
local clearPending = false
local function clearSoon(reason)
	gearHash = nil
	wipe(cache)
	if clearPending then return end
	clearPending = true
	C_Timer.After(0.2, function()
		clearPending = false
		ns:NotifyChanged("gear")
		ns.Log("gear changed (" .. reason .. "): score cache cleared")
	end)
end

for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "CHARACTER_POINTS_CHANGED",
	"ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE", "SKILL_LINES_CHANGED" }) do
	ns:On(event, function(e) clearSoon(e) end)
end

---------------------------------------------------------------------------
-- Evaluate
---------------------------------------------------------------------------
local function compute(info, preset, tooltip, blizzardLines)
	local weights = preset.weights
	local blocked = ns.Usability.Check(info, tooltip, blizzardLines)
	if blocked then
		blocked.preset = preset
		return blocked
	end

	local rule = SLOT_RULES[info.equipLoc]
	local newScore = Score.Of(info.stats, weights)
	local base, pending = baselineFor(rule.rule, rule, weights)
	if pending then return { kind = "loading", preset = preset } end
	local total = Score.TotalEquipped(weights)
	if not total then return { kind = "loading", preset = preset } end

	local result = { preset = preset, newScore = newScore, total = total, items = base and base.items or {} }
	result.against = base and (base.against or "equipped") or "empty slot"
	result.oldScore = base and base.score or nil
	result.why = biggestDelta(info.stats, base and base.stats, weights)

	if base and base.score > 0 then
		result.kind, result.pct = "pct", (newScore - base.score) / base.score * 100
	elseif total > 0 then
		result.kind, result.pct = base and "unweighted" or "empty", newScore / total * 100
	else
		result.kind = "nostats"
	end
	return result
end

-- Score.IsGear(equipLoc) -> true for slots this addon scores.
function Score.IsGear(equipLoc)
	return SLOT_RULES[equipLoc] ~= nil
end

function Score.Evaluate(link, tooltip, blizzardLines)
	local preset = ns.Presets.Current()
	if not preset then return nil end
	local info, state = ns.Stats.Get(link)
	if state == "loading" then
		-- Only gear gets a line: the slot is known before the item is.
		local base = ns.Stats.Info(link)
		if base and SLOT_RULES[base.equipLoc] then return { kind = "loading", preset = preset } end
		return nil
	end
	if not info or not SLOT_RULES[info.equipLoc] then return nil end

	-- Usability depends on the tooltip's red lines, so only cache tooltip-backed results.
	local key = preset.id .. "|" .. currentGearHash()
	local hit = tooltip and cache[link]
	if hit and hit.key == key then return hit.result end

	local result = compute(info, preset, tooltip, blizzardLines)
	if not result then return nil end
	if tooltip and result.kind ~= "loading" then cache[link] = { key = key, result = result } end
	return result
end

function ns.PathPackGear:Evaluate(link)
	return Score.Evaluate(link)
end

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
local GREEN, RED, GRAY, ORANGE = "|cff40ff40", "|cffff5050", "|cff9d9d9d", "|cffff9933"

-- Score.Format(result) -> main line, why line (or nil). Always a %, never a raw score.
function Score.Format(result)
	local p = ns.TOOLTIP_PREFIX
	local tag = GRAY .. "(" .. result.preset.id .. ")|r"
	local kind = result.kind
	if kind == "loading" then
		return p .. GRAY .. "loading…|r", nil
	elseif kind == "cantuse" then
		return p .. RED .. "Can't use|r", result.reason and (result.reason:sub(1, 1):upper() .. result.reason:sub(2)) or nil
	elseif kind == "level" then
		return p .. ORANGE .. ("Usable at level %d|r"):format(result.level), nil
	elseif kind == "nostats" then
		return ("%s%sNew — no comparable stats yet|r %s"):format(p, GRAY, tag), nil
	end

	local pct = result.pct
	if math.abs(pct) < 0.05 then pct = 0 end -- no "-0.0%"
	local color = (pct > NEUTRAL_PCT) and GREEN or ((pct < -NEUTRAL_PCT) and RED or GRAY)
	local label = ""
	if kind == "empty" then
		label = " (empty slot)"
	elseif kind == "unweighted" then
		label = " (equipped has no weighted stats)"
	end
	local main = ("%s%s%+.1f%%%s|r %s"):format(p, color, pct, label, tag)

	local why
	if result.why then
		local d = result.why.delta
		local amount = ns.FormatNumber(math.floor(math.abs(d) * 10 + 0.5) / 10)
		local statLabel = ns.StatKeys.Label(result.why.stat)
		if kind == "empty" then
			why = ("%s%s %s · empty slot"):format(d >= 0 and "+" or "-", amount, statLabel)
		else
			why = ("%s%s %s vs %s"):format(d >= 0 and "+" or "-", amount, statLabel, result.against)
		end
		local situational = ns.StatKeys.SITUATIONAL[result.why.stat]
		if situational then why = why .. (" (vs %s only)"):format(situational) end
	elseif kind ~= "empty" then
		why = "No change in stats this preset values"
	end
	return main, why
end
