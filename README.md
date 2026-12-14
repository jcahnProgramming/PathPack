# PathPack

**Small, focused quality-of-life addons for WoW Forever: a Prayer of Mending tracker that follows every bounce, group buff timers, a time-to-level clock and more, in one download.**

[![Latest release](https://img.shields.io/github/v/release/jcahnProgramming/PathPack?label=release)](https://github.com/jcahnProgramming/PathPack/releases/latest)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue)](LICENSE)
[![WoW Forever](https://img.shields.io/badge/WoW-Forever-1f6feb)](#install)
[![Buy Me a Coffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-pathplays-FFDD00?logo=buymeacoffee&logoColor=black)](https://buymeacoffee.com/pathplays)

<!-- TODO: hero screenshot. Add .previews/01-pom-tracker-overlay.png (see .previews/README.md), then
     remove this comment's first and last lines so the image below shows:
![The Prayer of Mending tracker in combat with the live overlay](.previews/01-pom-tracker-overlay.png)
-->

## What's in the pack

One download, four addons. Each feature has its own switch in the settings window (`/pathpack` or `/pp`).

### PathPack (core)

The settings window and the features every character gets.

- **Time To Level**: a small clock showing how long until your next level, smoothed so one big turn-in
  doesn't make it jump. Click it for a leveling history window.
- **Group Buffs**: a menu showing who's missing your buffs (click an icon to cast it on them), and a timer
  grid with each buff's time left on everyone (green, yellow, red).
- **Soulstone Watch**: an icon with the time left while a Soulstone is on you, and a heads-up when it drops.
- **Themes and windows**: five color presets (Dark, Alliance, Horde, Light, Class) for every PathPack
  window, a minimap button, and one page to show, lock and reset every window.
- **What's New** after each update, and an **About** page with versions, links and credits.

### PathPack - Priest

Priest-only tools. On other classes this folder loads and does nothing.

- **Prayer of Mending Tracker**: who has your PoM, the time left on the current jump and the charges left.
  - **Live in combat**: the game itself draws your PoM over the tracker (holder, time, charges) and keeps
    following it as it bounces, even while addons can't read auras. When it can't, the tracker keeps
    counting on its own clock and says "est.".
  - **Click to cast** (off by default): left, middle and right click each cast their own spell and rank on
    whoever has your PoM. Defaults: Renew, Flash Heal, Flash Heal (Rank 1). Pick any friendly spell you
    know, with "Highest known" or a fixed rank.
- **Priest buffs** in the Group Buffs menu and timers: Fortitude, Divine Spirit, Shadow Protection,
  Inner Fire and Fear Ward, each with its own switch.
- **Dark Sacrifice Guard** (Undead priests): greys out Dark Sacrifice on the default action bars while
  casting it would kill you. Visual only; it can't block the cast.
- **Shadow Word: Death Guard**: greys out Shadow Word: Death on your action bars while its backlash (30%
  of your max health if the target survives) could kill you. Visual only; it can't block the cast.

### PathPack - Gear

- Every item tooltip gets a line with the % upgrade the item is for your character, and why
  (for example "+18 Healing: your main stat"), compared with what you're wearing.
- Works on bags, bank, loot, vendors, the auction house, quest rewards and chat links.
- Pick a preset for your spec and play style with `/ppgear`.
- **Work in progress:** every stat weight, cap and breakpoint is still a placeholder. Treat the numbers as
  rough until researched presets arrive (Priest first).

### PathPack - UI

- Save your whole UI setup (every addon's settings) as a named profile, shared across your characters.
  `/ppui` opens it.
- Rename, re-capture, delete and inspect profiles, and choose which addons go into them.
- **Work in progress:** this version saves profiles. Applying a profile to a character (with a backup and
  undo) is the next step and isn't in yet.

## Install

PathPack - Priest only switches on for priests. On other classes it stays idle, so there's no need to
remove it.

- **WowUp** (including the CurseForge edition): **Get Addons > Install from URL**, paste
  `https://github.com/jcahnProgramming/PathPack` and install. Updates then show up like any other addon,
  one update for all four. Once WowUp's Hub lists PathPack, searching "PathPack" in Get Addons finds it too.
- **Manual**: download `PathPack-vX.Y.Z-forever.zip` from
  [Releases](https://github.com/jcahnProgramming/PathPack/releases/latest) and extract it into your
  `World of Warcraft\_forever_\Interface\AddOns` folder. You should see `PathPack`, `PathPack-Priest`,
  `PathPack-Gear` and `PathPack-UI` folders there. To update, delete those four folders and extract the
  new zip.

Don't use GitHub's green **Code > Download ZIP** button or a release's "Source code" files: those are the
developer files, not the addon.

## Getting started

- `/pp` opens the settings window (or click the round **PP** minimap button). If another addon already
  uses `/pp`, type `/pathpack`.
- `/pp changelog` shows what changed in the latest updates.
- `/pp about` shows your installed PathPack addons, links and credits.
- `/pp status` prints what every feature is doing, for bug reports.
- **Moving frames**: unlock a frame, drag it, then lock it again. Every window has a **Lock** switch on
  the **Windows** page of the settings; the PoM tracker also has **Lock frame** on its own page. Unlocked
  frames stay visible so you can place them.

## Reporting bugs

Open an [issue](https://github.com/jcahnProgramming/PathPack/issues) and include:

1. What you did and what happened.
2. The output of `/pp status` (copy it from the debug log: `/pp debug`, then Select all and Ctrl+C).
3. Anything from the debug log (`/pp debug`) around the time it happened, and any Lua error text.

## Support

PathPack is free. If it makes your raids a little smoother and you'd like to say thanks,
[buy me a coffee](https://buymeacoffee.com/pathplays).

## License & credits

- PathPack is licensed under the [GPL-3.0](LICENSE).
- It bundles LibStub, CallbackHandler-1.0, LibDataBroker-1.1, LibDBIcon-1.0 and LibSharedMedia-3.0,
  each under its own license: see [PathPack/Libs/LICENSES.md](PathPack/Libs/LICENSES.md).
- Built by Path · MeowNetStudios.

---

Developers: repo layout, local testing, tests, changelogs, packaging and releases are in
[CONTRIBUTING.md](CONTRIBUTING.md). Each addon's own README has its full reference:
[PathPack](PathPack/README.md) · [PathPack - Priest](PathPack-Priest/README.md) ·
[PathPack - Gear](PathPack-Gear/README.md) · [PathPack - UI](PathPack-UI/README.md).
