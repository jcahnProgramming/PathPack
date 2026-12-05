-- PathPack - Gear: slash commands.
--   /ppgear                  open the Gear settings page (PathPack window, or the Blizzard
--                            options panel without PathPack); status if neither can open
--   /ppgear status           version, PathPack core, class, preset, weights source, tooltip hook
--   /ppgear presets          the presets for your class (current one marked)
--   /ppgear preset <name>    pick a preset: full id, preset name, or a unique part of it
--                            ("renew", "dps - raid"); saved per character
--   /ppgear dumpitem [link]  the item's raw GetItemStats table (with how each key maps), its
--                            score and tooltip text, written to the debug log. Without a link:
--                            the item under the mouse, or the last item tooltip shown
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
	line(("Stats API: %s. Items read: %d, results cached: %d. Unknown stat keys this session: %s"):format(ns.Stats.API_NAME,
		ns.Stats.CacheCount(), ns.Score.CacheCount(), #unknown > 0 and table.concat(unknown, ", ") or "none"))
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

local function dumpItem(rest)
	local link, where = linkFromArgs(rest), "from the command"
	if not link then link, where = hoveredLink() end
	if not link then
		ns.Print("Hover an item (or its link) and type /ppgear dumpitem, or /ppgear dumpitem <shift-click an item link>.")
		return
	end

	local out = {}
	local function add(fmt, ...) out[#out + 1] = select("#", ...) > 0 and fmt:format(...) or fmt end
	local itemString = link:match("item:[%-%d:]+") or link
	local info = ns.Stats.Info(link)
	add("/ppgear dumpitem (%s): %s", where, itemString)
	if not info then
		add("  not an item link the client knows")
	else
		add("  item %s, equipLoc %s, class %s / subclass %s, required level %s, loaded %s", tostring(info.itemID), tostring(info.equipLoc),
			tostring(info.classID), tostring(info.subclassID), tostring(info.minLevel), info.loaded and "yes" or "NO (asked the client; run again in a second)")
	end
	local raw = ns.Stats.Raw(link)
	if not raw then
		add("  %s returned nothing (item not loaded yet, or no stats)", ns.Stats.API_NAME)
	else
		local keys = {}
		for k in pairs(raw) do keys[#keys + 1] = k end
		table.sort(keys)
		add("  %s returned %d keys:", ns.Stats.API_NAME, #keys)
		for _, k in ipairs(keys) do
			add("    %s = %s   %s", tostring(k), tostring(raw[k]), ns.StatKeys.Describe(k))
		end
		local stats, unknown = ns.StatKeys.Translate(raw, itemString)
		local names = {}
		for s in pairs(stats) do names[#names + 1] = s end
		table.sort(names)
		local parts = {}
		for _, s in ipairs(names) do parts[#parts + 1] = s .. " " .. ns.FormatNumber(stats[s]) end
		add("  translated: %s", #parts > 0 and table.concat(parts, ", ") or "(nothing)")
		if #unknown > 0 then add("  UNKNOWN keys: %s (add them to Data/StatKeys.lua)", table.concat(unknown, ", ")) end

		local preset = ns.Presets.Current()
		if preset then
			local contrib = {}
			for _, s in ipairs(names) do
				local w = preset.weights[s]
				if w and w ~= 0 then contrib[#contrib + 1] = ("%s %s x %s"):format(s, ns.FormatNumber(stats[s]), tostring(w)) end
			end
			add("  score with %s (%s): %.2f = %s", preset.id, preset.source, ns.Score.Of(stats, preset.weights),
				#contrib > 0 and table.concat(contrib, " + ") or "0 (no weighted stats)")
		end
		local result = info and ns.Score.Evaluate(link)
		if result then
			local main, why = ns.Score.Format(result)
			add("  tooltip line (no tooltip checks): %s%s", main, why and (" / " .. why) or "")
		elseif info and not ns.Score.IsGear(info.equipLoc) then
			add("  not scored: %s isn't a gear slot PathPack - Gear scores", tostring(info.equipLoc))
		end
	end
	add("  tooltip text (C_TooltipInfo.GetHyperlink):")
	for _, text in ipairs(tooltipTextLines(link)) do add("    %s", text) end

	if ns.HasDebugLog() then
		ns.Log(table.concat(out, "\n"))
		ns.OpenLog()
	else
		ns.Print("dumpitem (PathPack isn't installed, so this goes to chat):")
		for _, text in ipairs(out) do print(text) end
	end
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
	line("/ppgear dumpitem [link] - raw item stats to the debug log (hover an item or pass a link)")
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
	elseif cmd == "debug" or cmd == "log" then
		openDebug()
	else
		printHelp()
	end
end

SLASH_PATHPACKGEAR1 = "/ppgear"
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
