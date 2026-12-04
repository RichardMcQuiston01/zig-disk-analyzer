# Roadmap

[Back to README](./README.md)

| [Status](#status) | [Suggested Order](#suggested-order) | [Tile Colors](#tile-colors) | [Palette Editor](#palette-editor) | [Sharing Palettes](#sharing-palettes) | [Visualization Method](#visualization-method) | [Deleting](#deleting) |

Planned features, with notes on how each could be built.
Finished features are described in [Features](./FEATURES.md) and [Configuration](./CONFIGURATION.md), not here.

## Status

- [ ] Setting: **Color tiles by**: Name or File type
- [ ] **System** theme follows Windows' contrast themes
- [ ] Import and export palettes as JSON files, for sharing
- [ ] Setting: **Visualization method**: Squares, Circles, Spheres
- [ ] Delete while a scan is running
- [ ] Delete on Linux and macOS (to the Trash)

[Back to Top](#roadmap)

## Suggested Order

1. **Import and export**. `palettes.json` already uses the sharing format below, and `src/palette_store.zig` already reads, checks and writes it, so what's left is the file dialogs, the **Replace / Keep both / Skip** question, and drag-and-drop.

[Back to Top](#roadmap)

## Tile Colors

The **Tile colors** setting, its built-in palettes (including **Colorblind-safe** and **High contrast**), and **Seasonal** are done; see [Configuration](./CONFIGURATION.md#tile-colors). What's left:

### Color tiles by

A **Color tiles by** setting, either **Name** (today) or **File type**. By file type, all videos would share a color, all images another, and so on, so you can see at a glance what kind of data fills a folder. The export already groups files by extension, so that list could be reused.

### Windows contrast themes

When Windows' own high contrast mode is on (`SystemParametersInfoW` with `SPI_GETHIGHCONTRAST`), the **System** theme could switch to the **High contrast** palette automatically.

### Thanksgiving and other moving holidays

Thanksgiving isn't built in, since its date differs between the US and Canada and most countries don't mark it. Anyone can add it in the [palette editor](./CONFIGURATION.md#palette-editor) with a **Weekday** rule (4th Thursday of November). A southern hemisphere option is not planned; people there can change the season dates in the editor.

[Back to Top](#roadmap)

## Palette Editor

The editor is done; see [Configuration](./CONFIGURATION.md#palette-editor). What's left:

- **Import...** and **Export...** buttons under the list; see [Sharing Palettes](#sharing-palettes).
- **A live preview** of a sample treemap in the selected palette's colors.
- **Drag to reorder** swatches, in place of the **< Move** and **Move >** buttons.
- **Check any date**: the editor shows which palette **Seasonal** uses today; a date picker beside it would let you test your rules on other days.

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
