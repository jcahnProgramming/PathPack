-- PathPack core: slash commands.
--   /pathpack            open/close the settings window
--   /pathpack status     print every module/feature and their debug status
--   /pathpack reload     ReloadUI()
--   /pathpack debug      toggle debug messages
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
	PathPack:Print(("v%s status. Debug messages: %s."):format(tostring(PathPack.VERSION), ns:IsDebugEnabled() and "on" or "off"))
	if #ns.moduleOrder == 0 then
		print("  No PathPack modules are loaded.")
		return
	end
	for _, moduleId in ipairs(ns.moduleOrder) do
		local module = ns.modules[moduleId]
		local available = ns:IsModuleAvailable(module)
		print(("  |cffffd100%s|r%s"):format(module.name, available and "" or " |cff888888(not available on this character)|r"))
		if #module.featureOrder == 0 then print("    (no features)") end
		for _, featureId in ipairs(module.featureOrder) do
			local feature = module.features[featureId]
			local enabled = PathPack:IsFeatureEnabled(moduleId, featureId)
			local text = enabled and "|cff40ff40enabled|r" or "|cffff4040disabled|r"
			if enabled and not feature.active then text = text .. " (not running)" end
			print(("    %s: %s"):format(feature.name, text))
			if feature.GetStatus then
				local ok, lines = pcall(feature.GetStatus, feature.def)
				if not ok then
					print("      |cffff4040status error:|r " .. tostring(lines))
				elseif type(lines) == "table" then
					for _, line in ipairs(lines) do print("      " .. tostring(line)) end
				end
			end
		end
	end
end

local function handleSlash(msg)
	local cmd = strtrim(msg or ""):lower()
	if cmd == "" or cmd == "show" or cmd == "config" or cmd == "settings" then
		PathPack:ToggleSettings()
	elseif cmd == "reload" or cmd == "rl" then
		ReloadUI()
	elseif cmd == "debug" then
		local enabled = not ns:IsDebugEnabled()
		ns:SetDebugEnabled(enabled)
		PathPack:Print("Debug messages " .. (enabled and "on" or "off") .. ".")
	elseif cmd == "status" then
		printStatus()
	else
		PathPack:Print("v" .. tostring(PathPack.VERSION) .. " commands:")
		print("  /pathpack" .. (ns.shortSlashActive and " (or /pp)" or "") .. " - open the settings window")
		print("  /pathpack status - show every module and feature, with debug details")
		print("  /pathpack reload" .. (ns.reloadSlashActive and " (or /rl)" or "") .. " - reload the UI")
		print("  /pathpack debug - toggle debug messages")
		if not ns.shortSlashActive then print("  |cff888888/pp is used by another addon, so PathPack doesn't register it.|r") end
		if not ns.reloadSlashActive then print("  |cff888888/rl is used by another addon, so PathPack doesn't register it.|r") end
	end
end

SLASH_PATHPACK1 = "/pathpack"
SlashCmdList.PATHPACK = handleSlash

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
		if owner and owner ~= handleSlash then return true end
	end
	return false
end

-- Optional short commands are registered one frame after login so every other addon has had
-- the chance to claim them first (many register theirs during PLAYER_LOGIN).
local function registerOptionalCommands()
	if not isSlashClaimed("/pp") then
		SLASH_PATHPACK_SHORT1 = "/pp"
		SlashCmdList.PATHPACK_SHORT = handleSlash
		ns.shortSlashActive = true
	end
	if not isSlashClaimed("/rl") then
		SLASH_PATHPACK_RELOAD1 = "/rl"
		SlashCmdList.PATHPACK_RELOAD = function() ReloadUI() end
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
