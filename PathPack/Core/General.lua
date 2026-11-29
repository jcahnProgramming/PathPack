-- PathPack core: the General module. Holds class-agnostic features, which live in
-- PathPack/Features/ (one file per feature, listed in PathPack.toc after this file).
-- The settings window lists class-agnostic modules first, so "General" sits above class packs.
local _, ns = ...
local PathPack = ns.PathPack

ns.GENERAL_MODULE_ID = "General"

PathPack:RegisterModule(ns.GENERAL_MODULE_ID, { name = "General", class = nil })
