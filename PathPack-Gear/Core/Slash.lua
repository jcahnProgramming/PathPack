-- PathPack - Gear: slash commands.
--   /ppgear                  open the Gear settings page (PathPack window, or the Blizzard
--                            options panel without PathPack); status if neither can open
--   /ppgear status           version, PathPack core, class, preset, weights source, tooltip hook
--   /ppgear presets          the presets for your class (current one marked)
--   /ppgear preset <name>    pick a preset: full id, preset name, or a unique part of it
--                            ("renew", "dps - raid"); saved per character
--   /ppgear dumpitem [link]  the item's raw GetItemStats table (with how each key maps), the full
--                            stat-engine math (current stats used, stats after the swap, per-stat
--                            value with cap clipping, conversions and their source, the why
--                            candidates) and the tooltip text, written to the debug log. Without
--                            a link: the item under the mouse, or the last item tooltip shown
--   /ppgear dumpequipped     every equipped slot (id, link, raw stats, mapped stats, what it adds
--                            now under the current preset, per stat) and the total, to the log
--   /ppgear stats            the current stats snapshot (and which API gave each value), combat
--                            ratings and the rating -> % conversions (live or estimated), to the log
--   /ppgear debug            open the debug log filtered to PathPack - Gear (without PathPack:
--                            the last lines of the built-in buffer, in chat)
--   /ppgear help             list commands
-- Status and lists stay in chat (short, meant to be read there); diagnostics go to the log.
local _, ns = ...

local line = ns.Line

local function presetLabel(preset)
	if not preset then return "none for this class" end
	return ("%s (%s weights)"):format(preset.id, preset.source)
end

local function printStatus()
	ns.Print(("%s status."):format(ns.FormatVersion(ns.VERSION)))
	line("PathPack core: " .. (ns.hasCore and (("v%s, settings page, theme and debug log in use"):format(tostring(ns.PathPack.VERSION)))
		or tostring(ns.coreNote)))
	local classFile = ns.PlayerClass()
	local className = UnitClass("player")
	local presets = ns.Presets.ForClass(classFile)
	line(("Class: %s (%s), %d presets"):format(tostring(className), tostring(classFile), #presets))
	local preset = ns.Presets.Current()
	line("Preset: " .. presetLabel(preset) .. (ns:GetCharDB() and ns:GetCharDB().preset and "" or " (class default)"))
	if preset then
		local source = preset.source == "researched" and "|cff40ff40researched|r"
			or (preset.source == "generic" and "|cffff9933generic role fallback (placeholder)|r" or "|cffff9933placeholder|r")
		line("Weights source: " .. source)
	end
	line(("Tooltip: %s, why line %s. Hook: %s"):format(ns.GetSetting("showTooltip") and "on" or "|cffff5050off|r",
		ns.GetSetting("showWhy") and "on" or "off", ns.Tooltip.method))
	local unknown = {}
	for key in pairs(ns.StatKeys.unknownSeen) do unknown[#unknown + 1] = key end
	table.sort(unknown)
	line(("Stats API: %s. Items read: %d, loading: %d, results cached: %d. Unknown stat keys this session: %s"):format(ns.Stats.API_NAME,
		ns.Stats.CacheCount(), ns.Stats.LoadingCount(), ns.Score.CacheCount(), #unknown > 0 and table.concat(unknown, ", ") or "none"))
	local snap, cachedStats = ns.Player.Get()
	local live, est = 0, 0
	for _, c in pairs(snap and snap.conv or {}) do
		if c.source == "live" then live = live + 1 else est = est + 1 end
	end
	line(("Stat engine: snapshot #%d%s, conversions %d live / %d estimated; %s. /ppgear stats for details"):format(ns.Player.Builds(),
		not snap and " (none: stats secret right now)" or (cachedStats and " (cached)" or ""), live, est, ns.Player.SecretText()))
end

local function listPresets()
	local presets = ns.Presets.ForClass()
	if #presets == 0 then
		ns.Print("No presets for your class.")
		return
	end
	local current = ns.Presets.Current()
	ns.Print(("Presets for %s (pick with /ppgear preset <name>):"):format(UnitClass("player")))
	for _, p in ipairs(presets) do
		local mark = (p == current) and "|cff40ff40>|r " or "  "
		line(("%s%s |cff9d9d9d(%s)|r"):format(mark, p.id, p.source))
	end
end

local function setPreset(query)
	if query == "" then
		ns.Print("Usage: /ppgear preset <name>. /ppgear presets lists them.")
		return
	end
	local preset, matches = ns.Presets.Find(query)
	if preset then
		ns.Presets.Set(preset)
		ns.Print("Preset: " .. presetLabel(preset))
	elseif #matches > 1 then
		ns.Print(("\"%s\" matches more than one preset:"):format(query))
		for _, p in ipairs(matches) do line(p.id) end
	else
		ns.Print(("No preset matches \"%s\". /ppgear presets lists them."):format(query))
	end
end

---------------------------------------------------------------------------
-- dumpitem
---------------------------------------------------------------------------
local function linkFromArgs(rest)
	if rest == "" then return nil end
	local link = rest:match("(|c%x+|Hitem:.-|h.-|h|r)") or rest:match("(|Hitem:.-|h.-|h)")
	if link then return link end
	local id = tonumber(rest:match("^item:(%d+)") or rest:match("^(%d+)$"))
	if id then
		local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
		local _, l = getInfo(id)
		return l or ("item:" .. id)
	end
	return nil
end

local function hoveredLink()
	if GameTooltip and GameTooltip:IsShown() then
		local ok, _, link
		if TooltipUtil and TooltipUtil.GetDisplayedItem then
			ok, _, link = pcall(TooltipUtil.GetDisplayedItem, GameTooltip)
		end
		if not (ok and link) and GameTooltip.GetItem then
			ok, _, link = pcall(GameTooltip.GetItem, GameTooltip)
		end
		if ok and link then return link, "under the mouse" end
	end
	if ns.lastHoveredLink then return ns.lastHoveredLink, "last item tooltip shown" end
	return nil
end

local function tooltipTextLines(link)
	local out = {}
	if not (C_TooltipInfo and C_TooltipInfo.GetHyperlink) then
		out[1] = "(C_TooltipInfo.GetHyperlink not available on this client)"
		return out
	end
	local ok, data = pcall(C_TooltipInfo.GetHyperlink, link)
	if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then
		out[1] = "(no tooltip data: " .. tostring(ok and "empty" or data) .. ")"
		return out
	end
	for i, l in ipairs(data.lines) do
		local left, right = l.leftText, l.rightText
		local text = tostring(left or "")
		if right and right ~= "" then text = text .. "   ||   " .. tostring(right) end
		out[#out + 1] = ("%2d: %s"):format(i, text)
	end
	return out
end

local SLOT_NAMES = {
	"head", "neck", "shoulder", "shirt", "chest", "waist", "legs", "feet", "wrist", "hands",
	"ring 1", "ring 2", "trinket 1", "trinket 2", "back", "main hand", "off hand", "ranged/relic", "tabard",
}

local function newOutput()
	local out = {}
	local function add(fmt, ...)
		out[#out + 1] = select("#", ...) > 0 and fmt:format(...) or fmt
	end
	return out, add
end

-- Debug log with PathPack (then opened), chat without it.
local function emit(out, what)
	if ns.HasDebugLog() then
		ns.Log(table.concat(out, "\n"))
		ns.OpenLog()
	else
		ns.Print(what .. " (PathPack isn't installed, so this goes to chat):")
		for _, text in ipairs(out) do print(text) end
	end
end

-- Item facts, read state, raw stats (each key's mapping), mapped stats and score. -> info | nil
local function itemLines(add, link, indent)
	local itemString = link:match("item:[%-%d:]+") or link
	local info = ns.Stats.Info(link)
	add("%s%s", indent, itemString)
	if not info then
		add("%snot an item link the client knows", indent)
		return nil
	end
	add("%sitem %s, equipLoc %s, class %s / subclass %s, required level %s, item info loaded %s", indent, tostring(info.itemID),
		tostring(info.equipLoc), tostring(info.classID), tostring(info.subclassID), tostring(info.minLevel), info.loaded and "yes" or "no")
	local direct = ns.Stats.Raw(link)
	local directCount = 0
	if direct then for _ in pairs(direct) do directCount = directCount + 1 end end
	add("%s%s(full link): %s", indent, ns.Stats.API_NAME, direct and (directCount .. " keys") or "nil")

	local got, state = ns.Stats.Get(link)
	if not got then
		add("%sstate: %s%s", indent, state, state == "loading" and " (load requested; run again in a second)" or "")
		return info
	end
	add("%sstate: ready, stats read via %s", indent, tostring(got.readVia))
	local keys = {}
	for k in pairs(got.raw) do keys[#keys + 1] = k end
	table.sort(keys)
	for _, k in ipairs(keys) do
		add("%s  %s = %s   %s", indent, tostring(k), tostring(got.raw[k]), ns.StatKeys.Describe(k))
	end
	local names = {}
	for stat in pairs(got.stats) do names[#names + 1] = stat end
	table.sort(names)
	local parts = {}
	for _, stat in ipairs(names) do parts[#parts + 1] = stat .. " " .. ns.FormatNumber(got.stats[stat]) end
	add("%smapped: %s", indent, #parts > 0 and table.concat(parts, ", ") or "(nothing)")
	if #got.unknown > 0 then add("%sUNKNOWN keys: %s (add them to Data/StatKeys.lua)", indent, table.concat(got.unknown, ", ")) end

	local preset = ns.Presets.Current()
	local ctx = preset and ns.Engine.Context(preset)
	if ctx then
		local contrib = {}
		for _, stat in ipairs(names) do
			local w = ctx.w[stat]
			if w and w ~= 0 then contrib[#contrib + 1] = ("%s %s x %.3f"):format(stat, ns.FormatNumber(got.stats[stat]), w) end
		end
		add("%sflat score (weights x stats, no caps): %.2f = %s", indent, ns.Score.Of(got.stats, ctx.w),
			#contrib > 0 and table.concat(contrib, " + ") or "0 (no weighted stats)")
	end
	return info, got
end

-- Current amount -> after the swap for every stat that changes, with converted values.
local function swapLines(add, ctx, cmp, indent)
	local snap = ctx.snap
	add("%sstats now -> after the swap (player totals; converted values use the %s flavor):", indent, ctx.flavor)
	for _, e in ipairs(cmp.list) do
		local now, src = ns.Player.Amount(snap, e.stat, ctx.flavor)
		local text = ("%s  %-20s %s"):format(indent, e.stat, now and ("%s -> %s   (%s)"):format(ns.Player.Num(now), ns.Player.Num(now + e.d), src)
			or ("%+g (no client total)"):format(e.d))
		local conv, crKey = ns.Player.Conversion(snap, e.stat, ctx.flavor)
		if conv then
			local measure, mkey = ns.Player.Measure(snap, e.stat, ctx.flavor)
			local unit = ns.Ratings.UNIT[crKey] or ""
			text = text .. ("; %s %s -> %s%s, %.4f%s per point [%s: %s]"):format(mkey or crKey, ns.Player.Num(measure or 0),
				ns.Player.Num((measure or 0) + e.d * conv.per), unit, conv.per, unit, conv.source, conv.note)
		end
		add("%s", text)
	end
end

local function dumpItem(rest)
	local link, where = linkFromArgs(rest), "from the command"
	if not link then link, where = hoveredLink() end
	if not link then
		ns.Print("Hover an item (or its link) and type /ppgear dumpitem, or /ppgear dumpitem <shift-click an item link>.")
		return
	end

	local out, add = newOutput()
	add("/ppgear dumpitem (%s):", where)
	local info = itemLines(add, link, "  ")
	if info then
		local result = ns.Score.Evaluate(link)
		if result then
			add("  comparison (%s): kind %s", result.preset.id, result.kind)
			if result.kind == "loading" then
				add("    the item or an equipped item it's compared with is still loading; run again in a second")
			elseif result.newScore then
				if #result.items == 0 then
					add("    compared with: %s", result.against or "?")
				end
				for _, item in ipairs(result.items or {}) do
					add("    compared with slot %d (%s): %s, adds %.2f now on its own", item.slot, SLOT_NAMES[item.slot] or "?",
						item.link:match("item:[%-%d:]+") or item.link, item.score)
				end
				add("  stat engine:")
				ns.Engine.ContextLines(add, result.ctx, "    ")
				swapLines(add, result.ctx, result.cmp, "    ")
				ns.Engine.CompareLines(add, result.ctx, result.cmp, "    ")
				add("    this item would add: %.2f", result.newScore)
				if result.oldScore then add("    equipped (%s) adds: %.2f", tostring(result.against), result.oldScore) end
				add("    all equipped gear adds: %.2f", result.total or 0)
				if result.pct then
					add("    result: %+.1f%% = %s", result.pct, result.kind == "pct" and "(new - equipped) / equipped" or "new / all equipped gear")
				end
				add("    (full stats snapshot: /ppgear stats)")
			end
			local main, why = ns.Score.Format(result)
			add("  tooltip line (no tooltip red-line check): %s%s", main, why and (" / " .. why) or "")
		elseif not ns.Score.IsGear(info.equipLoc) then
			add("  not scored: %s isn't a gear slot PathPack - Gear scores", tostring(info.equipLoc))
		end
	end
	add("  tooltip text (C_TooltipInfo.GetHyperlink):")
	for _, text in ipairs(tooltipTextLines(link)) do add("    %s", text) end
	emit(out, "dumpitem")
end

local function dumpEquipped()
	local preset = ns.Presets.Current()
	local out, add = newOutput()
	add("/ppgear dumpequipped (preset %s):", preset and (preset.id .. ", " .. preset.source) or "none")
	local ctx = preset and ns.Engine.Context(preset)
	if ctx then ns.Engine.ContextLines(add, ctx, "  ") end
	for slot = 1, 19 do
		local link = GetInventoryItemLink("player", slot)
		if not link then
			add("  slot %d (%s): empty", slot, SLOT_NAMES[slot] or "?")
		else
			add("  slot %d (%s): %s", slot, SLOT_NAMES[slot] or "?", link)
			local _, got = itemLines(add, link, "    ")
			if ctx and got then
				local score, parts = ns.Engine.ItemScore(ctx, got.stats)
				local list = {}
				for stat, v in pairs(parts) do
					local flat = (ctx.w[stat] or 0) * (got.stats[stat] or 0)
					list[#list + 1] = ("%s %.2f%s"):format(stat, v, math.abs(flat - v) > 0.001 and (" (flat %.2f, CLIPPED)"):format(flat) or "")
				end
				table.sort(list)
				add("    adds now (stat engine): %.2f = %s", score, #list > 0 and table.concat(list, " + ") or "0")
			end
		end
	end
	if ctx then
		local gear = ns.Score.GearStats()
		if gear then
			local total, parts = ns.Engine.ItemScore(ctx, gear)
			add("  all equipped gear adds (slots 1-18 except the shirt): %.2f (flat %.2f)", total, ns.Score.Of(gear, ctx.w))
			local cmp = ns.Engine.Compare(ctx, gear, {})
			for _, e in ipairs(cmp.list) do
				if e.shaped then
					add("    %s: %s %s now, %s without gear; gear adds %.2f (flat %.2f)", e.stat, ns.Player.Num(e.before), e.shape.unit,
						ns.Player.Num(e.after), parts[e.stat] or 0, -e.naive)
				end
			end
		else
			add("  all equipped gear: not available, an equipped item is still loading; run again in a second")
		end
	end
	emit(out, "dumpequipped")
end

local function dumpStats()
	local out, add = newOutput()
	add("/ppgear stats:")
	ns.Player.DumpLines(add)
	local preset = ns.Presets.Current()
	local ctx = preset and ns.Engine.Context(preset)
	if ctx then ns.Engine.ContextLines(add, ctx, "  ") end
	emit(out, "stats")
end

---------------------------------------------------------------------------
-- debug
---------------------------------------------------------------------------
local FALLBACK_SHOWN = 20

local function openDebug()
	if ns.OpenLog() then return end
	local log = ns.fallbackLog
	ns.Print(("The debug log window needs PathPack. Last %d of %d lines here:"):format(math.min(FALLBACK_SHOWN, #log), #log))
	for i = math.max(1, #log - FALLBACK_SHOWN + 1), #log do print("  " .. log[i]) end
end

---------------------------------------------------------------------------
-- Dispatch
---------------------------------------------------------------------------
local function printHelp()
	ns.Print(ns.FormatVersion(ns.VERSION) .. " commands:")
	line("/ppgear - open the Gear settings")
	line("/ppgear status - version, class, preset, weights source, tooltip hook")
	line("/ppgear presets - list your class's presets")
	line("/ppgear preset <name> - pick a preset (e.g. /ppgear preset renew)")
	line("/ppgear dumpitem [link] - raw item stats and what it's compared with, to the debug log")
	line("/ppgear dumpequipped - every equipped slot's stats and what it adds, plus the total, to the debug log")
	line("/ppgear stats - your current stats, ratings and conversions, to the debug log")
	line("/ppgear debug - open the debug log for PathPack - Gear")
end

local function handleSlash(msg)
	local raw = strtrim(msg or "")
	local cmd, rest = raw:match("^(%S*)%s*(.-)$")
	cmd = (cmd or ""):lower()
	if cmd == "" or cmd == "show" or cmd == "open" or cmd == "settings" or cmd == "config" then
		if not (ns.OpenSettings and ns.OpenSettings()) then printStatus() end
	elseif cmd == "status" then
		printStatus()
	elseif cmd == "presets" then
		listPresets()
	elseif cmd == "preset" then
		setPreset(rest)
	elseif cmd == "dumpitem" or cmd == "dump" then
		dumpItem(rest)
	elseif cmd == "dumpequipped" or cmd == "dumpgear" then
		dumpEquipped()
	elseif cmd == "stats" then
		dumpStats()
	elseif cmd == "debug" or cmd == "log" then
		openDebug()
	else
		printHelp()
	end
end

SLASH_PATHPACKGEAR1 = "/ppgear"
SLASH_PATHPACKGEAR2 = "/pggear" -- common typo; same commands
SlashCmdList.PATHPACKGEAR = function(msg) ns.SafeCall(handleSlash, msg) end

-- Lines for the header of every debug log copy.
if ns.HasDebugLog() and type(ns.PathPack.AddDebugLogHeader) == "function" then
	ns.PathPack:AddDebugLogHeader(ns.LOG_SOURCE, function()
		local preset = ns.Presets.Current()
		return {
			("%s, schema %s / character %s, tooltip hook %s, stats API %s"):format(ns.FormatVersion(ns.VERSION),
				tostring(ns:GetDB() and ns:GetDB().schemaVersion), tostring(ns:GetCharDB() and ns:GetCharDB().schemaVersion),
				ns.Tooltip.method, ns.Stats.API_NAME),
			("preset %s, tooltip %s, why %s, %d items read, %d results cached"):format(presetLabel(preset),
				ns.GetSetting("showTooltip") and "on" or "off", ns.GetSetting("showWhy") and "on" or "off",
				ns.Stats.CacheCount(), ns.Score.CacheCount()),
		}
	end)
end
