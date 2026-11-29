-- PathPack General: Minimap Button.
--
-- A round "PP" button on the minimap ring (LibDataBroker-1.1 launcher + LibDBIcon-1.0, embedded in
-- PathPack/Libs). Left-click opens or closes the settings window; drag it around the ring.
--
-- Look: LibDBIcon needs an icon texture, so the icon is a plain white circle (Media\Circle.tga)
-- tinted with the theme's accent, with a "PP" FontString (font.primary, accent.on) on top. Both are
-- re-tinted when the theme changes.
--
-- State is account-wide (PathPackDB): the feature's enabled state (storage = "account") and
-- LibDBIcon's db table PathPackDB.minimap = { hide, lock, minimapPos, showInCompartment }.
-- The tooltip follows the Settings window's Tooltips switch (settings > Windows).
-- When the client has an AddonCompartmentFrame, PathPack is also added there (guarded).
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme

local MODULE_ID = ns.GENERAL_MODULE_ID
local FEATURE_ID = "minimapButton"
local LDB_NAME = "PathPack"
local ICON = "Interface\\AddOns\\PathPack\\Media\\Circle"

local ldb, dbicon, dataObject, button, mark
local registered = false
local compartment = false
local lastError

local function libs()
	if not LibStub then return nil, nil end
	return LibStub("LibDataBroker-1.1", true), LibStub("LibDBIcon-1.0", true)
end

local function db()
	local account = ns:GetAccountDB()
	return account and account.minimap or nil
end

local function tooltipsOn()
	return ns.Panel:TooltipsEnabled("settings")
end

local function onEnter(owner)
	if not tooltipsOn() then return end
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	local pr, pg, pb = Theme:Get("text.primary")
	local sr, sg, sb = Theme:Get("text.secondary")
	GameTooltip:SetText("PathPack", pr, pg, pb)
	GameTooltip:AddLine("Click to open settings", sr, sg, sb)
	local d = db()
	if not (d and d.lock) then GameTooltip:AddLine("Drag to move", sr, sg, sb) end
	GameTooltip:Show()
end

local function onLeave()
	GameTooltip:Hide()
end

local function onClick(_, mouseButton)
	if mouseButton == nil or mouseButton == "LeftButton" then
		PathPack:ToggleSettings()
	end
end

local function applyTheme()
	if not button then return end
	local r, g, b = Theme:Get("accent")
	if button.icon then button.icon:SetVertexColor(r, g, b, 1) end
	if dataObject then dataObject.iconR, dataObject.iconG, dataObject.iconB = r, g, b end
	if mark then
		Theme:ApplyFont(mark, "font.primary", -2)
		local tr, tg, tb = Theme:Get("accent.on")
		mark:SetTextColor(tr, tg, tb, 1)
		-- Faux bold: a 1px shadow in the text's own color.
		mark:SetShadowColor(tr, tg, tb, 0.9)
		mark:SetShadowOffset(1, 0)
	end
end

local function register()
	if registered then return true end
	local d = db()
	if not d then return false end
	ldb, dbicon = libs()
	if not (ldb and dbicon) then
		lastError = "LibDataBroker-1.1 or LibDBIcon-1.0 is missing"
		return false
	end
	dataObject = ldb:GetDataObjectByName(LDB_NAME) or ldb:NewDataObject(LDB_NAME, {
		type = "launcher",
		label = "PathPack",
		icon = ICON,
		OnClick = function(...) ns.SafeCall(onClick, ...) end,
		OnEnter = function(owner) ns.SafeCall(onEnter, owner) end,
		OnLeave = onLeave,
	})
	local ok, err = pcall(dbicon.Register, dbicon, LDB_NAME, dataObject, d)
	if not ok then
		lastError = tostring(err)
		return false
	end
	registered = true
	button = dbicon:GetMinimapButton(LDB_NAME)
	if button then
		mark = button:CreateFontString(nil, "OVERLAY", nil, 7)
		Theme:ApplyFont(mark, "font.primary", -2)
		mark:SetPoint("CENTER", button.icon, "CENTER", 0, 0)
		mark:SetText("PP")
	end
	-- Addon compartment (only on clients that have one).
	if AddonCompartmentFrame and dbicon.IsButtonCompartmentAvailable and dbicon:IsButtonCompartmentAvailable()
		and dbicon.AddButtonToCompartment then
		ok = pcall(dbicon.AddButtonToCompartment, dbicon, LDB_NAME, ICON)
		compartment = ok
	end
	applyTheme()
	return true
end

local function setLocked(locked)
	local d = db()
	if not d then return end
	if not register() then
		d.lock = locked and true or nil
		return
	end
	if locked then dbicon:Lock(LDB_NAME) else dbicon:Unlock(LDB_NAME) end
end

local function onEnable()
	local d = db()
	if d then d.hide = nil end
	if register() then dbicon:Show(LDB_NAME) end
end

local function onDisable()
	local d = db()
	if d then d.hide = true end
	if registered then dbicon:Hide(LDB_NAME) end
end

-- Registered at login even while the feature is off, so the compartment entry exists either way.
ns:On("PLAYER_LOGIN", function()
	local d = db()
	if d and not PathPack:IsFeatureEnabled(MODULE_ID, FEATURE_ID) then d.hide = true end
	register()
end)

Theme:OnChanged(applyTheme)

local function getStatus()
	local d = db()
	local lines = {}
	local function add(fmt, ...) lines[#lines + 1] = fmt:format(...) end
	local l1, l2 = libs()
	add("Libraries: LibDataBroker-1.1 %s, LibDBIcon-1.0 %s", l1 and "loaded" or "missing",
		l2 and ("loaded (minor " .. tostring(LibStub and select(2, LibStub:GetLibrary("LibDBIcon-1.0", true)) or "?") .. ")") or "missing")
	add("Button: %s%s", registered and ((button and button:IsShown()) and "shown" or "hidden") or "not registered",
		lastError and (" (" .. lastError .. ")") or "")
	if d then
		add("Saved (account-wide): hide %s, lock %s, position %s", tostring(d.hide == true), tostring(d.lock == true),
			d.minimapPos and ("%.0f\194\176"):format(d.minimapPos) or "default")
	end
	add("Addon compartment: %s", compartment and "added" or (AddonCompartmentFrame and "not added" or "not on this client"))
	return lines
end

PathPack:RegisterFeature(MODULE_ID, {
	id = FEATURE_ID,
	name = "Minimap Button",
	description = "A round PP button on the minimap ring. Click it to open or close these settings; drag it to move it around the ring.",
	defaultEnabled = true,
	storage = "account",
	options = {
		{
			key = "lock",
			label = "Lock to minimap ring",
			sub = "Stops dragging; the button stays where it is.",
			default = false,
			get = function()
				local d = db()
				return d ~= nil and d.lock == true
			end,
			set = setLocked,
		},
	},
	OnEnable = onEnable,
	OnDisable = onDisable,
	GetStatus = getStatus,
})

function ns.GetMinimapStateText()
	local d = db()
	if not registered then return "not registered" .. (lastError and (" (" .. lastError .. ")") or "") end
	return ("%s, %s%s"):format((button and button:IsShown()) and "shown" or "hidden",
		(d and d.lock) and "locked" or "draggable", compartment and ", in addon compartment" or "")
end
