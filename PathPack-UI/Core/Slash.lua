-- PathPack - UI: slash commands.
--   /ppui            open the UI Profiles page of the PathPack settings window
--   /ppui status     version, schema versions, registered addons, profiles
--   /ppui help       list commands
local _, ns = ...
if not ns.ok then return end

local PathPackUI = ns.PathPackUI

local function line(text)
	print("  " .. text)
end

local function printStatus()
	ns.Print(("v%s status."):format(tostring(PathPackUI.VERSION)))
	local db, charDB = ns:GetDB(), ns:GetCharDB()
	if db and charDB then
		line(("Schema: account %s, character %s (this version: %d / %d)"):format(
			tostring(db.schemaVersion), tostring(charDB.schemaVersion), ns.SCHEMA_VERSION, ns.CHAR_SCHEMA_VERSION))
	else
		line("Schema: SavedVariables not loaded yet")
	end
	local count = PathPackUI:GetRegisteredCount()
	if count > 0 then
		line(("Registered addons: %d (%s)"):format(count, table.concat(ns.registrationOrder, ", ")))
	else
		line("Registered addons: 0")
	end
	line(("Profiles: %d"):format(ns:CountProfiles()))
	line("Settings page: " .. (ns.pageRegistered and "Interface > UI Profiles"
		or "|cffff4040not available|r (this PathPack has no RegisterSettingsPage; update PathPack)"))
end

local function handleSlash(msg)
	local cmd = strtrim(msg or ""):lower()
	if cmd == "" or cmd == "show" or cmd == "open" then
		if not ns.OpenPage() then
			ns.Print("The UI Profiles page needs a newer PathPack (with RegisterSettingsPage). /ppui status still works.")
		end
	elseif cmd == "status" then
		printStatus()
	else
		ns.Print("v" .. tostring(PathPackUI.VERSION) .. " commands:")
		line("/ppui - open the UI Profiles page in the PathPack settings")
		line("/ppui status - version, schema versions, registered addons")
	end
end

SLASH_PATHPACKUI1 = "/ppui"
SlashCmdList.PATHPACKUI = function(msg) ns.SafeCall(handleSlash, msg) end
