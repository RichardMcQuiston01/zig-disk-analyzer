# Roadmap

[Back to README](./README.md)

| [Status](#status) | [Suggested Order](#suggested-order) | [Drive Picker](#drive-picker) | [Themes](#themes) | [Tile Colors](#tile-colors) | [Palette Editor](#palette-editor) | [Sharing Palettes](#sharing-palettes) | [Explorer Right-Click Menu](#explorer-right-click-menu) | [Visualization Method](#visualization-method) | [Deleting](#deleting) |

Planned features, with notes on how each could be built.
Finished features are described in [Features](./FEATURES.md) and [Configuration](./CONFIGURATION.md), not here.

## Status

- [ ] Drive picker: **Scan** icon on each drive card
- [ ] Drive picker: **Last scanned** date under each drive
- [ ] Setting: **Theme**: Dark, Light, or System
- [ ] Setting: **Tile colors**: choose a color palette for the treemap, including **Colorblind-safe** and **High contrast** (WCAG)
- [ ] Seasonal and holiday palettes, plus a **Seasonal** choice that follows the calendar
- [ ] Palette editor: change colors and date rules, and create new palettes
- [ ] Import and export palettes as JSON files, for sharing
- [ ] Windows Explorer right-click menu: **Scan with DiskMosaic**
- [ ] Setting: **Visualization method**: Squares, Circles, Spheres
- [ ] Delete while a scan is running
- [ ] Delete on Linux and macOS (to the Trash)

[Back to Top](#roadmap)

## Suggested Order

1. **Drive picker items.** Small and independent.
2. **Command-line path.** Let `diskmosaic.exe "D:\Photos"` start scanning that drive or folder. The Explorer menu needs this, and it is useful on its own.
3. **Themes.** Today every UI color is a fixed constant. Moving them into a theme that can be swapped at run time is the main work, and the tile palettes build on it.
4. **Tile palettes**, then the **seasonal palettes**. Build them on the same data the editor will use (below), so the built-in palettes are just palettes the app ships with.
5. **Palette editor**, then **import and export**.
6. **Explorer right-click menu.**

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
- Tile palettes need a light-theme version too, and tile label colors chosen by contrast (dark text on light tiles, light text on dark tiles). See [High contrast and WCAG](#high-contrast-and-wcag).

[Back to Top](#roadmap)

## Tile Colors

### Palettes

A **Tile colors** setting to pick the treemap palette. Today a tile's color comes from a hash of its name, picked from one fixed list of 10 colors; that stays, with the list coming from the chosen palette.

Suggested built-in palettes:

| Palette | Idea |
|---|---|
| **Default** | Today's colors |
| **Colorblind-safe** | Based on the Okabe-Ito colors, which stay distinct with the common kinds of color blindness |
| **High contrast** | Meets the WCAG contrast guidelines; see below |
| **Pastel** | Softer colors, easier on the eyes in the Light theme |
| **Ocean**, **Forest**, **Sunset** | Shades of one family, for a calmer look |

Another idea: a **Color tiles by** setting, either **Name** (today) or **File type**. By file type, all videos would share a color, all images another, and so on, so you can see at a glance what kind of data fills a folder. The export already groups files by extension, so that list could be reused.

### High contrast and WCAG

The **High contrast** palette follows the WCAG 2.2 contrast guidelines (success criteria 1.4.3 and 1.4.11). Contrast is measured as a ratio from 1:1 (no difference) to 21:1 (black on white):

| What | Minimum | WCAG rule |
|---|---|---|
| Tile labels against their tile | 4.5:1 (7:1 for the stricter AAA level) | 1.4.3 Contrast, for text |
| Each tile against the treemap background | 3:1 | 1.4.11 Non-text Contrast |
| Tile against tile | No WCAG number applies | Tiles already have a 1px border in the background color; make it 2px, so neighbors never blend even when two colors are close |

- Pick label colors per tile, black or white, whichever has more contrast. Today labels are always drawn in the background color, and the size line is faded to 75%; High contrast should draw both at full strength. The other palettes would benefit from per-tile label colors too.
- It needs a dark and a light version, one for each theme, since a color that stands out on a dark background may not on a light one.
- Add a unit test that computes these ratios for every built-in palette in both themes, using the WCAG relative-luminance formula. Then a later color tweak can't quietly break them.
- **Windows contrast themes**: when Windows' own high contrast mode is on (`SystemParametersInfoW` with `SPI_GETHIGHCONTRAST`), the **System** theme could switch to the High contrast palette and colors automatically.
- Don't rely on color alone (WCAG 1.4.1). Today files are gray and folders are colored, and that is the only difference between them. High contrast should add a second cue, such as a light diagonal hatch on file tiles. Small tiles have no label, but the hover tooltip shows their name and size.

The same checks help with custom palettes. In the editor, each swatch shows its contrast ratio against the background and the label color it gets, with a warning icon below 3:1. It's a warning, not a block, since some people want a low-contrast look.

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
- The seasons above are for the northern hemisphere. A southern hemisphere option is not planned; people there can change the date rules in the editor.
- Thanksgiving isn't built in, since its date differs between the US and Canada and most countries don't mark it. Anyone can add it with a "4th Thursday of November" rule.
- Keep the date-to-palette choice in its own file with no drawing code, so the date ranges and the Easter calculation can be unit-tested.

[Back to Top](#roadmap)

## Palette Editor

Palettes can be changed, including their date rules, and new ones can be created. Open it from **Settings** with **Edit palettes...**.

### What a palette holds

- A **name**.
- **Colors**: 2 to 16 of them. Tiles pick one by a hash of their name, as today.
- **Date rules** (optional): when **Seasonal** should use this palette. A palette with no rules is only used when picked by hand.
- **Priority**: when several palettes' dates match the same day, the highest priority wins. Holidays start higher than seasons, so Christmas beats Winter.

### Date rules

Three kinds cover every built-in palette, plus the common holidays that move:

| Kind | Example | Covers |
|---|---|---|
| **Date range** | Dec 1 to Dec 25 | Most holidays and seasons. A range may wrap past the new year, like Winter's Dec 26 to Mar 19. |
| **Around Easter** | 7 days before to 0 days after | Easter, Mardi Gras (47 days before), Pentecost (49 after) |
| **Weekday in a month** | 4th Thursday of November, for 1 day | US Thanksgiving, Mother's Day, Labor Day. "Last" works too, as in last Monday of May. |

A palette can have more than one rule, for example two separate date ranges.

### The editor

- A list of palettes on the left, with **New**, **Duplicate**, **Delete**, **Import...** and **Export...**.
- On the right: the name, the color swatches, and the date rules for the selected palette, plus a live preview of a sample treemap in those colors.
- **Colors**: click a swatch to change it, with a hue bar, a saturation and brightness square, and a hex box (`#FF8A65`). **+** and **-** add and remove swatches, and dragging reorders them.
- **Date rules**: a row per rule, using drop-downs for the kind, month, day and weekday, so there is nothing to type.
- **Built-in palettes** can be edited too. The app saves only what was changed, and **Reset to built-in** undoes it. This way, a later version of the app can improve a built-in palette without overwriting your changes, and you can always get the original back.
- Above the rules, a line shows which palette **Seasonal** would use today, and on any date you pick, so you can check your rules.

### Things to build first

- **A text box.** The app has no text entry yet, and the editor needs one for names and hex colors.
- **Where palettes are saved**: in `palettes.json` next to the exe, beside `diskmosaic.ini`. A key=value file doesn't suit a list of palettes with nested rules. If `palettes.json` is missing or damaged, the app uses the built-in palettes and says so, rather than failing to start.
- **The date logic**, kept in its own file with no drawing code, so the rules and the Easter calculation can be unit-tested.

[Back to Top](#roadmap)

## Sharing Palettes

**Export...** saves one palette, or all of them, as a JSON file. **Import...** reads one back in. You can also drag a `.json` file onto the window to import it.

The file is plain, readable JSON, so it can be shared in a forum post, a gist, or a chat message:

```json
{
  "format": "diskmosaic-palettes",
  "version": 1,
  "palettes": [
    {
      "name": "Christmas",
      "priority": 20,
      "colors": ["#C62828", "#2E7D32", "#F9A825", "#FAFAFA", "#8D6E63"],
      "dates": [
        { "kind": "range", "from": "12-01", "to": "12-25" }
      ]
    },
    {
      "name": "US Thanksgiving",
      "priority": 20,
      "colors": ["#BF5B17", "#E6A23C", "#8C4A1E", "#D9C27E"],
      "dates": [
        { "kind": "weekday", "month": 11, "weekday": "thursday", "nth": 4, "days": 1 }
      ]
    }
  ]
}
```

- **Export choices**: one palette, or all of them. A palette's date rules are always included with it; for sharing colors only, the other person can delete the rules after importing. A separate "rules only" export doesn't seem worth the extra choice, since rules mean nothing without the palette they pick.
- **Checks on import**: `format` and `version` must match; colors must be `#RRGGBB`; 2 to 16 colors; names up to 40 characters; dates must be real (no Feb 30). A file that fails gets a notice naming the first problem, and nothing is imported. Unknown fields are ignored, so a newer app's files still mostly load in an older one.
- **Same name as an existing palette**: ask **Replace**, **Keep both** (the import gets "(2)" added), or **Skip**.
- **Saving and opening files**: the Windows Save and Open dialogs (`GetSaveFileNameW`, `GetOpenFileNameW`), so people can pick any folder. Elsewhere, save next to the exe and rely on drag-and-drop to import.
- **Safety**: an imported file only holds colors, names and dates. The app never runs anything from it, so sharing palettes carries no risk.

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
