# Screenshots (.previews)

WowUp's search (WowUp Hub) shows the images in this folder on PathPack's page, and the root README uses
them too. This folder is outside every addon folder, so it never ships in the release zip (the release
build also refuses to package it).

Drop PNG or JPG files here with these names (the number sets the order):

| File | What it shows |
| --- | --- |
| `01-pom-tracker-overlay.png` | The Prayer of Mending tracker in combat with the live overlay (holder name, game-drawn timer, charges, "live" tag). This is the README's main image. |
| `02-settings.png` | The PathPack settings window (`/pp`), ideally on the PoM Tracker page with the click casting rows. |
| `03-whats-new.png` | The What's New window after an update (`/pp changelog`). |
| `04-about.png` | The About page (`/pp about`). |

Tips:
- Crop to the frame or window plus a little of the game around it. Wide images of the whole screen are
  hard to read in WowUp.
- Keep each image under about 1 MB.
- No character, guild or player names you don't want public: blur or use a made-up character.
- WowUp reads this folder from the tagged release, so new images show up after the next release.
