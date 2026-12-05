# Changelog: PathPack - Gear

All notable changes to PathPack - Gear are listed here. Versions follow [Semantic Versioning](https://semver.org/).
Version 1.0.0 is reserved for the agreed 1.0 release; everything before it is pre-release.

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
