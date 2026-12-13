-- PathPack core: slash commands.
--   /pathpack            open/close the settings window
--   /pathpack status     print every module/feature and their debug status
--   /pathpack buffs      open/close the group buff menu (Group Buffs feature)
--   /pathpack reload     ReloadUI()
--   /pathpack debug [source]  open the debug log (optionally filtered: /pathpack debug PathPack - UI);
--                        /pathpack log is the same
--   /pathpack changelog  open What's New: the latest notes for every PathPack addon on this character
--                        (/pathpack whatsnew is the same; 0.7.0)
--   /pathpack about      open the settings window on the About page (0.7.0)
--   /pathpack help       list commands
--   /pp                  same as /pathpack (only if no other addon claims /pp)
--   /rl                  ReloadUI() (only if no other addon claims /rl)
local _, ns = ...
local PathPack = ns.PathPack

local OWN_KEYS = { PATHPACK = true, PATHPACK_SHORT = true, PATHPACK_RELOAD = true }

ns.shortSlashActive = false
ns.reloadSlashActive = false

-- /pathpack status: every loaded module and feature, plus each feature's own GetStatus lines.
local function printStatus()
	PathPack:Print(("v%s status. Debug log: %d lines (/pathpack debug)."):format(tostring(PathPack.VERSION), ns.DebugLog and ns.DebugLog.Count() or 0))
	if #ns.moduleOrder == 0 then
		ns.Output("  No PathPack modules are loaded.")
		return
	end
	for _, moduleId in ipairs(ns.moduleOrder) do
		local module = ns.modules[moduleId]
		local available = ns:IsModuleAvailable(module)
		ns.Output(("  |cffffd100%s|r%s"):format(module.name, available and "" or " |cff888888(not available on this character)|r"))
		if #module.featureOrder == 0 then ns.Output("    (no features)") end
		for _, featureId in ipairs(module.featureOrder) do
			local feature = module.features[featureId]
			local enabled = PathPack:IsFeatureEnabled(moduleId, featureId)
			local text = enabled and "|cff40ff40enabled|r" or "|cffff4040disabled|r"
			if enabled and not feature.active then
				local usable = not available or ns:FeatureUsable(feature)
				text = text .. (usable and " (not running)" or (" (not running: " .. (feature.unavailableNote or "not usable on this character") .. ")"))
			end
			local where = feature.parent and ("switch on " .. tostring(module.features[feature.parent] and module.features[feature.parent].name or feature.parent))
				or (tostring(feature.category) .. (feature.group and (" / " .. feature.group) or ""))
			if feature.statusTag then where = where .. ", " .. feature.statusTag end
			if feature.storage == "account" then where = where .. ", account-wide" end
			ns.Output(("    %s |cff888888[%s]|r: %s"):format(feature.name, where, text))
			if feature.GetStatus then
				local ok, lines = pcall(feature.GetStatus, feature.def)
				if not ok then
					ns.Output("      |cffff4040status error:|r " .. tostring(lines))
				elseif type(lines) == "table" then
					for _, line in ipairs(lines) do ns.Output("      " .. tostring(line)) end
				end
			end
		end
	end
	for _, section in ipairs(ns.statusSections) do
		ns.Output(("  |cffffd100%s|r"):format(section.title))
		local ok, lines = pcall(section.fn)
		if not ok then
			ns.Output("    |cffff4040status error:|r " .. tostring(lines))
		elseif type(lines) == "table" then
			for _, line in ipairs(lines) do ns.Output("    " .. tostring(line)) end
		end
	end
end

local function handleSlash(msg)
	local raw = strtrim(msg or "")
	local cmd, rest = raw:match("^(%S*)%s*(.-)$")
	cmd = (cmd or ""):lower()
	if cmd == "" or cmd == "show" or cmd == "config" or cmd == "settings" then
		PathPack:ToggleSettings()
	elseif cmd == "reload" or cmd == "rl" then
		ReloadUI()
	elseif cmd == "debug" or cmd == "log" then
		-- Optional source filter, matched case-insensitively against logged sources.
		ns.DebugLog.Open(rest ~= "" and rest or nil)
	elseif cmd == "changelog" or cmd == "whatsnew" or cmd == "news" then
		if ns.WhatsNew then
			ns.WhatsNew.Open()
		else
			PathPack:Print("What's New isn't loaded.")
		end
	elseif cmd == "about" then
		PathPack:OpenSettings("about")
	elseif cmd == "status" then
		printStatus()
	elseif cmd == "buffs" or cmd == "buff" then
		if type(ns.ToggleBuffMenu) == "function" then
			ns.ToggleBuffMenu()
		else
			PathPack:Print("The group buff menu isn't loaded.")
		end
	else
		PathPack:Print("v" .. tostring(PathPack.VERSION) .. " commands:")
		ns.Output("  /pathpack" .. (ns.shortSlashActive and " (or /pp)" or "") .. " - open the settings window")
		ns.Output("  /pathpack status - show every module and feature, with debug details")
		ns.Output("  /pathpack buffs" .. (ns.shortSlashActive and " (or /pp buffs)" or "") .. " - open the group buff menu")
		ns.Output("  /pathpack reload" .. (ns.reloadSlashActive and " (or /rl)" or "") .. " - reload the UI")
		ns.Output("  /pathpack debug" .. (ns.shortSlashActive and " (or /pp debug)" or "") .. " - open the debug log (copyable); /pathpack debug <source> filters it")
		ns.Output("  /pathpack changelog" .. (ns.shortSlashActive and " (or /pp changelog)" or "") .. " - What's New: the latest changes to your PathPack addons")
		ns.Output("  /pathpack about" .. (ns.shortSlashActive and " (or /pp about)" or "") .. " - About PathPack: installed addons, links, license and credits")
		if not ns.shortSlashActive then ns.Output("  |cff888888/pp is used by another addon, so PathPack doesn't register it.|r") end
		if not ns.reloadSlashActive then ns.Output("  |cff888888/rl is used by another addon, so PathPack doesn't register it.|r") end
	end
end

-- The registered entry point runs the handler through ns.SafeCall, so errors are logged (debug
-- log) and still reach the default error handler.
local function slashEntry(msg)
	ns.SafeCall(handleSlash, msg)
end

SLASH_PATHPACK1 = "/pathpack"
SlashCmdList.PATHPACK = slashEntry

-- Returns true if any other slash command list entry already uses `command` (e.g. "/pp").
local function isSlashClaimed(command)
	command = command:lower()
	for _, list in ipairs({ SlashCmdList, SecureCmdList }) do
		if type(list) == "table" then
			for key in pairs(list) do
				if not OWN_KEYS[key] then
					for i = 1, 10 do
						local existing = _G["SLASH_" .. key .. i]
						if type(existing) == "string" and existing:lower() == command then
							return true
						end
					end
				end
			end
		end
	end
	if type(hash_SlashCmdList) == "table" then
		local owner = hash_SlashCmdList[command:upper()]
		if owner and owner ~= slashEntry then return true end
	end
	return false
end

-- Optional short commands are registered one frame after login so every other addon has had
-- the chance to claim them first (many register theirs during PLAYER_LOGIN).
local function registerOptionalCommands()
	if not isSlashClaimed("/pp") then
		SLASH_PATHPACK_SHORT1 = "/pp"
		SlashCmdList.PATHPACK_SHORT = slashEntry
		ns.shortSlashActive = true
	end
	if not isSlashClaimed("/rl") then
		SLASH_PATHPACK_RELOAD1 = "/rl"
		SlashCmdList.PATHPACK_RELOAD = function() ns.SafeCall(ReloadUI) end
		ns.reloadSlashActive = true
	end
end

ns:On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.After then
		C_Timer.After(0, function() ns.SafeCall(registerOptionalCommands) end)
	else
		registerOptionalCommands()
	end
end)
