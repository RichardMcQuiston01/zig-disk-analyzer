# Roadmap

[Back to README](./README.md)

| [Status](#status) | [Suggested Order](#suggested-order) | [Drive Picker](#drive-picker) | [Themes](#themes) | [Tile Colors](#tile-colors) | [Explorer Right-Click Menu](#explorer-right-click-menu) | [Visualization Method](#visualization-method) | [Deleting](#deleting) |

Planned features, with notes on how each could be built.
Finished features are described in [Features](./FEATURES.md) and [Configuration](./CONFIGURATION.md), not here.

## Status

- [ ] Drive picker: **Scan** icon on each drive card
- [ ] Drive picker: **Last scanned** date under each drive
- [ ] Setting: **Theme**: Dark, Light, or System
- [ ] Setting: **Tile colors**: choose a color palette for the treemap
- [ ] Seasonal and holiday palettes, plus a **Seasonal** choice that follows the calendar
- [ ] Windows Explorer right-click menu: **Scan with DiskMosaic**
- [ ] Setting: **Visualization method**: Squares, Circles, Spheres
- [ ] Delete while a scan is running
- [ ] Delete on Linux and macOS (to the Trash)

[Back to Top](#roadmap)

## Suggested Order

1. **Drive picker items.** Small and independent.
2. **Command-line path.** Let `diskmosaic.exe "D:\Photos"` start scanning that drive or folder. The Explorer menu needs this, and it is useful on its own.
3. **Themes.** Today every UI color is a fixed constant. Moving them into a theme that can be swapped at run time is the main work, and the tile palettes build on it.
4. **Tile palettes**, then the **seasonal palettes**.
5. **Explorer right-click menu.**

[Back to Top](#roadmap)

## Drive Picker

### Scan icon

Add a **Scan** icon on the right side of each drive card, so it is clear that clicking the card starts a scan.

- The whole card stays clickable; the icon is a cue, not the only target.
- Use a new vector icon in `src/icons.zig`, drawn like the others. It should look different from **Rescan** (two arrows) and **Analyze** (magnifying glass). A "play" triangle or a radar sweep would both work.

### Last scanned

Show **Last scanned: Dec 4, 2026** under each drive letter, or **Last scanned: Never**.

- Save the time when a full drive scan finishes. A cancelled scan or a **Rescan Folder** doesn't count.
- Store it in `diskmosaic.ini`, one line per drive.
- Key it by the volume's ID (`GetVolumeNameForVolumeMountPointW`, which returns `\\?\Volume{GUID}\`) rather than by letter. A USB drive can get a different letter each time it is plugged in, and a different drive can take the letter it had.
- For recent scans, a friendlier form such as **Today, 3:05 PM** or **Yesterday** could replace the date.

[Back to Top](#roadmap)

## Themes

A **Theme** setting with three choices: **Dark** (default, today's look), **Light**, and **System**.

- **System** follows the Windows setting under Settings > Personalization > Colors > "Choose your default app mode". The app reads it from the registry: `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`, value `AppsUseLightTheme` (1 = light, 0 = dark). raylib doesn't pass on the "settings changed" message, so check it every two seconds or so; that read is cheap.
- If the value is missing (older Windows) or on Linux and macOS, **System** means Dark.
- Make the window title bar match with `DwmSetWindowAttribute` and `DWMWA_USE_IMMERSIVE_DARK_MODE` (attribute 20, Windows 10 20H1 and later).
- Move the `col_*` constants in `src/ui.zig` into a `Theme` struct with one value for Dark and one for Light, and read colors through it. Check every screen in both themes: dialogs, tooltips, the notice, and the danger buttons.
- Tile palettes need a light-theme version too, or tile label colors chosen by contrast (dark text on light tiles, light text on dark tiles).

[Back to Top](#roadmap)

## Tile Colors

### Palettes

A **Tile colors** setting to pick the treemap palette. Today a tile's color comes from a hash of its name, picked from one fixed list of 10 colors; that stays, with the list coming from the chosen palette.

Suggested built-in palettes:

| Palette | Idea |
|---|---|
| **Default** | Today's colors |
| **Colorblind-safe** | Based on the Okabe-Ito colors, which stay distinct with the common kinds of color blindness |
| **Pastel** | Softer colors, easier on the eyes in the Light theme |
| **Ocean**, **Forest**, **Sunset** | Shades of one family, for a calmer look |

Another idea: a **Color tiles by** setting, either **Name** (today) or **File type**. By file type, all videos would share a color, all images another, and so on, so you can see at a glance what kind of data fills a folder. The export already groups files by extension, so that list could be reused.

### Seasonal palettes

Holiday and season palettes, and a **Seasonal** palette choice that switches between them by date. This is one choice in the same palette list, not a separate setting, so there is only one place to pick colors.

| Palette | Dates | Colors |
|---|---|---|
| New Year | Jan 1 to Jan 7 | Gold, silver, midnight blue |
| Valentine's Day | Feb 1 to Feb 14 | Reds and pinks |
| St. Patrick's Day | Mar 10 to Mar 17 | Greens and gold |
| Easter | Palm Sunday to Easter Sunday | Pastel yellow, lilac, mint, pink |
| Spring | Mar 20 to Jun 20 | Fresh greens, blossom pink |
| Summer | Jun 21 to Sep 22 | Bright blue, sun yellow, coral |
| Fall | Sep 23 to Nov 30 | Orange, rust, brown, gold |
| Halloween | Oct 1 to Oct 31 | Orange, purple, black |
| Christmas | Dec 1 to Dec 25 | Red, green, gold, white |
| Winter | Dec 26 to Mar 19 | Icy blues, white, silver |

- A holiday wins over the season it falls in.
- Easter moves every year. Work out its date with the standard calculation (the "anonymous Gregorian" algorithm); it is about 15 lines and easy to unit-test against known years.
- The seasons above are for the northern hemisphere. Open question: add a **Southern hemisphere** option, or leave it.
- Thanksgiving is on a different date in the US and Canada, and isn't marked in most countries, so it is left out for now.
- Keep the date-to-palette choice in its own file with no drawing code, so the date ranges and the Easter calculation can be unit-tested.

[Back to Top](#roadmap)

## Explorer Right-Click Menu

Yes, this is possible. Add a **Scan with DiskMosaic** item to the right-click menu for drives and folders in Windows Explorer. One item covering both is simpler than separate "Scan Drive" and "Scan Folder" items, since the app can tell which it was given.

- **First, the command line**: the app needs to take a path when started, as in `diskmosaic.exe "D:\Photos"`, and start scanning it straight away.
- **No installer and no admin rights.** Add a setting, **Add to Explorer right-click menu**, that writes the menu keys under `HKCU\Software\Classes`, which only affects the current user:
  - `Drive\shell\DiskMosaic`: right-clicking a drive
  - `Directory\shell\DiskMosaic`: right-clicking a folder
  - `Directory\Background\shell\DiskMosaic`: right-clicking empty space inside a folder

  Each key gets the item text, an `Icon` value pointing at the exe, and a `command` subkey of `"<path to diskmosaic.exe>" "%V"`.
- **Turning the setting off** deletes those keys. If someone deletes the exe without turning it off first, the menu item stays but does nothing; TROUBLESHOOTING.md should say how to remove it.
- **Moving the exe** would break the item, since it stores the exe's path. On startup, if the setting is on and the stored path doesn't match where the app is running from, the app rewrites it.
- **Windows 11** shows items added this way under **Show more options** (or Shift+F10), not in the short menu. The short menu only accepts items from apps with a package identity (an MSIX or "sparse" package) that is code-signed. That isn't practical for an unsigned app, so the item will be one click deeper on Windows 11. Windows 10 shows it directly.

[Back to Top](#roadmap)

## Visualization Method

A setting for how the treemap draws: **Squares** (today), **Circles**, or **Spheres**.

- **Circles**: circle packing, where each circle's area matches its size. Use a front-chain packing algorithm, like d3's `packSiblings`, then scale the packed group to fit the panel. Circles leave gaps, so they show less detail than squares; that is the trade-off for the look.
- **Spheres**: the same layout as Circles, with each circle drawn as a radial gradient (`DrawCircleGradient`), the light spot offset toward the top-left, plus a small highlight. A 3D look without any 3D drawing.
- Keep layout and drawing behind one interface (`layout(sizes, area) -> shapes`, `draw(shape)`), so hovering, tooltips, and click-to-open work the same in every mode.

[Back to Top](#roadmap)

## Deleting

- **While a scan is running**: today **Delete** is grayed out until the scan finishes. To allow it sooner, the scanner thread would apply the removal under its lock, so the tree stays consistent.
- **On Linux and macOS**: move items to the Trash. On Linux use `gio trash` or the freedesktop.org trash layout; on macOS, Finder's move-to-trash.

[Back to Top](#roadmap)

---

[Back to README](./README.md)
