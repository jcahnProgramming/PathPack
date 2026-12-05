# PathPack - Gear

PathPack - Gear shows, on the tooltip of any item you hover, what % upgrade it is for you on WoW
Forever, plus one line saying why:

```
PathPack-Gear: +12.4% (Holy · Raid – Renew)
+18 Healing vs equipped
```

It works on items in your bags and bank, loot, vendors, the auction house, quest rewards and chat
links. Items you're wearing in the character pane are left alone.

It's part of the PathPack family. **PathPack** is optional: with it, PathPack - Gear adds a **Gear**
page to the PathPack settings window and writes its diagnostics to PathPack's debug log. Without it,
everything still works, with a plain options panel (Options → AddOns → PathPack - Gear) and status in
chat.

> **0.1.0 is a skeleton.** Every weight is a **placeholder**. The numbers show that scoring and slot
> comparison work, not what's actually best for you. Researched presets start with Priest in 0.3.0.

## Where it's going

PathPack - Gear isn't a static-weights Pawn clone. From 0.2.0, every score is worked out against your
**current** stats for your spec and play style:

- a stat past its cap (hit, for example) is worth about nothing;
- a stat below a breakpoint is worth more;
- regen stats are worth more when mana is your weakest link.

Weights come from a per-spec model of Forever's formulas, kept as editable data in
`Data/Weights/<Class>.lua`. They aren't copied from one guide, because the guides disagree.

Forever stat notes the model has to cover:

- Hit and Crit are unified across melee, ranged and spells.
- Expertise replaces weapon skill.
- Haste is a secondary stat.
- Spell Power is split into spell damage and spell healing, and healing also grants 1/3 of its value
  as spell damage.
- Some gear has situational bonuses.

## Using it

- Hover any piece of gear. The first line is the upgrade compared with what you have equipped:
  green means better, red means worse, and gray means within ±0.5%. The gray line under it names the
  stat that changes the most, weighted by your preset.
- `/ppgear` opens the settings: the tooltip line on/off, the "why" line on/off, and your preset.
- `/ppgear presets` lists your class's presets. `/ppgear preset <name>` picks one, for example
  `/ppgear preset renew` or `/ppgear preset dps - raid`. The full name, the preset name or any unique
  part of it works. Your choice is saved per character. The default is your class's first preset.
- `/ppgear status` shows the version, PathPack core, class, preset, where the weights come from
  (placeholder, generic or researched) and which tooltip hook is in use.
- `/ppgear dumpitem` writes the hovered item's raw stat table to the debug log, with how each key
  maps, the item's score, the equipped item(s) it's compared with and their scores, and its tooltip
  text. You can also pass a link: `/ppgear dumpitem
  <shift-click an item>`.
- `/ppgear dumpequipped` writes every equipped slot to the debug log: slot id, link, raw and mapped
  stats, and its score under your preset. It ends with the total gear score.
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
- Empty slot: `+X% (empty slot)`, the new item's score as a % of your total equipped score. The
  same applies when the equipped item has no weighted stats (`equipped has no weighted stats`).
- Only when your total equipped score is genuinely 0 (naked, or nothing weighted) does it say
  `New — no comparable stats yet`. A raw score is never shown.
- While the item, or an equipped item it's compared with, isn't loaded yet, the line says
  `PathPack-Gear: loading…`, and the tooltip updates itself when the data arrives. An item that
  can't be read is never counted as 0.
- Items you can't use show **Can't use** instead of a %. That covers an armor or weapon type your
  class can never equip, and anything the game marks red on the tooltip (class, untrained skill,
  profession, reputation). Items above your level show **Usable at level N**.

Results are cached per item and cleared when your gear, level, talents, skills or preset change.

## Presets in 0.1.0

| Class | Presets | Weights |
| --- | --- | --- |
| Priest | Holy: Raid – Renew, Raid – General heals, Group heals · Shadow: DPS – Solo, DPS – Group, DPS – Raid | placeholder |
| Every other class | One generic preset per spec, from four role sets: healer, caster DPS, physical DPS, tank | generic (placeholder) |

## Weights data

`Data/Weights/<Class>.lua` registers specs → presets → `{ weights, caps, notes }`:

```lua
ns.Presets.RegisterClass("PRIEST", {
	source = "placeholder",          -- placeholder | generic | researched
	specs = {
		{ name = "Holy", role = "healer", presets = {
			{ name = "Raid – Renew",
			  weights = { spellHealing = 1.0, mp5 = 1.4, ... },  -- score per point
			  caps = {},                                          -- 0.2.0
			  notes = "" },
		} },
	},
})
```

Weights are "score per point as the item reports it". Hit, crit, haste and expertise come as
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

This addon lives in its own repo (`D:\Dev\PathPack-Gear`), so `PathPack\scripts\link-addons.ps1`
doesn't link it. Link it by hand once:

```powershell
New-Item -ItemType Junction -Path "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\PathPack-Gear" -Target "D:\Dev\PathPack-Gear"
```

## Roadmap

| Version | Scope |
| --- | --- |
| 0.1.0 | Skeleton: tooltip hook, scoring with placeholder weights, slot comparison, stat key discovery (`/ppgear dumpitem`), presets by slash command, settings page |
| 0.2.0 | Stat engine: read your current stats; caps, breakpoints and diminishing value; a real "why" line |
| 0.3.0 | Priest: every preset researched and tuned (the template for the other classes) |
| 0.4.0 | Settings: preset picker per spec, spec auto-detect from talents, per-stat weight editor |
| 0.5.0–0.8.0 | The other classes, 2–3 per version, each with its own research pass |
| 0.9.0 | Polish, set bonuses and equip/use effects (flagged, not scored at first), release prep |
| 1.0.0 | Release: every class and spec |
