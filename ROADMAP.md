# Roadmap

[Back to README](./README.md)

| [Status](#status) | [Suggested Order](#suggested-order) | [Tile Colors](#tile-colors) | [Palette Editor](#palette-editor) |

Planned features, with notes on how each could be built.
Finished features are described in [Features](./FEATURES.md) and [Configuration](./CONFIGURATION.md), not here.

## Status

Nothing is in progress. The sections below list smaller ideas left over from finished features.

[Back to Top](#roadmap)

## Suggested Order

1. **Palette editor preview**, a small sample treemap; see [Palette Editor](#palette-editor).
2. **Drag to reorder** swatches in the palette editor.
3. **Check any date** in the palette editor.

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

---

[Back to README](./README.md)
