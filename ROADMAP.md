# Roadmap

[Back to README](./README.md)

| [Status](#status) | [Suggested Order](#suggested-order) | [Tile Colors](#tile-colors) | [Palette Editor](#palette-editor) | [Sharing Palettes](#sharing-palettes) | [Visualization Method](#visualization-method) | [Deleting](#deleting) |

Planned features, with notes on how each could be built.
Finished features are described in [Features](./FEATURES.md) and [Configuration](./CONFIGURATION.md), not here.

## Status

- [ ] Setting: **Color tiles by**: Name or File type
- [ ] **System** theme follows Windows' contrast themes
- [ ] Seasonal and holiday palettes, plus a **Seasonal** choice that follows the calendar
- [ ] Palette editor: change colors and date rules, and create new palettes
- [ ] Import and export palettes as JSON files, for sharing
- [ ] Setting: **Visualization method**: Squares, Circles, Spheres
- [ ] Delete while a scan is running
- [ ] Delete on Linux and macOS (to the Trash)

[Back to Top](#roadmap)

## Suggested Order

1. **Seasonal palettes**. The tile palettes are already plain data (a name and its colors, in `src/palette.zig`), the same shape the editor will use, so seasonal palettes are just more built-in palettes plus date rules.
2. **Palette editor**, then **import and export**.

[Back to Top](#roadmap)

## Tile Colors

The **Tile colors** setting and its built-in palettes, including **Colorblind-safe** and **High contrast**, are done; see [Configuration](./CONFIGURATION.md#tile-colors). What's left:

### Color tiles by

A **Color tiles by** setting, either **Name** (today) or **File type**. By file type, all videos would share a color, all images another, and so on, so you can see at a glance what kind of data fills a folder. The export already groups files by extension, so that list could be reused.

### Windows contrast themes

When Windows' own high contrast mode is on (`SystemParametersInfoW` with `SPI_GETHIGHCONTRAST`), the **System** theme could switch to the **High contrast** palette automatically.

### Contrast checks for custom palettes

The WCAG checks in `src/palette.zig` work for any colors. In the [editor](#palette-editor), each swatch shows its contrast ratio against both backgrounds, with a warning icon below 3:1. It's a warning, not a block, since some people want a low-contrast look. Labels need no check: black or white is always at least 4.58:1 on any color.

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
