# PathPack - Gear

> **PathPack - Gear** puts an upgrade % and a one-line reason on every item tooltip. It's part of the
> [PathPack](../README.md) pack and also works on its own. Its stat weights are still placeholders, so
> treat the numbers as rough for now. Install the whole pack from the [main page](../README.md#install).
> This page is the full reference.

PathPack - Gear shows, on the tooltip of any item you hover, what % upgrade it is for you on WoW
Forever, plus one line saying why:

```
PathPack-Gear: +12.4% (Holy · Raid – Renew)
+18 Healing — your main stat
```

It works on items in your bags and bank, loot, vendors, the auction house, quest rewards and chat
links. Items you're wearing in the character pane are left alone.

It's part of the PathPack family. **PathPack** is optional: with it, PathPack - Gear adds a **Gear**
page to the PathPack settings window and writes its diagnostics to PathPack's debug log. Without it,
everything still works, with a plain options panel (Options → AddOns → PathPack - Gear) and status in
chat.

> **Every weight, cap and breakpoint is still a placeholder.** 0.2.0 adds the stat engine, the
> machinery that values stats against your current character, but the numbers it uses are assumed.
> Researched presets start with Priest in 0.3.0.

## How it values an item

Most gear addons give every stat a fixed value: one point of hit is always worth the same. PathPack -
Gear instead looks at where your character is **now** and asks what swapping the item would change.

1. It reads your current stats from the game: Intellect, Spirit, healing, spell damage, mana regen,
   crit, hit, haste, defense and so on (`/ppgear stats` shows them).
2. It works out your stats after the swap: what you have now, minus the item you'd take off, plus the
   new one.
3. It values both states with your preset. Each stat is worth its weight per point, with three
   adjustments:
   - **Caps.** Past a cap, a stat is worth little or nothing. If you need 16% spell hit against
     bosses and already have 15%, an item with 3% hit only gets credit for 1%. If you have 18%,
     losing 2% costs nothing because you're still capped.
   - **Breakpoints.** Below a threshold a stat is worth more, for example defense for a tank who can
     still be crit.
   - **Pressure.** When a preset says mana is the weakest link, Spirit, mp5 and Intellect count for
     more.
4. The % is the new item's value against what your equipped item adds right now.

Gear ratings (hit, crit, haste, expertise, defense, dodge, parry, block) are converted to % using
the game's own numbers for your character (rating ÷ the % it gives you). If you have none of a rating
yet, an estimated table is used instead, and the why line marks those values with `~`.

Weights, caps and breakpoints are editable data in `Data/Weights/<Class>.lua`. They come from a
per-spec model of Forever's formulas, not from one guide, because the guides disagree.

Forever stat notes the model has to cover:

- Hit and Crit are unified across melee, ranged and spells.
- Expertise replaces weapon skill.
- Haste is a secondary stat.
- Spell Power is split into spell damage and spell healing, and healing also grants 1/3 of its value
  as spell damage.
- Some gear has situational bonuses.

## Using it

- Hover any piece of gear. The first line is the upgrade compared with what you have equipped:
  green means better, red means worse, and gray means within ±0.5%. The gray line under it gives the
  most important reason, for example:
  - `+18 Healing — your main stat`
  - `-2.0% hit, but you'd still be capped`
  - `Pushes you 1.5% over the spell hit cap vs bosses (wasted)`
  - `+14 Spirit — mana is your weakest link`
  - `Loses 12 Intellect (-0.20% crit, -180 mana)`
  - `+8 Spell Damage (vs humanoids only)`

  For rings, trinkets and weapons it ends with what the item is compared with (`· vs your weaker
  ring`). For an empty slot it ends with `· empty slot`.
- `/ppgear` opens the settings: the tooltip line on/off, the "why" line on/off, and your preset.
- `/ppgear presets` lists your class's presets. `/ppgear preset <name>` picks one, for example
  `/ppgear preset renew` or `/ppgear preset dps - raid`. The full name, the preset name or any unique
  part of it works. Your choice is saved per character. The default is your class's first preset.
- `/ppgear status` shows the version, PathPack core, class, preset, where the weights come from
  (placeholder, generic or researched) and which tooltip hook is in use.
- `/ppgear dumpitem` writes the hovered item's full math to the debug log:
  - its raw stat table and how each key maps;
  - the equipped item(s) it's compared with;
  - your current stats for each stat that changes, the stats after the swap, and the converted
    values with their source (live or estimated);
  - each stat's value, with `CLIPPED` where a cap cut it;
  - every why-line candidate, with the chosen one marked;
  - the tooltip text.

  You can also pass a link: `/ppgear dumpitem <shift-click an item>`.
- `/ppgear dumpequipped` writes every equipped slot to the debug log: slot id, link, raw and mapped
  stats, and what it adds now under your preset, per stat. It ends with what all your gear adds,
  and where you stand against each cap.
- `/ppgear stats` writes your current stats to the debug log: which game function supplied each one,
  your combat ratings, and every conversion (rating → %, Intellect → crit, Spirit → mana regen,
  Intellect → mana), each marked live or estimated.
- `/ppgear debug` opens the debug log filtered to PathPack - Gear. `/pggear` works as well as
  `/ppgear`.

### How items are compared

| Item | Compared with |
| --- | --- |
| Armor, neck, back | The item in that slot |
| Ring, trinket | The weaker of your two. If one slot is empty, it's an empty-slot gain |
| Two-hander | Main hand + off hand together (or your two-hander) |
| One-hander | Your main hand. While dual wielding, your weaker weapon. With a two-hander equipped, the two-hander |
| Main-hand only | Your main hand (or two-hander) |
| Off hand, shield, held in off hand | Your off hand. With a two-hander equipped, the two-hander |
| Ranged, thrown, wand, libram/idol/totem | The ranged/relic slot |

- Filled slot: (new − equipped) ÷ equipped. Downgrades are red and negative. An item with no
  weighted stats replacing one that has some is −100%.
- Empty slot: `+X% (empty slot)`, the new item's value as a % of what all your equipped gear adds.
  The same applies when the equipped item adds nothing now, because it has no weighted stats or only
  stats past a cap (`equipped adds nothing now`).
- Only when your total equipped score is genuinely 0 (naked, or nothing weighted) does it say
  `New — no comparable stats yet`. A raw score is never shown.
- While the item, or an equipped item it's compared with, isn't loaded yet, the line says
  `PathPack-Gear: loading…`, and the tooltip updates itself when the data arrives. An item that
  can't be read is never counted as 0.
- Items you can't use show **Can't use** instead of a %. That covers an armor or weapon type your
  class can never equip, and anything the game marks red on the tooltip (class, untrained skill,
  profession, reputation). Items above your level show **Usable at level N**.

Results are cached per item, keyed by your gear, your preset and a short fingerprint of your current
stats. A buff that moves a capped stat re-scores; one that doesn't keeps the cache. Your stats are
read again only when the game reports a change, and only when a tooltip needs them.

## Presets in 0.2.0

| Class | Presets | Weights |
| --- | --- | --- |
| Priest | Holy: Raid – Renew, Raid – General heals, Group heals · Shadow: DPS – Solo, DPS – Group, DPS – Raid | placeholder |
| Every other class | One generic preset per spec, from four role sets: healer, caster DPS, physical DPS, tank | generic (placeholder) |

Assumed caps and pressure (all replaced by research):

| Preset | Cap / breakpoint | Mana pressure |
| --- | --- | --- |
| Priest Holy: Raid – Renew / General heals / Group heals | none | 0.3 / 0.5 / 0.6 |
| Priest Shadow: DPS – Solo | spell hit 3% (same-level mobs), 25% value past it | 0.4 |
| Priest Shadow: DPS – Group | spell hit 5% (dungeon mobs), 10% value past it | 0.3 |
| Priest Shadow: DPS – Raid | spell hit 16% (bosses), nothing past it | 0.3 |
| Generic caster | spell hit 16% (bosses) | 0.2 |
| Generic healer | none | 0.4 |
| Generic physical | hit 9% (bosses; hunters measure ranged hit) | none |
| Generic tank | hit 9% (30% value past it); defense 440, worth 1.5× below | none |

The hit caps come from the miss chances in Forever's own character pane (spell 4/5/6/17%, melee
5/5.2/5.4/9% against targets 0–3 levels above you), minus the 1% spell miss that can't be removed.

## Weights data

`Data/Weights/<Class>.lua` registers specs → presets:

```lua
ns.Presets.RegisterClass("PRIEST", {
	source = "placeholder",          -- placeholder | generic | researched
	specs = {
		{ name = "Shadow", role = "caster", presets = {
			{ name = "DPS – Raid",
			  weights = { spellDamage = 1.0, hit = 0.9, ... },   -- value per item point
			  caps = {                                            -- optional
			    hit = { cap = 16, unit = "pct", overCapFactor = 0, label = "spell hit cap vs bosses" },
			  },
			  breakpoints = {                                     -- optional
			    -- { stat = "defense", at = 440, unit = "skill", bonusBelow = 0.5, label = "..." },
			  },
			  pressure = { resource = "mana", level = 0.3 },      -- optional, 0..1
			  mainStat = { "spellDamage", "spellDamageShadow" },  -- optional
			  notes = "" },
		} },
	},
})
```

- **`caps`**: per stat, `cap` in `unit`. `"pct"` is the game's converted value (hit/crit/haste %).
  `"skill"` is defense skill. `"points"` is the item's own units. Past the cap the weight is
  multiplied by `overCapFactor` (0 = worthless). `label` appears in the why line.
- **`breakpoints`**: below `at`, the weight is multiplied by `1 + bonusBelow`.
- **`pressure`**: Spirit, mp5 and Intellect weights are multiplied by `1 + level × scale`. The scales
  default to 0.5 for Spirit and mp5 and 0.25 for Intellect, and can be overridden with
  `stats = { ... }`. At 0.5 or more, the why line can say "mana is your weakest link". It only
  applies to characters with mana.
- **`mainStat`**: what the why line calls "your main stat". The default is the highest-weighted stat
  or stats.
- **`flavor`**: which hit, crit and haste the preset measures: `spell`, `melee` or `ranged`. The
  default comes from the role.
- Caps and breakpoints are shown as `ASSUMED` in the dumps unless the preset is `researched`.

The fallback rating table (used only when you have none of a rating) is `Data/Ratings.lua`. Its
values are estimates.

Weights are "value per point as the item reports it". Hit, crit, haste and expertise come as
rating points, so their weights are per rating point. Healing items already list a third of their
healing as spell damage, so DPS presets don't also weight healing.

Stat names are the internal ones from `Data/StatKeys.lua`. That file maps the raw keys the game
returns to internal names. A key it doesn't know is kept, unweighted, as `raw:<KEY>` and logged to
the debug log once per session.

## Saved variables

| Variable | Scope | Holds |
| --- | --- | --- |
| `PathPackGearDB` | account-wide | `schemaVersion` (1). Reserved for the 0.4.0 weight editor |
| `PathPackGearCharDB` | per character | `schemaVersion` (1), `preset` (`{ class, id }`), `showTooltip`, `showWhy` |

## Local testing

This addon lives in the PathPack monorepo (`PathPack-Gear/` in the repo). The repo's
`scripts\link-addons.ps1` junctions it into the WoW Forever AddOns folder together with the other
addons; see [Local testing](../CONTRIBUTING.md#local-testing) in CONTRIBUTING.md. Release zips are built
from this folder's `.pkgmeta`; see [Packaging](../CONTRIBUTING.md#packaging-and-releases).

## Roadmap

| Version | Scope |
| --- | --- |
| 0.1.0 | Skeleton: tooltip hook, scoring with placeholder weights, slot comparison, stat key discovery (`/ppgear dumpitem`), presets by slash command, settings page |
| 0.2.0 | Stat engine: read your current stats; live rating conversion; caps, breakpoints and mana pressure; swap evaluation; a real "why" line; `/ppgear stats` |
| 0.3.0 | Priest: every preset researched and tuned (the template for the other classes) |
| 0.4.0 | Settings: preset picker per spec, spec auto-detect from talents, per-stat weight editor |
| 0.5.0–0.8.0 | The other classes, 2–3 per version, each with its own research pass |
| 0.9.0 | Polish, set bonuses and equip/use effects (flagged, not scored at first), release prep |
| 1.0.0 | Release: every class and spec |
