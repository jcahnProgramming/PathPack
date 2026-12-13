# Changelog: PathPack - Gear

All notable changes to PathPack - Gear are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

## [0.2.2]

### Added
- What's New notes for PathPack - Gear in PathPack's What's New window (needs PathPack 0.7.0; without PathPack nothing changes).

### Changed
- The README uses a repo-relative path.

## [0.2.1]

### Fixed
- Lua error "attempt to perform numeric conversion on a secret number value" when an item tooltip was built in combat. This happens, for example, when another addon (LootReserve's item cache) calls `SetHyperlink`. On WoW Forever, player stat APIs can return secret numbers in combat, and `type()` still reports them as numbers. Every stat read in `Core/Player.lua` is now checked with `issecretvalue()`. A snapshot that saw any secret is thrown away.
  - The last good snapshot is used instead, and the tooltip line says **(cached stats)**.
  - If there's no good snapshot yet, that tooltip gets no % line, and there's no error.
  - No stat reads happen in combat while a good snapshot exists. It's refreshed out of combat: on combat end, on entering the world, and on gear, level and talent changes. Other stat events only mark it stale for the next tooltip.
- The equipped-gear key for the result cache no longer tests or joins an item link before checking whether it's secret.

### Changed
- `/ppgear status` and `/ppgear stats` say when the snapshot is cached or unavailable, and how many snapshots were skipped because stats were secret (with the APIs involved).

## [0.2.0]

The stat engine: items are valued against your character's **current** stats instead of with flat weights. Every cap, breakpoint and pressure value is still **assumed** (placeholder) until the research passes, starting with Priest in 0.3.0.

### Added
- **Current stats snapshot** (`Core/Player.lua`). It reads what Forever's own character pane reads:
  - primaries: `UnitStat`;
  - armor: `UnitArmor`;
  - healing: `GetSpellBonusHealing`;
  - spell damage per school: `GetSpellBonusDamage(2–7)`;
  - mana regen, casting and not casting: `GetManaRegen`;
  - Spirit regen: `GetManaRegenFromSpirit`;
  - crit: `GetSpellCritChance`, `GetCritChance`, `GetRangedCritChance`;
  - hit: `GetCombatRatingBonus(CR_HIT_*)` plus `GetHitModifier`, `GetRangedHitModifier` or `GetSpellHitModifier`;
  - haste: `UnitSpellHaste`, `GetMeleeHaste`, `GetRangedHaste`;
  - expertise, defense, avoidance and attack power: `GetExpertise`, `UnitDefenseSkill`, `GetDodgeChance`, `GetParryChance`, `GetBlockChance`, `UnitAttackPower`.

  It's rebuilt only when a tooltip needs it after the game reports a change: equipment, stats, auras, talents, level, ratings or spell power. A missing function is skipped and listed as "not available".
- **Live rating conversion.** For each rating, the % per point is `GetCombatRatingBonus(CR) / GetCombatRating(CR)` when you have some of that rating.
  - Without any, it falls back to `Data/Ratings.lua`, marked **estimated**: TBC-curve values at level 60, scaled by level.
  - Intellect → spell crit uses `GetSpellCritChanceFromStat`, and Agility → crit uses `GetCritChanceFromStat`, each with a per-class fallback.
  - Spirit → mana regen and Intellect → mana (`MANA_PER_INTELLECT`) are converted too.
- **Preset model**: `caps`, `breakpoints`, `pressure`, `mainStat` and `flavor` (spell, melee or ranged). The format is in `Core/Presets.lua` and the README.
  - Malformed entries are dropped and logged once.
  - Caps and breakpoints show as `ASSUMED` in the dumps unless the preset is `researched`.
- **Assumed values**, all from the miss tables in Forever's stat pane:
  - Shadow DPS hit caps: Raid 16%, Group 5%, Solo 3%.
  - Generic caps: caster spell hit 16%; physical hit 9% (hunters measure ranged); tank hit 9% plus a defense breakpoint at 440.
  - Mana pressure on the Holy presets (0.3, 0.5, 0.6), the Shadow presets (0.4, 0.3, 0.3), generic healer (0.4) and generic caster (0.2).
- **Swap evaluation** (`Core/Engine.lua`):
  - The equipped item's value is what it adds now: value(current) − value(current − equipped).
  - The new item's value is what it would add in its place: value(current − equipped + new) − value(current − equipped).
  - Each stat is worth its weight up to a cap, × `overCapFactor` past it, and × (1 + `bonusBelow`) under a breakpoint.
  - So an item that pushes you past a cap only gets credit for the part below it, and losing a stat that leaves you still capped costs about nothing.
  - Two-hander comparisons score main hand + off hand together.
- **A real why line.** The most important reason is chosen from these templates:
  - `+18 Healing — your main stat`;
  - `-2.0% hit, but you'd still be capped`;
  - `Pushes you 1.5% over the spell hit cap vs bosses (wasted)`;
  - `+14 Spirit — mana is your weakest link` (only at pressure 0.5 or more);
  - `Loses 12 Intellect (-0.20% crit, -180 mana)`;
  - `+5 Defense — you're below the uncrittable defense (440)`.

  Converted values come from the live conversion; estimated ones are marked `~`. Situational stats keep `(vs humanoids only)`. Rings, trinkets and weapons end with `· vs your weaker ring` and so on.
- `/ppgear stats` writes the snapshot (each value with the function that supplied it), every combat rating, and the conversions (live or estimated, with the numbers behind them) to the debug log. It also writes the client's hit-cap tooltip text, if the client has one, and the current preset's caps.
- `/ppgear status` shows the snapshot count and how many conversions are live or estimated.

### Changed
- `/ppgear dumpitem` shows the full math:
  - the preset's caps with your current value and its source;
  - your stats now and after the swap, with converted values and their source;
  - per stat: d, weight (with the pressure multiplier), naive value, real value, `CLIPPED` where a cap cut it;
  - what the equipped and new items add;
  - every why candidate, with the chosen one marked.
- `/ppgear dumpequipped` shows what each slot adds now, per stat and marked `CLIPPED` where a cap applies, and where you stand against each cap with and without your gear.
- The score cache key now includes a short hash of your current stats. A buff that moves a capped stat re-scores; other aura changes keep the cache.
- An equipped item that adds nothing now (only stats past a cap, or nothing weighted) reads `(equipped adds nothing now)`; it used to say `(equipped has no weighted stats)`.

## [0.1.2]

Stat mapping fixes from `/ppgear dumpequipped` in-game: all equipped slots read "ready" with a total gear score of 477.8 under Holy · Raid – General heals, but the dump showed wrong units, double counting and unmapped keys.

### Fixed
- **Rating units.** Hit, crit, haste and expertise on items are rating points, not percent. For example, Jewel of the Guard Captain, a leveling trinket, has `ITEM_MOD_CRIT_RATING_SHORT = 7`, and at the old 7-per-point weight it outscored nearly every other slot.
  - Every placeholder weight for these stats is now per rating point and conservative: one rating point is worth at most one point of the spec's main stat.
  - Priest examples: crit 0.25–0.6, haste 0.45–0.65, hit 0.6–0.9.
  - The generic tank's dodge, parry, block and defense got the same treatment, on the same assumption.
  - The real rating → % conversion arrives with the 0.2.0 stat engine. The assumption is noted in `Data/StatKeys.lua`.
- **Healing counted twice for DPS.** The API already lists 1/3 of an item's healing as `ITEM_MOD_SPELL_DAMAGE_DONE_SHORT` (Robes of Arugal 18/6, Hand of Righteousness 94/31, Hide of the Wild 42/14). Shadow's three presets now weight `spellHealing` at 0 and let `spellDamage` carry it. The healer presets are unchanged.
- **Resistances and armor counted twice.** Items report each resistance under two keys, `ITEM_MOD_<SCHOOL>_RESISTANCE_SHORT` and `RESISTANCEn_NAME`, with the same value (8 Shadow Resistance was mapped as 16). Armor and the six schools now count once, taking the larger value. Any other stat reached by two different keys on one item is still summed, and logged once, so a new alias shows up in the debug log.
- **Shirt stuck on "loading".** A loaded item that `GetItemStats` returns nothing for now becomes "ready, no stats" after half a second. It doesn't wait for `Item:ContinueOnItemLoad` any more: that waits for a load event that never comes for items the client already has. "No stats" results aren't cached, so stats that arrive late are still picked up.

### Added
- New keys in `Data/StatKeys.lua`:
  - `ITEM_MOD_<SCHOOL>_DAMAGE_DONE_SHORT` for Holy, Fire, Nature, Frost, Shadow and Arcane, mapped to `spellDamageHoly` ... `spellDamageArcane`.
    - Shadow presets weight Shadow damage like spell damage. Healing presets leave every school at 0. Holy damage (Smite, Holy Fire) waits for Holy/Discipline DPS presets in 0.3.0.
    - The generic caster presets weight their class's schools: Warlock Shadow (Fire half), Elemental Nature (Fire half, Frost 0.3), Balance Nature and Arcane, Mage Fire/Frost/Arcane at half each until spec detection.
  - `ITEM_MOD_SPELL_DAMAGE_VS_<TYPE>_SHORT` for Humanoid, Undead, Demon, Beast, Dragonkin, Elemental, Giant and Mechanical, mapped to `spellDamageVs<Type>`.
    - These are situational: weighted at 0.25 of spell damage in DPS – Solo only, 0 elsewhere.
    - When one decides the why line, it ends with "(vs humanoids only)".
  - `ITEM_MOD_SPELL_RESISTANCE_ALL_SCHOOLS_SHORT` maps to `allResist`. It counts as each school (weight 0 in every current preset).
- Weapon DPS (`ITEM_MOD_DAMAGE_PER_SECOND_SHORT`) stays unweighted for casters. Physical presets weight it: 7 per DPS point (hunter 9, tank 2, feral 0).

## [0.1.1]

Fixes from the first in-game test of 0.1.0: bag items only ever showed green or gray, never a red downgrade, and some showed "+N score" instead of a %.

Cause: an equipped item whose stats couldn't be read was cached as an item with no stats. `Stats.Get` treated an item as ready as soon as `GetItemInfo` had its name. If `GetItemStats` then returned nothing, it stored an empty stat table for the rest of the session. That made the equipped item score 0, and a 0 baseline fell through to the "+N score" display (new − 0, never negative).

### Fixed
- "Couldn't read" is never 0 any more. An item counts as read only when `GetItemStats` returns stats, or when the item has finished loading (`Item:ContinueOnItemLoad` / `GET_ITEM_INFO_RECEIVED`, plus a short retry) and still has none.
  - Until then the tooltip says `PathPack-Gear: loading…`. Open tooltips are rebuilt (`RebuildFromTooltipInfo`) when the data arrives.
  - The total gear score waits the same way. Results that depend on a loading item aren't cached.
- Stats are read from the full link first, then the bare item string, then `item:<id>`. When a fallback was needed, it's logged once per item.
- Always a %, never a raw score:
  - Filled slot: (new − equipped) ÷ equipped. Downgrades are red and negative, and an item with no weighted stats replacing one that has some is −100%.
  - Empty slot: `+X% (empty slot)`, as a % of the total equipped score. The same formula applies when the equipped item has no weighted stats (`equipped has no weighted stats`).
  - Only a genuinely 0 total (naked, or nothing weighted) shows `New — no comparable stats yet`.

### Added
- `/ppgear dumpequipped` writes every equipped slot (1–19) to the debug log: slot id and name, link, how the stats were read, raw stats with each key's mapping, mapped stats, and the score under the current preset. It ends with the total gear score.
- `/ppgear dumpitem` now also shows the full-link `GetItemStats` key count and how the stats were read. It lists the equipped item(s) the item is compared with (slot, item, score), this item's score, the compared score, the total equipped score and the result kind.
- `/ppgear status` shows how many items are still loading.
- `/pggear` works as another name for `/ppgear`.

## [0.1.0]

Skeleton release: the tooltip line, scoring and slot comparison all work, but every weight is a **placeholder**.

### Added
- Addon `PathPack - Gear` (folder `PathPack-Gear`, interface 16001, `## OptionalDeps: PathPack`).
  - With PathPack (API 2 or later), it registers as the "Gear" module, adds a **Gear** page under Interface in the PathPack settings window, and writes every diagnostic to PathPack's debug log under the source "PathPack - Gear".
  - Without PathPack, it uses a plain panel in Options → AddOns and a small in-memory diagnostics buffer that `/ppgear debug` prints to chat.
- **Tooltip line** on item tooltips: `PathPack-Gear: +12.4% (Holy · Raid – Renew)`, green for better, red for worse, gray within ±0.5%. A gray line under it names the stat whose weighted change is biggest, e.g. `+18 Healing vs equipped`.
  - Hooked with `TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item)`. Clients without it fall back to `OnTooltipSetItem` on GameTooltip and ItemRefTooltip.
  - Covers bags, bank, loot, vendors, the auction house, quest rewards and chat links.
  - Skips items you're wearing shown from the character pane (`SetInventoryItem("player", 1–19)`) and the comparison tooltips.
- **Scoring**: score = Σ weight × stat. Equipped items are scored the same way.
  - Filled slot: (new − equipped) ÷ equipped.
  - Empty slot: the gain as a % of your total equipped score, or `+N score · New slot` when that total is 0.
  - When the compared item scores 0, the line shows the score difference instead of a %.
- **Slot comparison**:
  - Rings and trinkets are compared with the weaker equipped one.
  - Two-handers are compared with main hand + off hand together.
  - One-handers are compared with the main hand, or the weaker weapon while dual wielding.
  - One-handers and off-hands are compared with the two-hander while one is equipped.
  - Ranged, thrown, wands and relics are compared with slot 18.
  - Shirts, tabards, bags and ammo aren't scored.
- **Usability**: **Can't use** for an armor or weapon type the class can never equip (`Data/Proficiency.lua`, Classic baseline) and for anything the game marks red on the tooltip: class, race, untrained skill, profession or reputation. The red text becomes the second line. Items above your level show **Usable at level N**.
- **Cache**: results are stored per item link with a hash of the equipped gear and the preset. The cache is cleared on equipment, level, talent, skill and preset changes. Item stats are cached per link for the session.
- **Stat keys** (`Data/StatKeys.lua`): raw `GetItemStats` keys map to internal stat names. Every hit and crit flavor maps to unified `hit` / `crit`. Healing (`spellHealing`), spell damage (`spellDamage`) and generic `spellPower` stay separate. Sockets are ignored. An unknown key is kept as `raw:<KEY>`, unweighted, and logged once per session.
- **Presets** (`Core/Presets.lua`, `Data/Weights/<Class>.lua`): spec → preset → `{ weights, caps, notes }`, each preset tagged placeholder, generic or researched.
  - Priest has six placeholder presets: Holy – Raid – Renew, Raid – General heals, Group heals; Shadow – DPS – Solo, DPS – Group, DPS – Raid.
  - Every other class gets one generic preset per spec, from four role sets: healer, caster DPS, physical DPS, tank.
- Slash commands:
  - `/ppgear` opens the settings.
  - `/ppgear status` shows the version, core, class, preset, weights source, tooltip hook, stats API and any unknown stat keys seen.
  - `/ppgear presets` lists your class's presets.
  - `/ppgear preset <name>` picks one, matching the full name, the preset name or a unique part, with "-" accepted for "–". The choice is saved per character.
  - `/ppgear dumpitem [link]` writes the raw stat table with each key's mapping, the score breakdown and the tooltip text to the debug log.
  - `/ppgear debug` opens the debug log.
- Settings page: tooltip line on/off, "why" line on/off, preset dropdown, and the preset's weights source and notes.
- Every debug log copy's header includes a PathPack - Gear block: version, schemas, tooltip hook, stats API, preset and cache counts.
- SavedVariables: `PathPackGearDB` (account-wide, schema 1, reserved) and `PathPackGearCharDB` (per character, schema 1: `preset`, `showTooltip`, `showWhy`), with a migration runner.
- README with the roadmap, `.pkgmeta` (leaves `Dev/` and `Tools/` out of packages).
