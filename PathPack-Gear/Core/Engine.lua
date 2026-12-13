-- PathPack - Gear: the stat engine. Values a stat change against where the player is NOW.
--
-- A preset (Core/Presets.lua) gives, per internal stat:
--   weight       value per item point (as before)
--   cap          { cap, unit = "pct" | "skill" | "points", overCapFactor, label }: full weight up
--                to the cap, x overCapFactor beyond it
--   breakpoints  { stat, at, bonusBelow, unit, label }: x (1 + bonusBelow) below `at`
--   pressure     { resource = "mana", level = 0..1, stats = { spirit = .5, ... } }: those
--                weights x (1 + level x scale)
--
-- Units: "pct" (and "skill") are measured in the client's converted value: hit/crit/haste in %,
-- expertise as GetExpertise reports it, defense in skill. The player's current value comes from
-- Core/Player.lua, and an item's rating points convert with the LIVE rating conversion (or the
-- estimated fallback). "points" are the item's own units (rating points, Spirit, ...), measured
-- from the player's current total (GetCombatRating, UnitStat, ...).
--
-- Value of a change: for each stat, the integral of weight x multiplier(x) over the measure, so
--   V(after) - V(before) = sum over stats of  w / per x integral(before -> after) of m(x) dx
-- where per = measure units per item point (1 for "points"). Stats without a cap or breakpoint
-- are linear (w x points), exactly the 0.1.x score.
--
-- Swap: with `old` = the equipped item(s) the new item replaces (Core/Score.lua picks them),
--   oldScore = V(current) - V(current - old)                 what the equipped item adds now
--   newScore = V(current - old + new) - V(current - old)     what the new item would add
--   newScore - oldScore = V(stats after swap) - V(stats now)
-- so an item that pushes past a cap only gets credit for the part below it, and losing a stat
-- that leaves you still capped costs ~nothing.
local _, ns = ...

local Engine = {}
ns.Engine = Engine

local Player = ns.Player

local ROLE_FLAVOR = { healer = "spell", caster = "spell", physical = "melee", tank = "melee" }
Engine.ROLE_FLAVOR = ROLE_FLAVOR

-- Default pressure scales: how much each regen stat's weight grows at full pressure.
local PRESSURE_SCALE = { spirit = 0.5, mp5 = 0.5, intellect = 0.25 }
Engine.PRESSURE_SCALE = PRESSURE_SCALE
local WEAKEST_LINK_AT = 0.5

---------------------------------------------------------------------------
-- Context: preset + snapshot -> effective weights and stat shapes
---------------------------------------------------------------------------
local ctxCache = {} -- [preset.id .. "|" .. snap.hash] = ctx (small: cleared when it grows)
local ctxCount = 0

local function buildShape(ctx, stat, cap, breakpoints)
	local snap, flavor = ctx.snap, ctx.flavor
	local unit = (cap and cap.unit) or (breakpoints[1] and breakpoints[1].unit) or "points"
	local shape = { stat = stat, unit = unit, cap = cap, breakpoints = {}, notes = {} }
	if unit == "points" then
		local amount, src = Player.Amount(snap, stat, flavor)
		shape.cur, shape.curSource = amount, src
		shape.per, shape.perSource = 1, "points"
		if amount == nil then
			shape.disabled = ("no current %s total on this client: scored linear"):format(stat)
			return shape
		end
	else
		local measure, key = Player.Measure(snap, stat, flavor)
		local conv, crKey = Player.Conversion(snap, stat, flavor)
		shape.cur, shape.curSource = measure, key and (key .. " <- " .. tostring(snap.src[key])) or nil
		shape.per = conv and conv.per
		shape.perSource = conv and (conv.source .. ", CR_" .. tostring(crKey)) or nil
		shape.estimated = conv and conv.source ~= "live"
		if measure == nil or not shape.per or shape.per <= 0 then
			shape.disabled = ("no current %s or conversion on this client: scored linear"):format(stat)
			return shape
		end
	end
	for _, bp in ipairs(breakpoints) do
		if (bp.unit or unit) == unit then
			shape.breakpoints[#shape.breakpoints + 1] = bp
		else
			shape.notes[#shape.notes + 1] = ("breakpoint at %s %s ignored: unit differs from the cap's (%s)"):format(tostring(bp.at), tostring(bp.unit), unit)
		end
	end
	-- Thresholds where the multiplier can change.
	local t = {}
	if cap then t[#t + 1] = cap.cap end
	for _, bp in ipairs(shape.breakpoints) do t[#t + 1] = bp.at end
	table.sort(t)
	shape.thresholds = t
	return shape
end

-- Multiplier at measure x (constant between thresholds).
local function multiplier(shape, x)
	local cap = shape.cap
	if cap and x >= cap.cap then return cap.overCapFactor end
	local m = 1
	for _, bp in ipairs(shape.breakpoints) do
		if x < bp.at then m = m * (1 + bp.bonusBelow) end
	end
	return m
end

-- Integral of the multiplier from a to b (signed).
local function integrate(shape, a, b)
	if a == b then return 0 end
	local sign = 1
	if b < a then a, b, sign = b, a, -1 end
	local total, x = 0, a
	for _, th in ipairs(shape.thresholds) do
		if th > x and th < b then
			total = total + (th - x) * multiplier(shape, (x + th) / 2)
			x = th
		end
	end
	total = total + (b - x) * multiplier(shape, (x + b) / 2)
	return sign * total
end
Engine.Integrate = integrate

-- Engine.Context(preset) -> ctx { preset, snap, flavor, w, pressureMult, shapes, mainStats }
function Engine.Context(preset)
	local snap = Player.Get()
	if not snap then return nil end -- stats secret and no earlier snapshot (0.2.1)
	local key = preset.id .. "|" .. preset.class .. "|" .. snap.hash
	local hit = ctxCache[key]
	if hit and hit.snap == snap then return hit end

	local ctx = { preset = preset, snap = snap, flavor = preset.flavor or ROLE_FLAVOR[preset.role] or "spell",
		w = {}, pressureMult = {}, shapes = {} }

	-- Pressure (mana users only).
	local pressure = preset.pressure
	local hasMana = (snap.v.mana or 0) > 0
	ctx.pressure = (pressure and hasMana) and pressure or nil
	for stat, w in pairs(preset.weights) do
		local mult = 1
		if ctx.pressure then
			local scale = (pressure.stats or PRESSURE_SCALE)[stat]
			if scale then mult = 1 + (pressure.level or 0) * scale end
		end
		ctx.pressureMult[stat] = mult
		ctx.w[stat] = w * mult
	end
	ctx.weakestLink = ctx.pressure and (ctx.pressure.level or 0) >= (ctx.pressure.weakestLinkAt or WEAKEST_LINK_AT)
		and (ctx.pressure.resource or "mana") or nil

	-- Shapes (caps and breakpoints).
	local bpByStat = {}
	for _, bp in ipairs(preset.breakpoints or {}) do
		bpByStat[bp.stat] = bpByStat[bp.stat] or {}
		table.insert(bpByStat[bp.stat], bp)
	end
	local stats = {}
	for stat in pairs(preset.caps or {}) do stats[stat] = true end
	for stat in pairs(bpByStat) do stats[stat] = true end
	for stat in pairs(stats) do
		ctx.shapes[stat] = buildShape(ctx, stat, preset.caps and preset.caps[stat], bpByStat[stat] or {})
	end

	-- Main stat(s): explicit, else the highest-weighted.
	local main = {}
	if type(preset.mainStat) == "string" then
		main[preset.mainStat] = true
	elseif type(preset.mainStat) == "table" then
		for _, s in ipairs(preset.mainStat) do main[s] = true end
	else
		local best = 0
		for _, w in pairs(preset.weights) do best = math.max(best, w) end
		for stat, w in pairs(preset.weights) do if best > 0 and w == best then main[stat] = true end end
	end
	ctx.mainStats = main

	if ctxCount > 50 then wipe(ctxCache); ctxCount = 0 end
	ctxCache[key] = ctx
	ctxCount = ctxCount + 1
	return ctx
end

function Engine.ClearCache()
	wipe(ctxCache)
	ctxCount = 0
end

---------------------------------------------------------------------------
-- Valuation
---------------------------------------------------------------------------
-- One stat: value of adding `add` points after removing `remove` points from the current state.
-- -> value, detail { before, after, per, shaped } (before/after in measure units when shaped)
local function statValue(ctx, stat, remove, add)
	local w = ctx.w[stat]
	if not w or w == 0 then return 0 end
	local shape = ctx.shapes[stat]
	if not shape or shape.disabled then return w * add end
	local per = shape.per
	local from = shape.cur - remove * per
	local to = from + add * per
	return w / per * integrate(shape, from, to), from, to
end

-- Engine.Marginal(ctx, removeStats, addStats) -> total, parts { [stat] = value }
-- = V(current - remove + add) - V(current - remove)
function Engine.Marginal(ctx, removeStats, addStats)
	local total, parts = 0, {}
	removeStats = removeStats or {}
	for stat, a in pairs(addStats) do
		if type(a) == "number" then
			local v = statValue(ctx, stat, removeStats[stat] or 0, a)
			if v ~= 0 then
				parts[stat] = v
				total = total + v
			end
		end
	end
	return total, parts
end

-- Engine.ItemScore(ctx, stats) -> what an equipped item adds now: V(current) - V(current - item)
function Engine.ItemScore(ctx, stats)
	return Engine.Marginal(ctx, stats, stats)
end

---------------------------------------------------------------------------
-- Comparison and the why line
---------------------------------------------------------------------------
local SIGN_MINUS = "-"

local function fmtAmount(n)
	n = math.abs(n)
	n = math.floor(n * 10 + 0.5) / 10
	return ns.FormatNumber(n)
end

local function fmtMeasure(x)
	x = math.abs(x)
	if x < 0.05 then return ("%.2f"):format(x) end
	return ("%.1f"):format(x)
end

local MEASURE_WORD = { hit = "hit", crit = "crit", haste = "haste", expertise = "expertise", defense = "defense",
	dodge = "dodge", parry = "parry", block = "block", armorPenetration = "armor pen" }

-- "+1.5% hit" / "-5 defense" for a change of `points` item points of a rating stat, or nil.
local function convertedText(ctx, stat, points, signed)
	local conv, crKey = Player.Conversion(ctx.snap, stat, ctx.flavor)
	if not conv then return nil end
	local amount = points * conv.per
	local unit = ns.Ratings.UNIT[crKey] or ""
	local sign = signed and (amount >= 0 and "+" or SIGN_MINUS) or ""
	local approx = conv.source ~= "live" and "~" or ""
	if unit == "%" then
		return ("%s%s%s%% %s"):format(sign, approx, fmtMeasure(amount), MEASURE_WORD[stat] or stat)
	end
	return ("%s%s%s%s"):format(sign, approx, fmtMeasure(amount), unit)
end

-- Extra conversions in parentheses for the why line: "(-0.2% crit, -180 mana)".
local function conversions(ctx, stat, d)
	local snap, out = ctx.snap, {}
	local function signed(x, fmt, approx)
		return (x >= 0 and "+" or SIGN_MINUS) .. (approx and "~" or "") .. fmt:format(math.abs(x))
	end
	if MEASURE_WORD[stat] then
		local t = convertedText(ctx, stat, d, true)
		if t then out[#out + 1] = t end
	elseif stat == "intellect" then
		local c = snap.conv.intCrit
		if c and ctx.flavor == "spell" then out[#out + 1] = signed(d * c.per, "%.2f%% crit", c.source ~= "live") end
		local m = snap.conv.manaPerInt
		if m then out[#out + 1] = signed(d * m.per, "%d mana", m.source ~= "live") end
	elseif stat == "agility" then
		local c = snap.conv.agiCrit
		if c and ctx.flavor ~= "spell" then out[#out + 1] = signed(d * c.per, "%.2f%% crit", c.source ~= "live") end
	elseif stat == "spirit" then
		local c = snap.conv.spiritMp5
		if c then out[#out + 1] = signed(d * c.per, "%.1f mp5 not casting", c.source ~= "live") end
	end
	if #out == 0 then return "" end
	return " (" .. table.concat(out, ", ") .. ")"
end

-- Engine.Compare(ctx, oldStats, newStats) -> cmp
--   cmp.oldScore, cmp.newScore, cmp.oldParts, cmp.newParts
--   cmp.stats[stat] = { d, w, naive, value, before, after, cap, shaped }   (per stat, sorted list in cmp.list)
--   cmp.candidates = { { stat, kind, importance, text } ... } sorted, cmp.why = the chosen one or nil
function Engine.Compare(ctx, oldStats, newStats)
	oldStats = oldStats or {}
	local cmp = { stats = {}, list = {} }
	cmp.oldScore, cmp.oldParts = Engine.Marginal(ctx, oldStats, oldStats)
	cmp.newScore, cmp.newParts = Engine.Marginal(ctx, oldStats, newStats)

	local seen = {}
	local function consider(stat)
		if seen[stat] then return end
		seen[stat] = true
		local w = ctx.w[stat]
		local d = (newStats[stat] or 0) - (oldStats[stat] or 0)
		if not w or w == 0 or type(d) ~= "number" then return end
		local value = (cmp.newParts[stat] or 0) - (cmp.oldParts[stat] or 0)
		local e = { stat = stat, d = d, w = w, naive = w * d, value = value }
		local shape = ctx.shapes[stat]
		if shape and not shape.disabled then
			e.shaped = true
			e.before = shape.cur
			e.after = shape.cur + d * shape.per
			e.cap = shape.cap
			e.shape = shape
		end
		cmp.stats[stat] = e
		cmp.list[#cmp.list + 1] = e
	end
	for stat in pairs(newStats) do consider(stat) end
	for stat in pairs(oldStats) do consider(stat) end
	table.sort(cmp.list, function(a, b)
		if math.abs(a.value) ~= math.abs(b.value) then return math.abs(a.value) > math.abs(b.value) end
		return a.stat < b.stat
	end)

	-- Why candidates
	local cands = {}
	for _, e in ipairs(cmp.list) do
		if e.d ~= 0 then
			local label = ns.StatKeys.Label(e.stat)
			local amount = fmtAmount(e.d)
			local cap = e.cap
			local c
			if cap and e.d > 0 and e.after > cap.cap and math.abs(e.naive - e.value) > 0.001 then
				local wasted = e.after - math.max(cap.cap, e.before)
				if e.before < cap.cap then
					c = { kind = "overcap", text = ("Pushes you %s%s over the %s (wasted)"):format(fmtMeasure(wasted),
						e.shape.unit == "pct" and "%" or (" " .. (MEASURE_WORD[e.stat] or label)), cap.label) }
				else
					c = { kind = "overcap", text = ("%s, but you're already at the %s (wasted)"):format(
						convertedText(ctx, e.stat, e.d, true) or ("+" .. amount .. " " .. label), cap.label) }
				end
				c.importance = math.abs(e.naive - e.value)
			elseif cap and e.d < 0 and e.after >= cap.cap then
				c = { kind = "stillcapped", text = ("%s, but you'd still be capped"):format(
					convertedText(ctx, e.stat, e.d, true) or (SIGN_MINUS .. amount .. " " .. label)) }
				c.importance = math.abs(e.naive - e.value)
			else
				local bp
				if e.shaped and e.d > 0 then
					for _, b in ipairs(e.shape.breakpoints) do
						if e.before < b.at then bp = b break end
					end
				end
				c = { importance = math.abs(e.value) }
				if e.d > 0 and ctx.mainStats[e.stat] then
					c.kind, c.text = "main", ("+%s %s — your main stat"):format(amount, label)
				elseif bp then
					c.kind, c.text = "breakpoint", ("+%s %s — you're below the %s"):format(amount, label, bp.label or "breakpoint")
				elseif e.d > 0 and ctx.weakestLink and (ctx.pressureMult[e.stat] or 1) > 1 then
					c.kind, c.text = "pressure", ("+%s %s — %s is your weakest link"):format(amount, label, ctx.weakestLink)
				elseif e.d > 0 then
					c.kind, c.text = "gain", ("+%s %s%s"):format(amount, label, conversions(ctx, e.stat, e.d))
				else
					c.kind, c.text = "loss", ("Loses %s %s%s"):format(amount, label, conversions(ctx, e.stat, e.d))
				end
			end
			c.stat = e.stat
			local situational = ns.StatKeys.SITUATIONAL[e.stat]
			if situational then c.text = c.text .. (" (vs %s only)"):format(situational) end
			cands[#cands + 1] = c
		end
	end
	table.sort(cands, function(a, b)
		if a.importance ~= b.importance then return a.importance > b.importance end
		return a.stat < b.stat
	end)
	cmp.candidates = cands
	if cands[1] and cands[1].importance > 0 then cmp.why = cands[1] end
	return cmp
end

---------------------------------------------------------------------------
-- Dump lines
---------------------------------------------------------------------------
local num = function(x) return ns.Player.Num(x) end

-- Engine.ContextLines(add, ctx, indent): weights, pressure and every shape with its sources.
function Engine.ContextLines(add, ctx, indent)
	local p = ctx.preset
	add("%spreset %s (%s), rating flavor %s", indent, p.id, p.source, ctx.flavor)
	if p.pressure then
		add("%spressure: %s level %.2f%s -> weights x %s", indent, tostring(p.pressure.resource or "mana"), p.pressure.level or 0,
			ctx.pressure and "" or " (inactive: no mana)", (function()
				local parts = {}
				for stat, m in pairs(ctx.pressureMult) do if m ~= 1 then parts[#parts + 1] = ("%s %.2f"):format(stat, m) end end
				table.sort(parts)
				return #parts > 0 and table.concat(parts, ", ") or "none"
			end)())
		if ctx.weakestLink then add("%s  (%s counts as the weakest link in the why line)", indent, ctx.weakestLink) end
	end
	local names = {}
	for stat in pairs(ctx.shapes) do names[#names + 1] = stat end
	table.sort(names)
	for _, stat in ipairs(names) do
		local s = ctx.shapes[stat]
		local capText = s.cap and ("cap %s %s (x%.2f over, %s%s)"):format(num(s.cap.cap), s.unit, s.cap.overCapFactor, s.cap.label,
			s.cap.assumed and ", ASSUMED" or "") or "no cap"
		local bps = {}
		for _, bp in ipairs(s.breakpoints) do
			bps[#bps + 1] = ("below %s: x%.2f (%s%s)"):format(num(bp.at), 1 + bp.bonusBelow, bp.label or "breakpoint", bp.assumed and ", ASSUMED" or "")
		end
		add("%s%s: %s%s", indent, stat, capText, #bps > 0 and ("; " .. table.concat(bps, "; ")) or "")
		if s.disabled then
			add("%s  %s", indent, s.disabled)
		else
			add("%s  now %s %s (%s); %s per item point (%s)", indent, num(s.cur), s.unit, tostring(s.curSource),
				s.per and ("%.4f"):format(s.per) or "?", tostring(s.perSource))
		end
		for _, n in ipairs(s.notes) do add("%s  %s", indent, n) end
	end
end

-- Engine.CompareLines(add, ctx, cmp, indent): the per-stat math and the why candidates.
function Engine.CompareLines(add, ctx, cmp, indent)
	add("%sper stat (d = new - equipped; value = change in score after the swap; naive = weight x d):", indent)
	for _, e in ipairs(cmp.list) do
		local extra = ""
		if e.shaped then
			extra = ("   %s %s -> %s%s"):format(e.shape.unit, num(e.before), num(e.after),
				e.cap and (" (cap %s%s)"):format(num(e.cap.cap), math.abs(e.naive - e.value) > 0.001 and ", CLIPPED" or "") or "")
		end
		local pm = ctx.pressureMult[e.stat]
		add("%s  %-20s d %7s  w %.3f%s  naive %8.2f  value %8.2f%s", indent, e.stat, num(e.d), e.w,
			(pm and pm ~= 1) and (" (pressure x%.2f)"):format(pm) or "", e.naive, e.value, extra)
	end
	add("%sequipped adds %.2f now; new item would add %.2f", indent, cmp.oldScore, cmp.newScore)
	add("%swhy candidates (most important first):", indent)
	if #cmp.candidates == 0 then add("%s  (none)", indent) end
	for i, c in ipairs(cmp.candidates) do
		add("%s  %s%-11s %8.2f  %s", indent, (cmp.why == c) and "> " or "  ", c.kind, c.importance, c.text)
		if i >= 8 then break end
	end
end
