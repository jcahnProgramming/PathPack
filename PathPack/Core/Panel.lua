-- PathPack core: shared movable panel and the window list behind the settings "Windows" page.
--
-- A plain frame with a theme-token background and a 1px theme-token border. Drag it with the left
-- mouse button (or only by a drag handle); it stays on screen, and its state is saved per character
-- in PathPackCharDB.frames[key]: position, locked, tooltips. Restore it with panel:RestorePosition()
-- after login.
--
--   local panel = PathPack.Panel:Create({
--       key = "timeToLevel",                       -- saved-state key (required)
--       name = "PathPackTimeToLevelFrame",         -- global frame name (optional)
--       defaultPoint = { "TOP", "TOP", 0, -140 },  -- point, relativePoint, x, y on UIParent
--       strata = "MEDIUM",                         -- optional, default "MEDIUM"
--       lockInCombat = false,                      -- true: no dragging during combat lockdown
--                                                  -- (needed when the panel holds secure buttons)
--   })
--   panel:RestorePosition()
--   panel:ApplyTheme()        -- re-reads panel.background / panel.border (also done on theme change)
--   panel:SetDragHandle(f)    -- optional (0.4.0): only `f` starts a drag, not the whole panel
--   panel:TooltipsEnabled()   -- 0.4.0: the window's "Tooltips" switch (default on); check it
--                             -- before showing any hover tooltip
--
-- Windows page (0.4.0): Panel:Describe(key, info) lists a window on the settings Windows page,
-- before or after its frame exists:
--   info = { title = "Time To Level", order = 20,
--            isShown = function() return bool end,     -- the Show switch's state
--            setShown = function(show) end }           -- the Show switch's action
-- Lock (drag ignored while locked), Tooltips and Reset (position) are handled by Panel itself.
--
-- Purely a non-secure frame. A panel that holds secure buttons becomes protected implicitly, so
-- it can't be moved, shown or hidden in combat; set lockInCombat and avoid Show/Hide in combat.
local _, ns = ...
local PathPack = ns.PathPack
local Theme = PathPack.Theme

local Panel = {}
PathPack.Panel = Panel
ns.Panel = Panel

local panels = {}        -- array of frames
local byKey = {}         -- [key] = frame
local described = {}     -- [key] = info
local listeners = {}

local function notify()
	for i = 1, #listeners do ns.SafeCall(listeners[i]) end
end

-- Panel:OnChanged(fn): fn() runs when a window is shown, hidden, locked, reset or described.
function Panel:OnChanged(fn)
	if type(fn) == "function" then listeners[#listeners + 1] = fn end
end
Panel.Notify = notify

local function state(key)
	return ns:GetFrameState(key)
end

local function savePosition(frame)
	local s = state(frame.panelKey)
	if not s then return end
	local point, _, relativePoint, x, y = frame:GetPoint(1)
	s.point, s.relativePoint, s.x, s.y = point, relativePoint, x, y
end

local function restorePosition(frame)
	frame:ClearAllPoints()
	local s = state(frame.panelKey)
	local default = frame.panelDefaultPoint
	if s and s.point then
		frame:SetPoint(s.point, UIParent, s.relativePoint or s.point, s.x or 0, s.y or 0)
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

-- Lock / tooltip state by key (works before the frame exists).
function Panel:IsLocked(key)
	local s = state(key)
	return s ~= nil and s.locked == true
end

function Panel:SetLocked(key, locked)
	local s = state(key)
	if not s then return end
	s.locked = locked and true or nil
	local frame = byKey[key]
	if locked and frame and frame.panelMoving then
		frame.panelMoving = false
		frame:StopMovingOrSizing()
		savePosition(frame)
	end
	notify()
end

function Panel:TooltipsEnabled(key)
	local s = state(key)
	return not (s and s.tooltips == false)
end

function Panel:SetTooltipsEnabled(key, on)
	local s = state(key)
	if not s then return end
	s.tooltips = (not on) and false or nil
	notify()
end

-- Panel:ResetPosition(key) forgets the saved position and moves the window back to its default.
-- A panel that is locked in combat (secure buttons) is moved when combat ends.
local pendingReset = {}
local resetFrame = CreateFrame("Frame")

function Panel:ResetPosition(key)
	local s = state(key)
	if s then s.point, s.relativePoint, s.x, s.y = nil, nil, nil, nil end
	local frame = byKey[key]
	if frame then
		if frame.panelLockInCombat and InCombatLockdown and InCombatLockdown() then
			pendingReset[key] = true
			PathPack.SafeRegisterEvent(resetFrame, "PLAYER_REGEN_ENABLED")
		else
			restorePosition(frame)
		end
	end
	notify()
end

resetFrame:SetScript("OnEvent", ns.Protect(function(self)
	self:UnregisterAllEvents()
	for key in pairs(pendingReset) do
		pendingReset[key] = nil
		if byKey[key] then restorePosition(byKey[key]) end
	end
end))

function Panel:ResetAllPositions()
	for key in pairs(described) do Panel:ResetPosition(key) end
	for key in pairs(byKey) do
		if not described[key] then Panel:ResetPosition(key) end
	end
end

-- Panel:Describe(key, info): see the header comment.
function Panel:Describe(key, info)
	if type(key) ~= "string" or type(info) ~= "table" then return end
	info.key = key
	info.title = info.title or key
	info.order = info.order or 100
	described[key] = info
	notify()
end

-- Panel:GetWindows() -> described windows sorted by order: { key, title, isShown(), setShown(show) }.
function Panel:GetWindows()
	local list = {}
	for _, info in pairs(described) do list[#list + 1] = info end
	table.sort(list, function(a, b)
		if a.order ~= b.order then return a.order < b.order end
		return a.title < b.title
	end)
	return list
end

function Panel:IsWindowShown(key)
	local info = described[key]
	if info and info.isShown then
		local ok, shown = pcall(info.isShown)
		if ok then return shown and true or false end
	end
	local frame = byKey[key]
	return frame ~= nil and frame:IsShown()
end

function Panel:SetWindowShown(key, show)
	local info = described[key]
	if info and info.setShown then
		ns.SafeCall(info.setShown, show and true or false)
	elseif byKey[key] then
		byKey[key]:SetShown(show and true or false)
	end
	notify()
end

function Panel:GetFrame(key)
	return byKey[key]
end

local function onDragStart(self)
	local f = self.panelOwner or self
	if Panel:IsLocked(f.panelKey) then return end
	if f.panelLockInCombat and InCombatLockdown() then return end
	f.panelMoving = true
	f:StartMoving()
end

local function onDragStop(self)
	local f = self.panelOwner or self
	if not f.panelMoving then return end
	f.panelMoving = false
	f:StopMovingOrSizing()
	if f.SetUserPlaced then f:SetUserPlaced(false) end -- our saved variable owns the position
	savePosition(f)
end

local function setDragHandle(frame, handle)
	frame:SetScript("OnDragStart", nil)
	frame:SetScript("OnDragStop", nil)
	handle.panelOwner = frame
	handle:EnableMouse(true)
	handle:RegisterForDrag("LeftButton")
	handle:SetScript("OnDragStart", onDragStart)
	handle:SetScript("OnDragStop", onDragStop)
end

local function tooltipsEnabled(frame)
	return Panel:TooltipsEnabled(frame.panelKey)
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
	f:SetScript("OnDragStart", onDragStart)
	f:SetScript("OnDragStop", onDragStop)
	f:HookScript("OnShow", notify)
	f:HookScript("OnHide", function(self)
		if self.panelMoving then onDragStop(self) end
		notify()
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
	f.SetDragHandle = setDragHandle
	f.TooltipsEnabled = tooltipsEnabled

	applyTheme(f)
	panels[#panels + 1] = f
	byKey[opts.key] = f
	return f
end

-- Kept for API 2 callers: same as PathPack.Theme:ApplyFont(fontString, token, sizeDelta).
function Panel.ApplyFont(fontString, token, sizeDelta)
	return Theme:ApplyFont(fontString, token, sizeDelta)
end

Theme:OnChanged(function()
	for _, f in ipairs(panels) do applyTheme(f) end
end)
