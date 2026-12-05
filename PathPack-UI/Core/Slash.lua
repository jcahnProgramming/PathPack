-- PathPack - UI: slash commands.
--   /ppui              open the UI Profiles page of the PathPack settings window
--   /ppui save <name>  save the current UI as a new profile (same as the page's Save button)
--   /ppui status       version, schemas, character, discovery, registered addons, profiles and size
--   /ppui debug        name / realm / ruleset API results, every AceDB database's keys and the
--                      storage key, written to PathPack's debug log (opened filtered to
--                      PathPack - UI); printed to chat only when PathPack is too old to have it
--   /ppui status stays in chat: it's short and meant to be read there.
--   /ppui help         list commands
local _, ns = ...
if not ns.ok then return end

local PathPackUI = ns.PathPackUI

local function line(text)
	print("  " .. text)
end

local function printStatus()
	ns.Print(("%s status."):format(ns.FormatVersion(PathPackUI.VERSION) or "dev"))
	local db, charDB = ns:GetDB(), ns:GetCharDB()
	if db and charDB then
		line(("Schema: account %s, character %s (this version: %d / %d)"):format(
			tostring(db.schemaVersion), tostring(charDB.schemaVersion), ns.SCHEMA_VERSION, ns.CHAR_SCHEMA_VERSION))
	else
		line("Schema: SavedVariables not loaded yet")
	end

	local key = ns.Character.Key()
	local total, shared = 0, 0
	for _, db in pairs(ns.Character.AceDBDatabases()) do
		total = total + 1
		if ns.Character.DescribeAceDB(db).sharedCharKey then shared = shared + 1 end
	end
	line(("Character: %s (storage key %q; AceDB databases: %d, %s)"):format(ns.Character.CurrentDisplay(), key, total,
		shared > 0 and ("|cffe05a5a%d with a shared key|r"):format(shared) or "none with a shared key"))

	local discovery = ns.Discovery.Get()
	local mode, detail = ns.Discovery.GetMetadataMode()
	line(("SavedVariables source: %s (%s)"):format(
		mode == "runtime" and "runtime .toc metadata" or (mode == "fallback" and "fallback: registry, known-addons table, AceDB, added globals" or "not probed yet"),
		tostring(detail or "-")))
	if discovery then
		local chosen = #ns.Discovery.GetChosen()
		line(("Detected addons: %d (%d ticked for saving)%s"):format(#discovery.list, chosen,
			discovery.aceDBAvailable and "" or "; AceDB-3.0 not loaded"))
	else
		line("Detected addons: not yet (waiting for login)")
	end

	local count = PathPackUI:GetRegisteredCount()
	if count > 0 then
		line(("Registered addons: %d (%s)"):format(count, table.concat(ns.registrationOrder, ", ")))
	else
		line("Registered addons: 0")
	end
	line(("Profiles: %d, stored size about %s"):format(ns:CountProfiles(), ns.Profiles.FormatBytes(ns.Profiles.TotalBytes())))
	if ns.Profiles.IsBusy() then
		local state = ns.Capture.GetState()
		line(("Capture running: %d of %d tables%s"):format(state and state.index or 0, state and state.count or 0,
			(state and state.paused) and " (paused for combat)" or ""))
	end
	line("Settings page: " .. (ns.pageRegistered and "Interface > UI Profiles"
		or "|cffff4040not available|r (this PathPack has no RegisterSettingsPage; update PathPack)"))
end

local function save(name)
	local ok, err = ns.Profiles.Save(name)
	if ok then
		ns.Print(("Capturing \"%s\"... (%d addons)"):format(strtrim(name), #ns.Discovery.GetChosen()))
	else
		ns.Print(err)
	end
end

local function handleSlash(msg)
	local raw = strtrim(msg or "")
	local cmd, rest = raw:match("^(%S*)%s*(.-)$")
	cmd = (cmd or ""):lower()
	if cmd == "" or cmd == "show" or cmd == "open" then
		if not ns.OpenPage() then
			ns.Print("The UI Profiles page needs a newer PathPack (with RegisterSettingsPage). /ppui status and /ppui save still work.")
		end
	elseif cmd == "status" then
		printStatus()
	elseif cmd == "debug" then
		local lines = ns.Character.DebugLines()
		if ns.HasDebugLog() then
			local core = ns.PathPack
			core:DebugLog(ns.LOG_SOURCE, ("/ppui debug (%s):"):format(ns.Character.CurrentDisplay()))
			for _, text in ipairs(lines) do core:DebugLog(ns.LOG_SOURCE, "  " .. text) end
			core:OpenDebugLog(ns.LOG_SOURCE)
		else
			ns.Print("Your PathPack is too old for the debug log window; update PathPack. Printing here instead:")
			for _, text in ipairs(lines) do line(text) end
		end
	elseif cmd == "save" then
		if rest == "" then
			ns.Print("Usage: /ppui save <profile name>")
		else
			save(rest)
		end
	else
		ns.Print((ns.FormatVersion(PathPackUI.VERSION) or "dev") .. " commands:")
		line("/ppui - open the UI Profiles page in the PathPack settings")
		line("/ppui save <name> - save the current UI as a new profile (ticked addons)")
		line("/ppui status - version, schemas, character, detected addons, profiles and stored size")
		line("/ppui debug - name / ruleset APIs and AceDB keys, in the PathPack debug log")
	end
end

SLASH_PATHPACKUI1 = "/ppui"
SlashCmdList.PATHPACKUI = function(msg) ns.SafeCall(handleSlash, msg) end

-- Lines for the header of every debug log copy (PathPack:AddDebugLogHeader).
if ns.HasDebugLog() and type(ns.PathPack.AddDebugLogHeader) == "function" then
	ns.PathPack:AddDebugLogHeader(ns.LOG_SOURCE, function()
		local db, charDB = ns:GetDB(), ns:GetCharDB()
		local mode = ns.Discovery.GetMetadataMode()
		return {
			("%s, schema account %s / character %s (this version %d / %d)"):format(ns.FormatVersion and ns.FormatVersion(PathPackUI.VERSION) or tostring(PathPackUI.VERSION),
				db and tostring(db.schemaVersion) or "?", charDB and tostring(charDB.schemaVersion) or "?", ns.SCHEMA_VERSION, ns.CHAR_SCHEMA_VERSION),
			("storage key %q, SavedVariables source %s, %d addons detected, %d profiles (%s)"):format((ns.Character.Key()), tostring(mode or "-"),
				ns.Discovery.Count(), ns:CountProfiles(), ns.Profiles.FormatBytes(ns.Profiles.TotalBytes())),
		}
	end)
end
