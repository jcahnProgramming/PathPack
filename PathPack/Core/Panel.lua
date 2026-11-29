-- PathPack core: shared movable panel.
--
-- A plain frame with a theme-token background and a 1px theme-token border. Drag it with the left
-- mouse button; it stays on screen, and its position is saved per character in
-- PathPackCharDB.frames[key] and restored with Panel:Restore (call it after login).
--
--   local panel = PathPack.Panel:Create({
--       key = "timeToLevel",                       -- saved-position key (required)
--       name = "PathPackTimeToLevelFrame",         -- global frame name (optional)
--       defaultPoint = { "TOP", "TOP", 0, -140 },  -- point, relativePoint, x, y on UIParent
--       strata = "MEDIUM",                         -- optional, default "MEDIUM"
--       lockInCombat = false,                      -- true: no dragging during combat lockdown
--                                                  -- (needed when the panel holds secure buttons)
--   })
--   panel:RestorePosition()
--   panel:ApplyTheme()     -- re-reads panel.background / panel.border (also done on theme change)
--
-- Purely a non-secure frame. A panel that holds secure buttons becomes protected implicitly, so
-- it can't be moved, shown or hidden in combat; set lockInCombat and avoid Show/Hide in combat.
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme

local Panel = {}
PathPack.Panel = Panel
ns.Panel = Panel

local panels = {}

local function savePosition(frame)
	local state = ns:GetFrameState(frame.panelKey)
	if not state then return end
	local point, _, relativePoint, x, y = frame:GetPoint(1)
	state.point, state.relativePoint, state.x, state.y = point, relativePoint, x, y
end

local function restorePosition(frame)
	frame:ClearAllPoints()
	local state = ns:GetFrameState(frame.panelKey)
	local default = frame.panelDefaultPoint
	if state and state.point then
		frame:SetPoint(state.point, UIParent, state.relativePoint or state.point, state.x or 0, state.y or 0)
	else
		frame:SetPoint(default[1], UIParent, default[2], default[3], default[4])
	end
end

local function applyTheme(frame)
	frame.bg:SetColorTexture(Theme:Get("panel.background"))
	for _, edge in ipairs(frame.edges) do
		edge:SetColorTexture(Theme:Get("panel.border"))
	end
end

-- Panel:Create(opts) -> frame. See the header comment for opts.
function Panel:Create(opts)
	if type(opts) ~= "table" or type(opts.key) ~= "string" or opts.key == "" then
		error("PathPack.Panel:Create(opts): opts.key must be a non-empty string", 2)
	end
	local default = opts.defaultPoint or { "CENTER", "CENTER", 0, 0 }

	local f = CreateFrame("Frame", opts.name, opts.parent or UIParent)
	f.panelKey = opts.key
	f.panelDefaultPoint = default
	f.panelLockInCombat = opts.lockInCombat and true or false
	f:SetFrameStrata(opts.strata or "MEDIUM")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self)
		if self.panelLockInCombat and InCombatLockdown() then return end
		self.panelMoving = true
		self:StartMoving()
	end)
	f:SetScript("OnDragStop", function(self)
		if not self.panelMoving then return end
		self.panelMoving = false
		self:StopMovingOrSizing()
		if self.SetUserPlaced then self:SetUserPlaced(false) end -- our saved variable owns the position
		savePosition(self)
	end)
	f:Hide()

	f.bg = f:CreateTexture(nil, "BACKGROUND")
	f.bg:SetAllPoints(f)

	-- Thin border: four 1px lines along the inside edges.
	local top = f:CreateTexture(nil, "BORDER")
	top:SetPoint("TOPLEFT"); top:SetPoint("TOPRIGHT"); top:SetHeight(1)
	local bottom = f:CreateTexture(nil, "BORDER")
	bottom:SetPoint("BOTTOMLEFT"); bottom:SetPoint("BOTTOMRIGHT"); bottom:SetHeight(1)
	local left = f:CreateTexture(nil, "BORDER")
	left:SetPoint("TOPLEFT"); left:SetPoint("BOTTOMLEFT"); left:SetWidth(1)
	local right = f:CreateTexture(nil, "BORDER")
	right:SetPoint("TOPRIGHT"); right:SetPoint("BOTTOMRIGHT"); right:SetWidth(1)
	f.edges = { top, bottom, left, right }

	f.SavePosition = savePosition
	f.RestorePosition = restorePosition
	f.ApplyTheme = applyTheme

	applyTheme(f)
	panels[#panels + 1] = f
	return f
end

-- Kept for API 2 callers: same as PathPack.Theme:ApplyFont(fontString, token, sizeDelta).
function Panel.ApplyFont(fontString, token, sizeDelta)
	return Theme:ApplyFont(fontString, token, sizeDelta)
end

Theme:OnChanged(function()
	for _, f in ipairs(panels) do applyTheme(f) end
end)
