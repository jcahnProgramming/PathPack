# Embedded libraries

PathPack embeds these libraries unchanged. Each one was copied from another addon installed in the
WoW Forever AddOns folder, picking the newest version (highest LibStub minor) found there. LibStub
loads only the newest copy of each library across all addons, so embedding them is harmless when
ElvUI, Masque or others ship the same libraries.

| Library | Version | Authors | Copied from | License |
| --- | --- | --- | --- | --- |
| LibStub | minor 2 | Kaelten, Cladhaire, ckknight, Mikk, Ammo, Nevcairiel, joshborke (credits in `LibStub.lua`) | `Questie/Libs/LibStub` | Public domain (stated in `LibStub.lua`). That copy ships an Ace3 BSD-style `LICENSE.txt`, kept here as `LibStub/LICENSE.txt`. |
| CallbackHandler-1.0 | minor 8 (r1298) | Ace3 Development Team (`LICENSE.txt`) | `Questie/Libs/CallbackHandler-1.0` | Ace3 BSD-style license, `CallbackHandler-1.0/LICENSE.txt` (shipped with that copy). |
| LibDataBroker-1.1 | minor 4 | tekkub (upstream project) | `Masque/Libs/LibDataBroker-1.1` | No license file is shipped with any installed copy; the upstream project is https://github.com/tekkub/libdatabroker-1-1. |
| LibDBIcon-1.0 | minor 57 | not named in the shipped file; the LibDBIcon-1.0 project | `Masque/Libs/LibDBIcon-1.0` | No license file is shipped with any installed copy; the upstream project is https://www.curseforge.com/wow/addons/libdbicon-1-0. |
| LibSharedMedia-3.0 | 12000005 (r186) | Elkano (header of `LibSharedMedia-3.0.lua`) | `ElvUI_Libraries/Game/Shared/LibSharedMedia-3.0` | LGPL v2.1 (stated in the header of `LibSharedMedia-3.0.lua`). |

The files are loaded by `Libs/Libs.xml`, listed in `PathPack.toc` before the Core files.

To update a library, copy the newer file over the old one (keep any license file next to it) and update
this table. The About page (`Features/About.lua`) lists the same authors and licenses.
