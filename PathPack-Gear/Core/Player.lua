-- PathPack - Gear: the player's CURRENT stats and the live rating conversions.
--
-- Player.Get() -> snap (cached; rebuilt on the next call after a change event):
--   snap.v[key]       number          (see KEYS below; percentages are 0-100)
--   snap.src[key]     "API(...)"      which call supplied it, for /ppgear stats
--   snap.rating[CR]   GetCombatRating(CR_x)      (CR = a Data/Ratings.lua key, e.g. "HIT_SPELL")
--   snap.bonus[CR]    GetCombatRatingBonus(CR_x)
--   snap.conv[CR]     { per = units per rating point, source = "live" | "estimated", note }
--   snap.conv.intCrit / agiCrit / spiritMp5 / manaPerInt   { per, source, note }
--   snap.castingRegen fraction of spirit regen that keeps going while casting (GetManaRegen)
--   snap.hash         short string of the values the engine uses (part of the score cache key)
--
-- Where each value comes from (WoW Forever 1.60, the Camelot stat pane:
-- Blizzard_UIPanels_Game/Camelot/PaperDollFrame*.lua):
--   primaries          UnitStat("player", 1..5) (effective)
--   armor              UnitArmor("player") (effective, 2nd return)
--   healing            GetSpellBonusHealing()
--   spell damage       GetSpellBonusDamage(2..7) per school; "spellDamage" = the lowest school
--   mana regen         GetManaRegen() -> base (not casting), casting; per second, stored per 5 s
--   spirit regen       GetManaRegenFromSpirit() (per second)
--   crit %             GetSpellCritChance(), GetCritChance(), GetRangedCritChance()
--   hit %              GetCombatRatingBonus(CR_HIT_x) + GetHitModifier / GetRangedHitModifier /
--                      GetSpellHitModifier (exactly what the pane shows)
--   haste %            UnitSpellHaste("player"), GetMeleeHaste(), GetRangedHaste() (+ ammo)
--   expertise          GetExpertise() (main hand)
--   defense            UnitDefenseSkill("player") base + modifier
--   dodge/parry/block  GetDodgeChance(), GetParryChance(), GetBlockChance()
--   attack power       UnitAttackPower / UnitRangedAttackPower (base + buffs)
-- Any missing function is skipped (the value is absent and the dump says so).
--
-- Rating -> % is LIVE: GetCombatRatingBonus(CR) / GetCombatRating(CR) when the player has some of
-- that rating; otherwise Data/Ratings.lua's ESTIMATED table for the player's level.
-- Intellect -> spell crit: GetSpellCritChanceFromStat(4, int) / int; Agility -> crit:
-- GetCritChanceFromStat(2, agi) / agi (the pane's own calls), else the estimated tables.
--
-- Secret stats (0.2.1): on Forever, stat APIs can return secret numbers in combat. type() still
-- says "number", so every read is checked with issecretvalue() before it is kept. A build that
-- saw any secret is thrown away: Get() keeps returning the last good (all plain) snapshot, with a
-- second result `cached = true`, or nil when there is none yet (the tooltip then skips its line).
-- No stat reads happen in combat while a good snapshot exists; it is refreshed out of combat
-- (PLAYER_REGEN_ENABLED, entering the world, gear/level/talent changes; other stat events only
-- mark it stale for the next tooltip).
local _, ns = ...

local Player = {}
ns.Player = Player

local Ratings = ns.Ratings

local SCHOOLS = { [2] = "Holy", [3] = "Fire", [4] = "Nature", [5] = "Frost", [6] = "Shadow", [7] = "Arcane" }
Player.SCHOOLS = SCHOOLS

local function isSecret(value)
	if issecretvalue and issecretvalue(value) then return true end
	if canaccessvalue and not canaccessvalue(value) then return true end
	return false
end
Player.IsSecret = isSecret

local buildSecrets -- [api name] = true while build() runs: an API returned a secret value

-- Calls a global API. A secret result is never returned: the call is recorded in buildSecrets and
-- every result comes back nil, so no secret reaches arithmetic, comparisons or string.format.
local function call(name, ...)
	local fn = _G[name]
	if type(fn) ~= "function" then return nil end
	local ok, a, b, c, d = pcall(fn, ...)
	if not ok then return nil end
	if isSecret(a) or isSecret(b) or isSecret(c) or isSecret(d) then
		if buildSecrets then buildSecrets[name] = true end
		return nil
	end
	return a, b, c, d
end

local snap        -- the last good snapshot (built without any secret value)
local dirty = true
local builds = 0
local combat = false
local secretBuilds, lastSecretAPIs = 0, nil

local function inCombat()
	if combat then return true end
	return (InCombatLockdown and InCombatLockdown()) and true or false
end

---------------------------------------------------------------------------
-- Build
---------------------------------------------------------------------------
local function build()
	local s = { v = {}, src = {}, rating = {}, bonus = {}, conv = {} }
	local v, src = s.v, s.src
	local function set(key, value, source)
		if type(value) == "number" then
			v[key] = value
			src[key] = source
		end
	end

	s.level = call("UnitLevel", "player") or 60
	local okClass, classFile = pcall(ns.PlayerClass)
	s.class = (okClass and not isSecret(classFile)) and classFile or nil

	-- Primaries
	local PRIMARY = { "strength", "agility", "stamina", "intellect", "spirit" }
	for i, key in ipairs(PRIMARY) do
		local _, effective = call("UnitStat", "player", i)
		set(key, effective, ("UnitStat(%d)"):format(i))
	end
	local _, effectiveArmor = call("UnitArmor", "player")
	set("armor", effectiveArmor, "UnitArmor")
	set("mana", call("UnitPowerMax", "player", 0), "UnitPowerMax(mana)")
	set("health", call("UnitHealthMax", "player"), "UnitHealthMax")

	-- Spell power
	set("spellHealing", call("GetSpellBonusHealing"), "GetSpellBonusHealing")
	local lowest
	for school, name in pairs(SCHOOLS) do
		local d = call("GetSpellBonusDamage", school)
		if type(d) == "number" then
			set("spellDamage" .. name, d, ("GetSpellBonusDamage(%d)"):format(school))
			lowest = lowest and math.min(lowest, d) or d
		end
	end
	set("spellDamage", lowest, "GetSpellBonusDamage (lowest school)")
	set("spellPenetration", call("GetSpellPenetration"), "GetSpellPenetration")

	-- Regen (per second from the API; stored as per 5 s like mp5 on items)
	local base, casting = call("GetManaRegen")
	if type(base) == "number" then
		set("regenBase", base * 5, "GetManaRegen (not casting) x5")
		set("regenCasting", (casting or 0) * 5, "GetManaRegen (casting) x5")
	end
	local fromSpirit = call("GetManaRegenFromSpirit")
	if type(fromSpirit) == "number" then set("regenFromSpirit", fromSpirit * 5, "GetManaRegenFromSpirit x5") end
	s.castingRegen = (type(base) == "number" and base > 0 and type(casting) == "number") and math.max(0, math.min(1, casting / base)) or nil

	-- Crit
	local spellCrit = call("GetSpellCritChance")
	local spellCritSrc = "GetSpellCritChance()"
	if type(spellCrit) ~= "number" then spellCrit, spellCritSrc = call("GetSpellCritChance", 2), "GetSpellCritChance(2)" end
	set("critSpell", spellCrit, spellCritSrc)
	set("critMelee", call("GetCritChance"), "GetCritChance")
	set("critRanged", call("GetRangedCritChance"), "GetRangedCritChance")

	-- Ratings
	for key, id in pairs(Ratings.CR) do
		local r = call("GetCombatRating", id)
		local b = call("GetCombatRatingBonus", id)
		if type(r) == "number" then s.rating[key] = r end
		if type(b) == "number" then s.bonus[key] = b end
	end

	-- Hit (as the pane computes it)
	local function hit(key, crKey, modFn)
		local b = s.bonus[crKey]
		local m = call(modFn)
		if type(b) == "number" or type(m) == "number" then
			set(key, (b or 0) + (m or 0), ("GetCombatRatingBonus(CR_%s) + %s"):format(crKey, modFn))
		end
	end
	hit("hitMelee", "HIT_MELEE", "GetHitModifier")
	hit("hitRanged", "HIT_RANGED", "GetRangedHitModifier")
	hit("hitSpell", "HIT_SPELL", "GetSpellHitModifier")

	-- Haste
	set("hasteSpell", call("UnitSpellHaste", "player"), "UnitSpellHaste")
	set("hasteMelee", call("GetMeleeHaste"), "GetMeleeHaste")
	local rh, ammo = call("GetRangedHaste")
	if type(rh) == "number" then set("hasteRanged", rh + (ammo or 0), "GetRangedHaste (+ammo)") end

	-- Expertise, defense, avoidance
	set("expertise", call("GetExpertise"), "GetExpertise (main hand)")
	local defBase, defMod = call("UnitDefenseSkill", "player")
	if type(defBase) == "number" then set("defense", defBase + (defMod or 0), "UnitDefenseSkill (base + modifier)") end
	set("dodge", call("GetDodgeChance"), "GetDodgeChance")
	set("parry", call("GetParryChance"), "GetParryChance")
	set("block", call("GetBlockChance"), "GetBlockChance")

	-- Attack power
	local apBase, apPos, apNeg = call("UnitAttackPower", "player")
	if type(apBase) == "number" then set("attackPower", apBase + (apPos or 0) + (apNeg or 0), "UnitAttackPower") end
	local rapBase, rapPos, rapNeg = call("UnitRangedAttackPower", "player")
	if type(rapBase) == "number" then set("rangedAttackPower", rapBase + (rapPos or 0) + (rapNeg or 0), "UnitRangedAttackPower") end

	-- Conversions: rating -> unit
	for key in pairs(Ratings.CR) do
		local r, b = s.rating[key], s.bonus[key]
		if type(r) == "number" and r > 0 and type(b) == "number" and b > 0 then
			s.conv[key] = { per = b / r, source = "live", note = ("GetCombatRatingBonus %.2f / GetCombatRating %d"):format(b, r) }
		else
			local perUnit = Ratings.FallbackPerUnit(key, s.level)
			if perUnit then
				s.conv[key] = { per = 1 / perUnit, source = "estimated",
					note = ("no %s rating to read (%s); Data/Ratings.lua, %.2f per 1%s at level %d"):format(key,
						type(r) == "number" and "rating 0" or "GetCombatRating missing", perUnit, (Ratings.UNIT[key] or ""), s.level) }
			end
		end
	end

	-- Intellect -> spell crit, Agility -> crit
	local function fromStat(fnName, statIndex, amount, fallbackTable, label)
		if type(amount) == "number" and amount > 0 then
			local raw = call(fnName, statIndex, amount)
			if type(raw) == "number" and raw > 0 then
				-- The pane multiplies by 100 (a fraction). Accept a value already in % too.
				for _, scale in ipairs({ 100, 1 }) do
					local per = raw * scale / amount
					if per > 0.001 and per < 0.25 then
						return { per = per, source = "live", note = ("%s(%d, %d) = %s%s, / %d"):format(fnName, statIndex, amount,
							tostring(raw), scale == 100 and " (x100)" or "", amount) }
					end
				end
			end
		end
		local perPct = fallbackTable[s.class]
		if not perPct then return nil end
		return { per = 1 / perPct, source = "estimated", note = ("Data/Ratings.lua %s: %.1f per 1%% crit (level-60 value)"):format(label, perPct) }
	end
	s.conv.intCrit = fromStat("GetSpellCritChanceFromStat", 4, v.intellect, Ratings.INT_PER_SPELL_CRIT, "INT_PER_SPELL_CRIT")
	s.conv.agiCrit = fromStat("GetCritChanceFromStat", 2, v.agility, Ratings.AGI_PER_CRIT, "AGI_PER_CRIT")

	-- Spirit -> mana regen (not casting)
	if v.mana and v.mana > 0 then
		if v.regenFromSpirit and v.regenFromSpirit > 0 and v.spirit and v.spirit > 0 then
			s.conv.spiritMp5 = { per = v.regenFromSpirit / v.spirit, source = "live",
				note = ("GetManaRegenFromSpirit x5 = %.1f / %d spirit"):format(v.regenFromSpirit, v.spirit) }
		elseif Ratings.SPIRIT_MP5[s.class] then
			s.conv.spiritMp5 = { per = Ratings.SPIRIT_MP5[s.class], source = "estimated", note = "Data/Ratings.lua SPIRIT_MP5" }
		end
		s.conv.manaPerInt = { per = Ratings.MANA_PER_INT, source = Ratings.MANA_PER_INT_SOURCE:find("client") and "live" or "estimated",
			note = Ratings.MANA_PER_INT_SOURCE }
	end

	-- Hash: rounded values the engine reads. Buff ticks that don't move these keep the cache.
	local parts = { s.level }
	for _, key in ipairs({ "hitSpell", "hitMelee", "hitRanged", "expertise", "defense", "critSpell", "critMelee",
		"intellect", "spirit", "agility", "spellHealing", "spellDamage", "mana", "regenBase", "regenCasting" }) do
		parts[#parts + 1] = v[key] and ("%.1f"):format(v[key]) or "-"
	end
	s.hash = table.concat(parts, ",")
	return s
end

-- Builds a snapshot. Returns it, or nil + the list of APIs that returned secrets.
local function tryBuild()
	buildSecrets = {}
	local ok, s = pcall(build)
	local secrets = buildSecrets
	buildSecrets = nil
	if not ok then
		ns.LogOnce("statBuildError", "stat snapshot failed: " .. tostring(s))
		return nil, {}
	end
	if next(secrets) then
		local list = {}
		for name in pairs(secrets) do list[#list + 1] = name end
		table.sort(list)
		return nil, list
	end
	return s
end

-- Player.Get() -> snap, cached. cached = true: the stats may have changed since (stale or secret
-- now), so this is the last good snapshot. nil: no good snapshot yet and stats are secret now.
function Player.Get()
	if not dirty and snap then return snap, false end
	if snap and inCombat() then return snap, true end -- no stat reads in combat while one exists
	local s, secrets = tryBuild()
	if not s then
		secretBuilds = secretBuilds + 1
		if secrets and #secrets > 0 then
			lastSecretAPIs = table.concat(secrets, ", ")
			ns.LogOnce("statSecret", "player stats came back secret (" .. lastSecretAPIs .. "); using the last good snapshot until combat ends.")
		end
		return snap, snap ~= nil -- nil when there is no good snapshot yet
	end
	snap, dirty = s, false
	builds = builds + 1
	return snap, false
end

function Player.Builds() return builds end

-- Status text: secret builds this session and the APIs involved.
function Player.SecretText()
	if secretBuilds == 0 then return "no secret stat reads this session" end
	return ("%d snapshot(s) skipped because stats were secret (%s)"):format(secretBuilds, tostring(lastSecretAPIs or "?"))
end

function Player.MarkDirty() dirty = true end

-- Rebuild out of combat now-ish (coalesced), so a good snapshot exists before the next fight.
local refreshPending = false
local function refreshSoon()
	dirty = true
	if refreshPending or inCombat() or not (C_Timer and C_Timer.After) then return end
	refreshPending = true
	C_Timer.After(0.5, function()
		refreshPending = false
		if not inCombat() then ns.SafeCall(Player.Get) end
	end)
end

ns:On("PLAYER_REGEN_DISABLED", function() combat = true end)
ns:On("PLAYER_REGEN_ENABLED", function()
	combat = false
	refreshSoon()
end)
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP",
	"CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED" }) do
	ns:On(event, refreshSoon)
end

-- Stats that change with gear, auras, talents and level. Only a flag: the snapshot is rebuilt on
-- the next tooltip that needs it (no per-frame or per-event work).
for _, event in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "CHARACTER_POINTS_CHANGED",
	"PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "COMBAT_RATING_UPDATE", "SPELL_POWER_CHANGED",
	"PLAYER_DAMAGE_DONE_MODS", "SKILL_LINES_CHANGED", "UPDATE_SHAPESHIFT_FORM", "PLAYER_ENTERING_WORLD" }) do
	ns:On(event, Player.MarkDirty)
end
for _, event in ipairs({ "UNIT_STATS", "UNIT_AURA", "UNIT_RESISTANCES", "UNIT_MAXPOWER", "UNIT_ATTACK_POWER",
	"UNIT_RANGED_ATTACK_POWER", "UNIT_SPELL_HASTE", "UNIT_ATTACK_SPEED" }) do
	ns:On(event, function(_, unit) if not isSecret(unit) and unit == "player" then dirty = true end end)
end

---------------------------------------------------------------------------
-- Lookups for the engine
---------------------------------------------------------------------------
local MEASURE_PREFIX = { hit = "hit", crit = "crit", haste = "haste" }
local FLAVOR_SUFFIX = { spell = "Spell", melee = "Melee", ranged = "Ranged" }

-- Player.RatingKey(stat, flavor) -> the Data/Ratings.lua CR key an item stat feeds, or nil.
function Player.RatingKey(stat, flavor)
	local map = Ratings.FOR_STAT[stat]
	if not map then return nil end
	return map.all or map[flavor or "spell"] or map.spell
end

-- Player.Measure(s, stat, flavor) -> current converted value (% or skill) of an item stat, the
-- snapshot key it came from. For hit/crit/haste the flavor picks spell/melee/ranged.
function Player.Measure(s, stat, flavor)
	local prefix = MEASURE_PREFIX[stat]
	local key
	if prefix then
		key = prefix .. (FLAVOR_SUFFIX[flavor or "spell"] or "Spell")
	elseif stat == "expertise" or stat == "defense" or stat == "dodge" or stat == "parry" or stat == "block" then
		key = stat
	end
	if not key then return nil end
	return s.v[key], key
end

-- Player.Conversion(s, stat, flavor) -> { per, source, note } (converted units per item point), key
function Player.Conversion(s, stat, flavor)
	local key = Player.RatingKey(stat, flavor)
	if not key then return nil end
	return s.conv[key], key
end

-- Player.Amount(s, stat, flavor) -> the player's current total of an item stat in item points
-- (rating points for ratings), source key; nil when the client doesn't expose one.
function Player.Amount(s, stat, flavor)
	local rk = Player.RatingKey(stat, flavor)
	if rk then return s.rating[rk], "GetCombatRating(CR_" .. rk .. ")" end
	if s.v[stat] then return s.v[stat], stat end
	return nil
end

---------------------------------------------------------------------------
-- Dump (/ppgear stats)
---------------------------------------------------------------------------
local ORDER = {
	"strength", "agility", "stamina", "intellect", "spirit", "armor", "health", "mana",
	"spellHealing", "spellDamage", "spellDamageHoly", "spellDamageFire", "spellDamageNature", "spellDamageFrost",
	"spellDamageShadow", "spellDamageArcane", "spellPenetration",
	"regenBase", "regenCasting", "regenFromSpirit",
	"critSpell", "critMelee", "critRanged", "hitSpell", "hitMelee", "hitRanged",
	"hasteSpell", "hasteMelee", "hasteRanged", "expertise", "defense", "dodge", "parry", "block",
	"attackPower", "rangedAttackPower",
}

local function num(x)
	if type(x) ~= "number" then return tostring(x) end
	if x == math.floor(x) then return ("%d"):format(x) end
	return ("%.2f"):format(x)
end
Player.Num = num

-- Player.DumpLines(add [, s]): the snapshot and conversions as log lines.
function Player.DumpLines(add, s)
	local cached
	if not s then s, cached = Player.Get() end
	if not s then
		add("  current stats: not available (stats are secret right now and there's no earlier snapshot; %s)", Player.SecretText())
		return
	end
	if cached then add("  (cached snapshot: stats can't be read right now)") end
	add("  current stats (level %d %s, snapshot #%d, hash %s):", s.level, tostring(s.class), builds, s.hash)
	local missing = {}
	for _, key in ipairs(ORDER) do
		if s.v[key] ~= nil then
			add("    %-18s %10s   <- %s", key, num(s.v[key]), s.src[key])
		else
			missing[#missing + 1] = key
		end
	end
	if #missing > 0 then add("    not available on this client: %s", table.concat(missing, ", ")) end
	if s.castingRegen then add("    casting regen fraction: %.2f (casting / not casting, GetManaRegen)", s.castingRegen) end

	add("  combat ratings (GetCombatRating / GetCombatRatingBonus):")
	local keys = {}
	for key in pairs(Ratings.CR) do keys[#keys + 1] = key end
	table.sort(keys)
	for _, key in ipairs(keys) do
		local c = s.conv[key]
		add("    CR_%-17s id %2d  rating %s  bonus %s  -> %s", key, Ratings.CR[key], num(s.rating[key]), num(s.bonus[key]),
			c and ("%.4f%s per point = %.2f points per 1%s [%s] (%s)"):format(c.per, Ratings.UNIT[key] or "", 1 / c.per,
				Ratings.UNIT[key] or "", c.source, c.note) or "no conversion")
	end
	add("  stat conversions:")
	local function conv(label, c, unit)
		if c then
			add("    %-22s %.4f%s per point [%s] (%s)", label, c.per, unit, c.source, c.note)
		else
			add("    %-22s n/a", label)
		end
	end
	conv("Intellect -> spell crit", s.conv.intCrit, "%")
	conv("Agility -> crit", s.conv.agiCrit, "%")
	conv("Spirit -> mp5 (resting)", s.conv.spiritMp5, " mp5")
	conv("Intellect -> mana", s.conv.manaPerInt, " mana")
	local capTip = _G["CR_" .. tostring(s.class) .. "_HIT_CAP_TOOLTIP"] or _G.CR_DEFAULT_HIT_CAP_TOOLTIP
	if type(capTip) == "string" then
		local ok, text = pcall(string.format, capTip, s.level)
		local flat = (ok and text or capTip):gsub("\n", " / ")
		add("  client hit cap text (CR_%s_HIT_CAP_TOOLTIP or default): %s", tostring(s.class), flat)
	end
end
