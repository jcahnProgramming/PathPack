-- PathPack - UI: the "UI Profiles" page in the PathPack settings window (Interface > UI Profiles).
--
-- Added with PathPack:RegisterSettingsPage, so it uses the settings window's own widget kit: the
-- theme's colors and the Expressway font (font.primary), restyled live on theme changes.
--
-- 0.1.0 shows only the empty state. The profile list, save/apply buttons and previews come later.
local _, ns = ...
if not ns.ok then return end

local PathPack = ns.PathPack
local PathPackUI = ns.PathPackUI

local PAGE_KEY = "uiProfiles"
local EMPTY_H = 112

ns.pageRegistered = false

local function build(page, kit)
	page.desc:SetText("Save your whole UI as a profile (every addon's settings plus Blizzard settings) and swap between profiles on any character.")

	page.divider = kit.colorTex(page:CreateTexture(nil, "ARTWORK"), "panel.border")
	page.divider:SetHeight(1)
	page.divider:SetPoint("TOPLEFT", page.desc, "BOTTOMLEFT", 0, -12)
	page.divider:SetPoint("RIGHT", page, "RIGHT", 0, 0)

	page.section = kit.newText(page, 10, "text.secondary")
	page.section:SetPoint("TOPLEFT", page.divider, "BOTTOMLEFT", 0, -12)
	page.section:SetText("PROFILES")

	-- Empty state
	local empty = CreateFrame("Frame", nil, page)
	empty:SetHeight(EMPTY_H)
	empty:SetPoint("TOPLEFT", page.section, "BOTTOMLEFT", 0, -10)
	empty:SetPoint("RIGHT", page, "RIGHT", 0, 0)
	empty.bg = kit.colorTex(empty:CreateTexture(nil, "BACKGROUND"), "field")
	empty.bg:SetAllPoints(empty)
	kit.addBorder(empty, "field.border")

	empty.title = kit.newText(empty, 13, "text.primary", true)
	empty.title:SetJustifyH("CENTER")
	empty.title:SetPoint("BOTTOM", empty, "CENTER", 0, 4)
	empty.title:SetText("No profiles yet — saving arrives in 0.2.0")

	empty.sub = kit.newText(empty, 11, "text.secondary")
	empty.sub:SetJustifyH("CENTER")
	empty.sub:SetPoint("TOP", empty, "CENTER", 0, -6)
	page.empty = empty

	page.footer = kit.newText(page, 10, "text.secondary")
	page.footer:SetPoint("TOPLEFT", empty, "BOTTOMLEFT", 0, -10)

	page.Refresh = function(self)
		local count = PathPackUI:GetRegisteredCount()
		self.empty.sub:SetText(count == 1 and "1 addon registered with PathPack - UI"
			or ("%d addons registered with PathPack - UI"):format(count))
		local db = ns:GetDB()
		self.footer:SetText(("PathPack - UI v%s · schema %s"):format(tostring(PathPackUI.VERSION),
			db and tostring(db.schemaVersion) or "?"))
	end
end

-- Opens the PathPack settings window on this page. Returns false when the core can't host it.
function ns.OpenPage()
	if not ns.pageRegistered then return false end
	PathPack:OpenSettings(PAGE_KEY)
	return true
end

if type(PathPack.RegisterSettingsPage) == "function" then
	local ok = ns.SafeCall(PathPack.RegisterSettingsPage, PathPack, PAGE_KEY, {
		label = "UI Profiles",
		order = 100,
		build = build,
	})
	ns.pageRegistered = ok and true or false
else
	ns.Debug("This PathPack has no RegisterSettingsPage, so the UI Profiles page isn't added. Update PathPack.")
end
