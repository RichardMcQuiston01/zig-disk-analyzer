# Roadmap

[Back to README](./README.md)

| [Status](#status) | [Suggested Order](#suggested-order) | [Tile Colors](#tile-colors) | [Palette Editor](#palette-editor) | [Visualization Method](#visualization-method) | [Deleting](#deleting) |

Planned features, with notes on how each could be built.
Finished features are described in [Features](./FEATURES.md) and [Configuration](./CONFIGURATION.md), not here.

## Status

- [ ] Setting: **Visualization method**: Squares, Circles, Spheres
- [ ] Delete while a scan is running
- [ ] Delete on Linux and macOS (to the Trash)

[Back to Top](#roadmap)

## Suggested Order

1. **Delete while a scan is running**. A small change to the scanner's locking; see [Deleting](#deleting).
2. **Delete on Linux and macOS**, to the Trash.
3. **Visualization method**. The largest change: a second layout and drawing mode.

[Back to Top](#roadmap)

## Tile Colors

The **Tile colors** setting, its built-in palettes (including **Colorblind-safe** and **High contrast**), **Seasonal**, **Color tiles by**, and following Windows' contrast themes are done; see [Configuration](./CONFIGURATION.md#tile-colors). What's left:

### Thanksgiving and other moving holidays

Thanksgiving isn't built in, since its date differs between the US and Canada and most countries don't mark it. Anyone can add it in the [palette editor](./CONFIGURATION.md#palette-editor) with a **Weekday** rule (4th Thursday of November). A southern hemisphere option is not planned; people there can change the season dates in the editor.

[Back to Top](#roadmap)

## Palette Editor

The editor, including import and export, is done; see [Configuration](./CONFIGURATION.md#palette-editor). What's left:

- **A live preview** of a sample treemap in the selected palette's colors.
- **Drag to reorder** swatches, in place of the **< Move** and **Move >** buttons.
- **Check any date**: the editor shows which palette **Seasonal** uses today; a date picker beside it would let you test your rules on other days.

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
