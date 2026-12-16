# Tech Stack

[Back to README](../README.md)

| [Tools and Libraries](#tools-and-libraries) | [Project Layout](#project-layout) | [Design Notes](#design-notes) |

## Tools and Libraries

| Tool | Version | Used for |
|---|---|---|
| [Zig](https://ziglang.org/) | 0.16.0 or 0.17.0 | The language and the build system |
| [raylib](https://www.raylib.com/) | 5.5 | The window, drawing, fonts, and input |
| Windows shell functions | Built into Windows | Opening File Explorer and using the Recycle Bin |
| Foundation (macOS) | Built into macOS | Moving items to the Trash, loaded when needed |

The raylib copy in `vendor/raylib` uses the zlib license. Its terms are in `vendor/raylib/LICENSE`.

[Back to Top](#tech-stack)

## Project Layout

| Path | What it holds |
|---|---|
| `build.zig` | Build steps, raylib linking, and the test list |
| `build.sh`, `build.ps1` | Scripts that ask a few questions, run `zig build`, and offer to start the app |
| `docs/` | The Features, Configuration, Tech Stack and Troubleshooting guides |
| `docs/releases/` | Release notes, one file per version such as `v0.3.0.md`. The release workflow adds the file whose name matches the tag to the GitHub release |
| `packaging/` | The Microsoft Store package manifest and logos, the winget manifest templates, and `package.ps1`, which builds both. See [Distribution](./DISTRIBUTION.md) |
| `.github/workflows/packaging.yml` | Builds the Store package and winget manifests on pull requests that change them, without publishing |
| `.github/workflows/release.yml` | Builds the Windows zip and publishes a GitHub release when a tag such as `v0.3.0` is pushed. The tag must match the version in `build.zig.zon` |
| `build.zig.zon` | Package name, version, and minimum Zig version |
| `assets/` | The app icon (`.png` and `.ico`) and the Windows resource file that puts it on the `.exe` and the window, along with the version details on the `.exe`'s **Properties > Details** tab |
| `src/main.zig` | Opens the window and runs the main loop |
| `src/ui.zig` | The drive list, both views, the menus, the dialogs, and input |
| `src/scanner.zig` | The background scan and the tree of files and folders |
| `src/model.zig` | The `Node` type that stores one file or folder |
| `src/treemap.zig` | The math that lays out the treemap tiles |
| `src/circle_pack.zig` | The math that packs circles for the Circles and Spheres views |
| `src/drives.zig` | Finds the drives you can scan |
| `src/format.zig` | Turns byte counts into labels like `1.4 GB` |
| `src/folder_sizes.zig` | Measures folder sizes for the File Manager, one folder at a time, with the same scanner as a drive scan |
| `src/batch_rename.zig` | Works out the new names for Batch Rename (search and replace, counters, dates, case), checks them, renames, and undoes |
| `src/regex.zig` | A small regular expression engine, written like JavaScript's, for Batch Rename |
| `src/app_paths.zig` | Where the settings, palettes, snapshots and exports are saved: next to the app, or in `%LOCALAPPDATA%\DiskMosaic` for the Store version |
| `src/settings.zig` | The Settings choices and the settings file format |
| `src/system_theme.zig` | Reads Windows' light or dark app mode and contrast theme colors, and sets the title bar to match |
| `src/palette.zig` | The tile palettes, which one **Seasonal** picks, and the WCAG contrast math that checks them |
| `src/file_types.zig` | Sorts file names into kinds (video, images, ...) by extension, for coloring tiles by file type |
| `src/calendar.zig` | Date math, the Easter date, and the date rules for seasonal palettes |
| `src/palette_store.zig` | Reads and writes `palettes.json` and shared palette files, and decides what an import adds or replaces |
| `src/file_dialog.zig` | The Windows Save, Open and folder picker dialogs, and reading and writing files at any path |
| `src/history.zig` | When each drive was last scanned, and how that date is shown |
| `src/typography.zig` | Loads fonts, scales text, and cuts long names short |
| `src/layout.zig` | The math that sizes the drive buttons to fit the window |
| `src/export.zig` | Builds the JSON summary that **File > Export Folder...** saves |
| `src/advice.zig` | The rules behind **Analyze Drive**'s cleanup suggestions |
| `src/apps.zig` | Lists the installed apps (registry, dpkg or `/Applications`) and finds each one's folder in the scan |
| `src/largest.zig` | Finds the largest files in the scan, overall and by kind, for **Largest Files** |
| `src/search.zig` | Matches names against a search or `*`/`?` pattern and lists the matches, for **Find by Name** |
| `src/old_files.zig` | Lists the largest files not changed in 1, 2 or 5 years, for **Old Files** |
| `src/changes.zig` | Saves folder sizes after each whole-drive scan and compares them with the scan before, for **What Changed** |
| `src/duplicates.zig` | Finds files with the same contents in a folder, by size, then a hash of the first 64 KB, then a hash of the whole file (BLAKE3), for **Duplicate Finder** |
| `src/relocate.zig` | Moves a folder to another drive and leaves a directory junction in its place, keeps the list of moved folders, and moves them back (Windows) |
| `src/leftovers.zig` | Finds folders that match no installed app, for **Apps > Leftovers** |
| `src/icons.zig` | The button icons, drawn as lines and circles |
| `src/shell.zig` | Opens folders, shows files, and moves items to the Recycle Bin |
| `src/trash.zig` | Moves items to the Trash on Linux (the freedesktop.org layout) and macOS |
| `src/raylib.zig` | The app's own small link to raylib's C functions |
| `vendor/raylib/` | raylib 5.5 for Windows, ready to link |

[Back to Top](#tech-stack)

## Design Notes

**Why the app has its own raylib link.**
The popular `raylib-zig` package follows the newest Zig.
Its current build script fails on Zig 0.16.
So the app talks to raylib's C functions directly, through `src/raylib.zig`.
raylib's C functions rarely change, so this works on both Zig 0.16 and 0.17.
On Windows, it also means nothing has to be downloaded during the build.

**How the scan stays safe while you browse.**
The scan runs on its own thread.
Each change to the tree happens under a lock, and each folder's total is updated in the same step.
The views read a snapshot of names and sizes taken under the same lock.
So the totals you see always add up, even while the scan is still running.

**Why text stays sharp.**
raylib draws each font at one pixel size.
Stretching that to other sizes looks blurry.
So the app loads each font at every exact size it uses, and keeps those copies ready.

[Back to Top](#tech-stack)

---

[Back to README](../README.md)
