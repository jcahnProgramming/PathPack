# PathPack - Priest

Small quality-of-life fixes for priests on WoW Forever. Part of the PathPack family.

**Requires [PathPack](../PathPack/README.md).** Install both. Open the settings with `/pathpack` (or `/pp`).
Each feature can be switched on or off there, and the change takes effect immediately.

In the settings window, the Priest buffs are under **Class → Priest** and Dark Sacrifice Guard is under
**Race → Undead** (it's an Undead racial). Everything in this pack only works on priest characters. On
other classes the Priest group is greyed out as "Not available on this character" and nothing runs.

## Features

### Group buffs (needs PathPack 0.3.0 or newer)

PathPack - Priest gives PathPack's buff menu (`/pathpack buffs`) and buff timer window these
buffs. Only the ones you know show up:

| Buff | Counts as present | Notes |
| --- | --- | --- |
| Power Word: Fortitude | Power Word: Fortitude or Prayer of Fortitude | Casts the highest rank the target can receive |
| Divine Spirit | Divine Spirit or Prayer of Spirit | Talent. Always the highest rank, unless the game reports rank levels |
| Shadow Protection | Shadow Protection or Prayer of Shadow Protection | Casts the highest rank the target can receive |
| Inner Fire | Inner Fire | Self row only. The timer shows charges left (hover for time left) |
| Fear Ward | Fear Ward | Only if your priest knows it (Dwarf) |

The menu casts the single-target versions. The Prayer spells are recognized on players but not
cast yet. The spell IDs were checked against WoW Forever data shipped with ElvUI and RXPGuides.
Turn the menu and the timer grid on or off on the **General → Group Buffs** page of `/pathpack`.
Each buff also has its own switch under **Class → Priest** (Fortitude, Divine Spirit, Shadow
Protection, Inner Fire, Fear Ward; all on by default). A switched-off buff disappears from the menu
and the timer grid.

### Dark Sacrifice Guard (on by default; settings: Race → Undead)

Dark Sacrifice is the Undead priest racial: instant cast, it drains your health over 15 seconds and
restores mana. Casting it at low health can kill you.

While your current health is at or below the spell's total drain, every default Blizzard action button
holding Dark Sacrifice (directly or through a macro) is grayed out. It returns to normal as soon as you
are above the drain amount.

- Works everywhere, including in combat, dungeons, raids and PvP. WoW Forever hides your health from
  addons (it's a "secret value"), so the addon never reads it. The game itself compares your health with
  the drain and shows or hides a gray copy of the icon.
- The gray copy sits just above the icon, below the hotkey, charge count, cooldown swipe and border.
  When you're above the drain amount, the button looks exactly as it normally does.
- Masque and other skins: the gray copy uses the same icon mask as the button, so round or
  custom-shaped icons stay in shape.
- The drain amount is read from the spell's tooltip at runtime, so every rank works. Only flat amounts
  (like "1,010 of your own Health") are supported, not percentages.
- The spell is found by its WoW Forever spell ID, so it works in every client language.
- Visual only. It can't block the cast.
- Supported action bars:
  - Blizzard default bars
  - ElvUI, including ElvUI bars skinned with Masque
  - Bartender4, through LibActionButton (untested)

  Other bar addons (e.g. Dominos) aren't supported yet. If ElvUI or Bartender4 loads after PathPack,
  it's picked up automatically. When ElvUI replaces the Blizzard bars, the hidden Blizzard buttons
  are ignored.
- If you put Dark Sacrifice on a new button during combat, the gray-out for that button starts working
  when combat ends.

If the button doesn't gray out when it should, run `/pathpack status`. It shows the resolved spell ID,
whether the game reports the spell as known, the tooltip text that was parsed, the drain amount, which
bar types were found, which buttons hold the spell, how many overlays are shown, and the guard's state. With debug messages on (the
default in 0.x), the spell ID, tooltip and drain are also printed once in chat after login.
