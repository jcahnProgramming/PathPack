# PathPack - Priest

> **PathPack - Priest** adds priest tools to the [PathPack](../README.md) pack: a Prayer of Mending tracker
> that follows your PoM live in combat (with optional click-to-cast on the holder), priest buffs for the
> group buff menu, Dark Sacrifice Guard and Shadow Word: Death Guard. It only switches on for priests. Install the whole pack from
> the [main page](../README.md#install). This page is the full reference.

Small quality-of-life fixes for priests on WoW Forever. Part of the PathPack family.

**Requires [PathPack](../PathPack/README.md).** Install both. Open the settings with `/pathpack` (or `/pp`).
Each feature can be switched on or off there, and the change takes effect immediately.

In the settings window, everything in this pack is under **Class → Priest**: PoM Tracker, Dark Sacrifice
Guard, Shadow Word: Death Guard, then the Priest buffs. Everything in this pack only works on priest characters. On other classes
the Priest group is greyed out as "Not available on this character" and nothing runs.

## Features

### Prayer of Mending Tracker (on by default; settings: Class → Priest → PoM Tracker)

A small frame that shows where your Prayer of Mending is: its icon, who has it (class-colored), a bar with
the seconds left on the current jump, and the charges left (for example `3/5`). It only runs while you
know Prayer of Mending, the 31-point Holy talent. If you respec away from it, the frame goes away; learn
it again and it comes back without a `/reload`.

How it knows:

- **Your cast**: casting PoM starts a 30-second countdown on PathPack's own clock. A new cast replaces the
  old one (one PoM per priest). This always works, in combat too.
- **The real buff, whenever the game lets addons read it** (out of combat and outside boss encounters):
  your group is scanned for your PoM. The real holder, time left and charges replace the estimate. A PoM you
  put on the tank before the pull, and its jumps, are shown exactly.
- **In combat**, most aura data is secret to addons on WoW Forever. PathPack - Priest tries two things:
  - **Live tracking**: each group member's aura events are watched separately, and whatever the game leaves
    readable is used to follow the PoM as it jumps. When that works, the tracker says "confirmed (live)", and
    the time and charges are drawn by the game itself.
  - **Client-drawn overlay** (option "Client-drawn live overlay", on): drawn by the game exactly over the
    tracker, in the tracker's own look (holder name, time, charges, accent border), whenever the game finds your
    PoM on someone, even when addons can't read it. On WoW Forever this is the part that works in combat; the
    live tracking above is blocked there. **Test overlay** on the settings page shows the same look with one of
    your own buffs for 15 seconds, out of combat.

  When the game draws nothing, the tracker keeps counting on its own clock and shows it dimmer, with "est."
  after the seconds (e.g. "12 est."). When the 30 seconds run out in combat without confirmation, it shows "PoM: last on <name> —
  unconfirmed" in gray until your next cast or the rescan after combat.

Options: Always show frame (off), Show charges (on), Client-drawn live overlay (on), Lock frame (on), Scale
(50–200%), Reset position, Test overlay, and click casting (below).

#### Click casting (off by default)

Turn on **Click to cast on the PoM holder** and click the tracker: each mouse button casts its own spell on
whoever has your Prayer of Mending. The three rows sit right under the switch (greyed out while it's off):

| Button | Default | Choices |
|---|---|---|
| Left click | Renew, highest known | **Spell**: None, or any spell you know that targets a friendly player (Renew, Lesser Heal, Heal, Greater Heal, Flash Heal, Power Word: Shield, Prayer of Mending, Dispel Magic, Abolish Disease, Cure Disease, Power Word: Fortitude, Divine Spirit, Shadow Protection, Fear Ward, and others found in your spellbook) |
| Middle click | Flash Heal, highest known | **Rank**: "Highest known (auto)" or any rank you know, listed with its level |
| Right click | Flash Heal Rank 1 | |

Renew heals over time, so it heals the holder without using up a PoM charge. Direct heals do use one (the
settings say so under rows set to a direct heal). Auto ranks move up as soon as you learn a new rank,
without a `/reload`. 0.8.0's Click to Renew settings carry over: the switch, and a chosen Renew rank as the
left click's rank.

- **In combat** a click works on the game-drawn overlay (keep **Client-drawn live overlay** on). Every group
  member's overlay slot gets its own click button before combat. The game shows only the slot of whoever has
  your PoM, so the click follows the PoM as it jumps. Addons can't change a click's target in combat; this way
  nothing needs changing. Every 5 seconds in combat the overlay also asks the game to redraw your PoM, in case
  a jump was missed. If the game refuses, that stops for the session and `/pathpack status` says so.
- **Out of combat** a click on the tracker casts on the holder confirmed by the aura scan.
- **In combat with no overlay shown** (the tracker is estimating), a click does nothing, and the tooltip says
  why. The tracker's own click is switched off when combat starts, so it never casts on someone who had the
  PoM before the pull.
- **Unlocked** (for moving): clicks never cast, so dragging works.
- Changes (spells, ranks, on/off, lock) made in combat apply when combat ends.

The tooltip lists each button ("Left: Renew (Rank 10) on Undead"), or says why clicks are unavailable.
`/pathpack status` shows each button's spell and spell ID, the click buttons, the in-combat refresh, and how
many "action blocked" events named PathPack - Priest (it should stay 0).

**If a click does nothing:** type `/pp pomclick debug`, hover the tracker, click it once with each mouse
button, then open `/pp debug` and copy the lines that start with "click debug" (plus `/pathpack status`).
They show which frame was under the mouse and whether the click button saw the hover and the click. Type
`/pp pomclick debug` again to turn it off. `/pp pomclick` on its own prints what each button casts.

The holder's name is the name your raid frames show. WoW Forever characters have surnames, and the cast
reports the full "Name Surname"; out of combat it's matched to your group member and shown as their name.
In combat the cast's target text is secret and is shown exactly as the game sends it (the full name).
Unlock the frame to drag it. It stays visible while unlocked. `/pathpack status` shows which tracking tier is
active right now and whether in-combat jump tracking works on your client.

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

### Dark Sacrifice Guard (on by default; settings: Class → Priest)

Dark Sacrifice is the Undead priest racial: instant cast, it drains your health over 15 seconds and
restores mana. Casting it at low health can kill you. Other Undead classes don't get it, so the guard runs
only once your character has learned the spell (level 20). Until then it's greyed in the Priest list with
"Undead racial: shown once learned", and it turns on by itself when you learn it, without a `/reload`.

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
bar types were found, which buttons hold the spell, how many overlays are shown, and the guard's state. The spell ID, tooltip and drain
are also written once to the debug log after login (`/pathpack debug`).

### Shadow Word: Death Guard (on by default; settings: Class → Priest)

Shadow Word: Death is instant and hits hard, but if the target survives you take backlash damage. On
WoW Forever that backlash is **30% of your maximum health**, however much the spell hit for: crits and
spell power don't change it. Cast at low health, it can kill you.

While your health is at or below the backlash (30% of max health, plus a tenth of a percent to be safe),
every action button holding Shadow Word: Death, any rank, directly or through a macro, is grayed out. It
returns to normal as soon as you're healed above that.

- **Worst case.** The guard assumes the full backlash lands and nothing absorbs it. You can still survive
  a cast while it's gray: the backlash only lands if the target is still alive a moment after the hit,
  and Power Word: Shield absorbs it.
- The rule is read from the spell's tooltip ("...backlash damage equal to 30% of your maximum health"),
  so if Blizzard changes the number, the guard follows. If the tooltip ever goes back to "equal to the
  damage dealt", the guard uses the top of the tooltip's damage range times 2 for a crit. The tooltip
  doesn't include spell power, so that estimate could run low. If the tooltip can't be read, the guard
  shows nothing and `/pathpack status` says why.
- Works in combat. Your health stays hidden from addons; the game compares your health percentage with
  the threshold and shows or hides the gray copy, exactly like Dark Sacrifice Guard.
- Same bars, same look and same limits as Dark Sacrifice Guard (Blizzard, ElvUI with Masque,
  Bartender4; new buttons placed in combat start working when combat ends). Visual only; it can't block
  the cast.
- Runs once you know the spell (level 32; ranks at 40, 48 and 56 are picked up automatically). Before
  that it's greyed in the Priest list with "Learned at level 32".

`/pathpack status` shows the ranks you know, the highest rank's tooltip, the parsed damage range and
backlash rule, the worst case used and why no crit multiplier is needed, how health is compared, the bar
types and buttons found, the overlays shown and the guard's state.
