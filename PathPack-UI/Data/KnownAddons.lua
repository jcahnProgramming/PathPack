-- PathPack - UI: shipped table of known addons and their SavedVariables (discovery fallback).
--
-- Used when the client doesn't return the SavedVariables / SavedVariablesPerCharacter .toc fields
-- at runtime (see Core/Discovery.lua), and merged in even when it does. Only addons that are loaded
-- and whose globals exist as tables are ever captured, so an entry for an addon that isn't
-- installed costs nothing, and a stale name is just skipped.
--
--   [addonFolderName] = {
--     sv      = { account-wide SavedVariables globals },
--     perChar = { SavedVariablesPerCharacter globals },     -- optional
--     defaultOff = true,                                    -- optional: unticked in the checklist
--   }
--
-- "verified": read from the addon's .toc in the WoW Forever AddOns folder on 2026-12-04 (every
-- flavor's .toc was compared; where they differ, the union is listed). The rest are well-known
-- addons whose SavedVariables names are stable across versions.
local _, ns = ...
if not ns.ok then return end

ns.KnownAddons = {
	-- verified ---------------------------------------------------------------
	["!BugGrabber"]            = { sv = { "BugGrabberDB" } },
	["AccountPlayed"]          = { sv = { "AccountPlayedDB", "AccountPlayedMinimapDB", "AccountPlayedPopupDB" } },
	["AtlasBIStooltips"]       = { sv = { "slcDB" } },
	["AtlasLootClassic"]       = { sv = { "AtlasLootClassicDB", "AtlasLootForeverTweaksDB" } },
	["BetterBags"]             = { sv = { "BetterBagsDB", "BetterBagsPerfDB" } },
	["BugSack"]                = { sv = { "BugSackDB", "BugSackLDBIconDB" } },
	-- Its .toc separates the two names with a space instead of a comma; both are listed.
	["EasyChatChannelButtons"] = { sv = { "ECB_DB", "EasyChatChannelButtonsDB" } },
	["ElvUI"]                  = { sv = { "ElvDB", "ElvPrivateDB" }, perChar = { "ElvCharacterDB" } },
	["Gargul"]                 = { sv = { "GargulDB" } },
	["Gargul_ItemData"]        = { sv = { "GargulItemDataDB", "GargulSkippedItemDB" } },
	["LootReserve"]            = { sv = { "LootReserveGlobalSave" }, perChar = { "LootReserveCharacterSave" } },
	["Masque"]                 = { sv = { "MasqueDB" } },
	["MasqueBlizzBars"]        = { sv = { "MasqueBlizzBars" } },
	["MasqueBlizzInv"]         = { sv = { "MasqueBlizzInv" } },
	["MinimapButtonButton"]    = { sv = { "MinimapButtonButtonOptions" } },
	["PathPack"]               = { sv = { "PathPackDB" }, perChar = { "PathPackCharDB" } },
	["Pathfinder"]             = { sv = { "PathfinderDB" }, perChar = { "PathfinderCharDB" } },
	["Plater"]                 = { sv = { "PlaterDB", "PlaterLanguage", "PlaterLogs", "PlaterBackup" }, perChar = { "PlaterDBChr" } },
	["Questie"]                = { sv = { "QuestieConfig", "QuestieProfilerEnabled" }, perChar = { "QuestieConfigCharacter" } },
	["QuestieTrace"]           = { sv = { "QuestieTrace", "QuestieTraceDumps" }, perChar = { "QuestieTraceCharacter" } },
	["RXPGuides"]              = { sv = { "RXPData", "RXPDB", "RXPSettings", "RXPString" },
	                               perChar = { "RXPCData", "RXPCTrackingData", "RXPCComms", "RXPCSettings" } },
	["SimpleAddonManager"]     = { sv = { "SimpleAddonManagerDB" } },
	["TidyPlates_ThreatPlates"] = { sv = { "ThreatPlatesDB" } },

	-- well-known (not installed here) -------------------------------------------
	["Bartender4"]             = { sv = { "Bartender4DB" } },
	["BigWigs"]                = { sv = { "BigWigs3DB", "BigWigsIconDB", "BigWigsStatsDB" } },
	["Clique"]                 = { sv = { "CliqueDB3" } },
	["DBM-Core"]               = { sv = { "DBM_AllSavedOptions", "DBM_MinimapIcon" },
	                               perChar = { "DBM_UsedProfile", "DBM_UseDualProfile", "DBM_CharSavedRevision" } },
	["Details"]                = { sv = { "_detalhes_global" }, perChar = { "_detalhes_database" } },
	["Dominos"]                = { sv = { "DominosDB", "DominosVersion" } },
	["Grid2"]                  = { sv = { "Grid2DB" } },
	["Leatrix_Plus"]           = { sv = { "LeaPlusDB" }, perChar = { "LeaPlusDC" } },
	["OmniCC"]                 = { sv = { "OmniCCDB" } },
	["Pawn"]                   = { sv = { "PawnCommon" }, perChar = { "PawnOptions" } },
	["ShadowedUnitFrames"]     = { sv = { "ShadowedUFDB" } },
	-- Off by default: aura libraries get very large (tens of MB), which slows every login.
	["WeakAuras"]              = { sv = { "WeakAurasSaved" }, defaultOff = true },
}
