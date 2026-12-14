# Configuration

[Back to README](../README.md)

| [Settings Window](#settings-window) | [Theme](#theme) | [Tile Colors](#tile-colors) | [Palette Editor](#palette-editor) | [Color Tiles By](#color-tiles-by) | [Visualization](#visualization) | [Font](#font) | [Text Size](#text-size) | [Small Files](#small-files) | [Button Type](#button-type) | [Settings File](#settings-file) |

## Settings Window

Pick **Edit > Settings...** in the menu bar to open it.

The choices are on three tabs:

| Tab | What's on it |
|---|---|
| **General** | [Font](#font), [Text Size](#text-size), [Hide files smaller than](#small-files), [Button Type](#button-type), and a preview line showing how text will look |
| **Visualization** | [Visualization](#visualization), with a small picture of each choice |
| **Theme** | [Theme](#theme), [Tile Colors](#tile-colors) and [Color Tiles By](#color-tiles-by) |

Each choice takes effect right away.
To close the window, click **Close** (the X), press Esc, or click outside it.

[Back to Top](#configuration)

## Theme

Under **Theme**, pick the app's colors.

| Choice | What you get |
|---|---|
| `Dark` | Light text on dark backgrounds. This is the default. |
| `Light` | Dark text on light backgrounds. |
| `System` | Follows Windows: Settings > Personalization > Colors > **Choose your default app mode**. If you change that while the app is open, the app follows within about two seconds. On Linux and macOS, and on Windows versions without that setting, System means Dark. |

When a Windows contrast theme is on (Settings > Accessibility > **Contrast themes**), **System** follows it instead:

- The app draws with the contrast theme's own colors for backgrounds, text, borders and highlights, as Windows asks apps to.
- Tiles use the **High contrast** palette, whatever **Tile colors** is set to. The Settings panel says so above the Theme and Tile colors rows.
- Windows draws the title bar itself.

Turning the contrast theme on or off while the app is open takes effect within about two seconds. **Dark** and **Light** ignore contrast themes.

On Windows 11, the title bar takes the color of the app's top bar, so the two blend together. On Windows 10 (version 20H1 or later), it turns dark or light to match, but Windows picks the exact color, and may use your accent color.

[Back to Top](#configuration)

## Tile Colors

Under **Tile colors**, pick the treemap's palette. Each button shows its palette's colors; hover over one to see its name.

| Choice | What you get |
|---|---|
| `Default` | The original colors. This is the default. |
| `Colorblind-safe` | The Okabe-Ito colors, which stay distinct with the common kinds of color blindness |
| `High contrast` | Follows the WCAG 2.2 contrast guidelines; see below |
| `Pastel` | Softer colors |
| `Ocean`, `Forest`, `Sunset` | Shades of one family, for a calmer look |
| `Seasonal` | Changes with the calendar; see below |

Folders get a color from the palette based on their name. Files stay gray.
Each palette works in both themes.
Tile names and sizes are black or white, whichever stands out more on that tile.

**Seasonal** picks a holiday or season palette by today's date. While you hover over it, or have it picked, the heading shows which one, as in **Tile colors: Seasonal (Christmas)**. It changes by itself at midnight, even with the app open.

| Palette | Dates |
|---|---|
| New Year | Jan 1 to Jan 7 |
| Valentine's Day | Feb 1 to Feb 14 |
| St. Patrick's Day | Mar 10 to Mar 17 |
| Easter | Palm Sunday to Easter Sunday (moves every year) |
| Halloween | Oct 1 to Oct 31 |
| Christmas | Dec 1 to Dec 25 |
| Spring | Mar 20 to Jun 20 |
| Summer | Jun 21 to Sep 22 |
| Fall | Sep 23 to Nov 30 |
| Winter | Dec 26 to Mar 19 |

A holiday wins over the season it falls in. The seasons are for the northern hemisphere.

**High contrast** meets these WCAG 2.2 guidelines in both themes:

- Tile names and sizes have at least 4.5:1 contrast with their tile (1.4.3), and sizes are not faded.
- Every tile, files included, has at least 3:1 contrast with the background (1.4.11).
- Tiles are 2 pixels apart, so neighbors never blend.
- File tiles have diagonal lines, so files and folders differ by more than color (1.4.1).

Unit tests check these ratios for every built-in palette, so a later color change can't quietly break them.

[Back to Top](#configuration)

## Palette Editor

Click **Edit palettes...** (the pencil) next to the **Tile colors** heading in Settings to change a palette or make your own.

- **The list** on the left has every palette: the built-in ones, then yours. **New** starts a palette from the Default colors; **Duplicate** copies the selected one. Built-in palettes have **Reset** instead of **Delete**, and show **(changed)** once edited.
- **Name**: click the box to rename your own palettes. Built-in names can't be changed. Two palettes can't share a name (case is ignored).
- **Colors**: 2 to 16. Click a swatch, then pick its color with the shade square and hue bar, or type a hex code like `#FF8A65`. **Add** copies the selected color after it, and **Remove** takes it out. To change the order, drag a swatch to a new place; the others make room as it passes. Below the hex box are the color's contrast ratios against the dark and light backgrounds, with a warning under 3:1. It's only a warning, so a low-contrast palette can still be saved.
- **Preview**: under the colors, a sample treemap of made-up folders and files in the palette, drawn the way your **Color tiles by** and **Visualization** settings draw the real one. Colored by name, the folders show every color in order, and the biggest one shows the swatch you're editing, so changes appear there as you drag. The preview shows when the window is tall enough.
- **Seasonal dates**: when **Seasonal** is picked, it uses this palette on these days. Each rule is one of:
  - **Dates**: a range like Dec 1 to Dec 25. It may wrap past the new year, like Dec 26 to Mar 19.
  - **Easter**: some days before to some days after Easter Sunday, which moves every year.
  - **Weekday**: the nth (or last) weekday of a month, for some days, like the 4th Thursday of November for 1 day.
- **Check a date**: under the dates, pick a month, day and year to see which palette **Seasonal** uses that day, so you can test your rules without waiting. It starts on today; **Today** goes back to it.
- **Priority**: when more than one palette's dates match a day, the highest priority wins. The built-in holidays are 20 and the seasons are 10. On a tie, the palette higher in the list wins.
- **Use Palette** (the check mark) makes the selected palette the **Tile colors** choice, which is the only way to pick a palette outside the Settings row, such as one of your own or a single seasonal palette.

Changes are saved when you click **Close** (the X).

### Sharing Palettes

- **Export...** saves the selected palette, or all your new and changed palettes, as a `.json` file to share or keep as a backup. On Windows you pick where it goes; elsewhere it is saved next to the app.
- **Import...** opens a palette file (Windows only). On any system, you can also drag a `.json` file onto the window.
- When an imported palette has the same name as one you have, the app asks: **Replace** yours, **Keep both** (the import gets "(2)" added), or **Skip**. With more than one to ask about, tick **Do the same for the other N** to answer once. Replacing a built-in palette keeps it a built-in, so **Reset** still brings back the original. A palette identical to one you have is left alone without asking.
- If anything in the file is wrong, nothing is imported, and a notice names the first problem.
- A palette file only holds names, colors and dates. The app never runs anything from it, so sharing palettes is safe.

### Palettes File

Your palettes are saved in `palettes.json`, next to `diskmosaic.ini`. Only what differs from the app is saved: your own palettes, and built-in palettes you changed. That way a later version of the app can improve a built-in palette you haven't touched, and **Reset** always brings back the original.

```json
{
  "format": "diskmosaic-palettes",
  "version": 1,
  "palettes": [
    {
      "name": "Thanksgiving",
      "priority": 20,
      "colors": ["#BF5B17", "#E6A23C", "#8C4A1E", "#D9C27E"],
      "dates": [
        { "kind": "weekday", "month": 11, "weekday": "thursday", "nth": 4, "days": 1 }
      ]
    },
    {
      "name": "Christmas",
      "builtin": "christmas",
      "priority": 20,
      "colors": ["#C62828", "#2E7D32", "#F9A825", "#FAFAFA", "#8D6E63"],
      "dates": [
        { "kind": "range", "from": "12-01", "to": "12-26" }
      ]
    }
  ]
}
```

| Field | Meaning |
|---|---|
| `name` | Up to 40 characters |
| `builtin` | Present on a changed built-in palette; its tag, like `christmas` |
| `priority` | 0 to 255 |
| `colors` | 2 to 16 colors, each `#RRGGBB` |
| `dates` | Up to 8 rules. `range` has `from` and `to` as `MM-DD`. `easter` has `before` and `after` in days. `weekday` has `month` (1 to 12), `weekday` (`sunday` to `saturday`), `nth` (1 to 5, or -1 for the last), and `days`. |

You can edit the file by hand while the app is closed. If the app can't read it, it says why, uses the built-in palettes, and keeps a copy of the file as `palettes.damaged.json` so the next save doesn't lose your work.

[Back to Top](#configuration)

## Color Tiles By

Under **Color tiles by**, pick what a tile's color means.

| Choice | What you get |
|---|---|
| `Name` | Each folder gets a color from its name, and files are gray. This is the default. |
| `File type` | Every tile is colored by the kind of file, so you can see at a glance what fills a folder. |

By file type, a file's kind comes from its extension, and a folder takes the color of the kind that fills most of its bytes. A legend under the treemap names each color in view, and hovering over a folder shows its share, as in **Mostly video (62%)**.

| Kind | Extensions (some of them) |
|---|---|
| Video | `.mp4`, `.mkv`, `.mov`, `.avi`, `.wmv` |
| Images | `.jpg`, `.png`, `.heic`, `.raw`, `.psd` |
| Audio | `.mp3`, `.wav`, `.flac`, `.m4a` |
| Documents | `.pdf`, `.docx`, `.xlsx`, `.pptx`, `.txt`, `.pst` |
| Archives | `.zip`, `.rar`, `.7z`, `.tar`, `.gz` |
| Disk images | `.iso`, `.vhdx`, `.vmdk`, `.wim` |
| Programs | `.exe`, `.dll`, `.msi`, `.sys`, `.jar` |
| Code | source files, `.json`, `.obj`, `.pdb`, `.lib` |
| Other | no extension, or one not in the list. Shown gray. |

The colors come from the **Tile colors** palette, in order: Video uses its first color, Images its second, and so on. A palette with fewer than 8 colors reuses them, so two kinds can share a color; the legend shows which.

The full list is in `src/file_types.zig`.

[Back to Top](#configuration)

## Visualization

On the **Visualization** tab, click a picture to pick how the treemap draws each item. The pictures use your **Tile colors**, and the line under them describes the one under the mouse.

| Choice | What you get |
|---|---|
| `Squares` | Rectangles that fill the whole panel. They show the most detail. This is the default. |
| `Circles` | Circles packed side by side, the biggest in the middle. Each circle's area matches its size. |
| `Spheres` | The same circles, shaded to look like balls lit from the upper left. |

Circles leave gaps between them, so they show less detail than squares.
In a folder with more than 1,500 items, Circles and Spheres draw the 1,500 largest. The others would be too small to see; they are still in the list.
With the **High contrast** palette, Spheres are drawn flat, like Circles, so labels keep their contrast.

[Back to Top](#configuration)

## Font

Pick one of three fonts. Arial is the default.

| Choice | File used on Windows |
|---|---|
| Arial | `arial.ttf` |
| Times New Roman | `times.ttf` |
| Courier | `cour.ttf` (Courier New) |

On Windows, the app loads these from the Windows `Fonts` folder.
On Linux, it uses the Liberation fonts, which have the same letter widths as these fonts. If those are missing, it uses DejaVu.

If the font file cannot be found, the app uses raylib's built-in font.
The settings window then says `Font file not found - using the built-in font`.
The built-in font only has basic English letters, so other letters show as `?`.

[Back to Top](#configuration)

## Text Size

| Choice | Size |
|---|---|
| Smaller | 80% of normal |
| Normal | The default size |
| Larger | 120% of normal |

The whole layout grows or shrinks with the text, including rows, buttons, and icons.

The app also follows your display's scale setting.
On a laptop set to 150% or 200% in Windows display settings, everything is drawn that much larger, so `Normal` looks the same size as on an ordinary monitor.

The first time a size is used, the app draws each letter at that exact size.
This keeps text sharp, but it can cause a short pause after you change a setting.

[Back to Top](#configuration)

## Small Files

Under **Hide files smaller than**, pick `Off`, `1 MB`, `10 MB`, `100 MB`, or `1 GB`. `Off` is the default.

Files below the size you pick leave the list and the treemap. Folders always stay.

The filter only changes what is shown.
Hidden files are still scanned and still count toward every folder's size, so it does not make a scan faster.
The line under the path says how many files are hidden in the open folder.

[Back to Top](#configuration)

## Button Type

Under **Button type**, pick what the buttons along the top show.

| Choice | What you see |
|---|---|
| `Icon Only` | A small picture on each button. Rest the mouse on a button to see its name. This is the default. |
| `Text Only` | The name of each button, with no picture. |
| `Both` | The picture and the name. |

The same choice applies to:

- the **Scan** cue on each drive card
- the **Theme** buttons in Settings (a moon for Dark, a sun for Light, and half of each for System), the **Edit palettes...** pencil, and **Close**
- the **New**, **Duplicate**, **Reset**, **Delete**, **Use Palette** and **Close** buttons in the palette editor
- the **Copy Command**, **Run in Terminal**, **Open Folder**, **Show in DiskMosaic**, **Open Disk Cleanup** and **Close** buttons in the Cleanup Suggestions list

Other buttons, such as **Cancel**, **Import...** and **Empty Recycle Bin**, always show text.

[Back to Top](#configuration)

## Settings File

Your choices are saved in `diskmosaic.ini`, in the same folder as the app. Folder sizes for [What Changed](./FEATURES.md#what-changed) go in a `snapshots` folder beside it.
After a normal build, that is `zig-out\bin\diskmosaic.ini`.
The Microsoft Store version can't write to its own folder, so it saves these in `%LOCALAPPDATA%\DiskMosaic` instead. See [Where Settings Are Saved](./DISTRIBUTION.md#where-settings-are-saved).

The app used to be called `diskviz`. If it finds an old `diskviz.ini` and no `diskmosaic.ini`, it reads the old file, so your choices carry over.

The file looks like this:

```ini
# DiskMosaic settings
theme=dark
tiles=default
color_by=name
shape=squares
font=arial
size=normal
min_size=off
buttons=icon
fm_sort_left=name_asc
fm_sort_right=size_desc
fm_folder_left=C:\Users\me\Downloads
fm_folder_right=D:\
last_scan.\\?\Volume{0e5f6c3a-1b2c-4d5e-8f90-123456789abc}\=1796396700
```

| Key | Allowed values |
|---|---|
| `theme` | `dark`, `light`, `system` |
| `tiles` | `default`, `colorblind`, `high_contrast`, `pastel`, `ocean`, `forest`, `sunset`, `seasonal`, a single seasonal palette like `christmas`, or `custom:` and the name of one of your palettes, like `custom:Thanksgiving` |
| `color_by` | `name`, `type` |
| `shape` | `squares`, `circles`, `spheres` |
| `font` | `arial`, `times`, `courier` |
| `size` | `smaller`, `normal`, `larger` |
| `min_size` | `off`, `mb1`, `mb10`, `mb100`, `gb1` |
| `buttons` | `icon`, `text`, `both` |
| `fm_sort_left`, `fm_sort_right` | How each side of the [File Manager](./FEATURES.md#file-manager) is sorted: `name`, `size` or `modified`, then `_asc` (A to Z, smallest or oldest first) or `_desc`. Written when you click a column heading. |
| `fm_folder_left`, `fm_folder_right` | The folder each side of the File Manager was last on. Written when a side changes folder; missing until you first open the File Manager. |
| `last_scan.<drive>` | When that drive was last scanned all the way through, in seconds since 1970 (UTC). Written by the app; see below. |

The `last_scan.` lines feed **Last scanned** on the drive picker.
On Windows, `<drive>` is the drive's volume ID rather than its letter, so a USB drive keeps its date when Windows gives it a different letter. Elsewhere it is the drive's path.
Delete a line to make that drive show **Never** again.

You can edit the file by hand while the app is closed.
A value the app does not know is ignored, and that setting uses its default.
Delete the file to go back to all defaults.

The file is listed in `.gitignore`, so your settings never end up in the repo.

[Back to Top](#configuration)

---

[Back to README](../README.md)
