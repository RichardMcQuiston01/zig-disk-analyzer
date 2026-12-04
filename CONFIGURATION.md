# Configuration

[Back to README](./README.md)

| [Settings Window](#settings-window) | [Theme](#theme) | [Tile Colors](#tile-colors) | [Font](#font) | [Text Size](#text-size) | [Small Files](#small-files) | [Button Type](#button-type) | [Settings File](#settings-file) |

## Settings Window

Click **Settings** to open it.
The button is on the drive list screen and in the top bar while you browse.

Each choice takes effect right away.
A preview line shows how text will look.
To close the window, click **Done**, press Esc, or click outside it.

[Back to Top](#configuration)

## Theme

Under **Theme**, pick the app's colors.

| Choice | What you get |
|---|---|
| `Dark` | Light text on dark backgrounds. This is the default. |
| `Light` | Dark text on light backgrounds. |
| `System` | Follows Windows: Settings > Personalization > Colors > **Choose your default app mode**. If you change that while the app is open, the app follows within about two seconds. On Linux and macOS, and on Windows versions without that setting, System means Dark. |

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

The same choice applies to the **Scan** cue on each drive card, and to the **Copy Command**, **Open Folder**, **Show in DiskMosaic**, **Open Disk Cleanup** and **Close** buttons in the Cleanup Suggestions list.
Other dialog buttons, such as **Done**, **Cancel** and **Empty Recycle Bin**, always show text.

[Back to Top](#configuration)

## Settings File

Your choices are saved in `diskmosaic.ini`, in the same folder as the app.
After a normal build, that is `zig-out\bin\diskmosaic.ini`.

The app used to be called `diskviz`. If it finds an old `diskviz.ini` and no `diskmosaic.ini`, it reads the old file, so your choices carry over.

The file looks like this:

```ini
# DiskMosaic settings
theme=dark
tiles=default
font=arial
size=normal
min_size=off
buttons=icon
last_scan.\\?\Volume{0e5f6c3a-1b2c-4d5e-8f90-123456789abc}\=1796396700
```

| Key | Allowed values |
|---|---|
| `theme` | `dark`, `light`, `system` |
| `tiles` | `default`, `colorblind`, `high_contrast`, `pastel`, `ocean`, `forest`, `sunset`, `seasonal` |
| `font` | `arial`, `times`, `courier` |
| `size` | `smaller`, `normal`, `larger` |
| `min_size` | `off`, `mb1`, `mb10`, `mb100`, `gb1` |
| `buttons` | `icon`, `text`, `both` |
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

[Back to README](./README.md)
