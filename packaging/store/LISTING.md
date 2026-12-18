# Microsoft Store Listing (draft)

Paste these into Partner Center under **Store listings > English (United States)**.
Character counts follow the Store limits.

## Product name

DiskMosaic Disk Analyzer

This is the name reserved in Partner Center, and the package's `DisplayName` in `packaging/msix/AppxManifest.xml`. Plain "DiskMosaic" was taken. The app itself, and its Start menu entry, are still called DiskMosaic.

## Short description

(Up to 1,000 characters. Shown at the top of the listing on some devices.)

> See what fills your drive at a glance. DiskMosaic scans a drive in seconds and draws every folder as a tile sized by how much space it uses, then helps you clear the clutter safely.

## Description

(Up to 10,000 characters.)

> Where did all your disk space go? DiskMosaic shows you.
>
> Pick a drive and DiskMosaic scans it in the background while you watch. Every folder becomes a tile, and the bigger the tile, the more space it takes. A sorted list sits beside the map, so the biggest folders are always at the top. Click a tile to go inside, and keep going until you find what is filling your drive.
>
> FIND WHAT'S TAKING SPACE
> - Treemap and list views side by side, updated live as the scan runs.
> - Largest Files lists the biggest files on the drive, filtered by kind: video, images, archives, disk images and more.
> - File Types shows how much space each kind of file uses.
> - Old Files finds files you haven't touched in years.
> - What Changed compares two scans and shows which folders grew.
> - Duplicate Finder finds files with the same contents, such as photos copied twice.
>
> CLEAN UP WITH CONFIDENCE
> - Analyze Drive checks the scan for caches, temporary files, old Windows updates, browser caches and other space you can get back, and labels each one "Safe to clear" or "Review first".
> - Installed Apps lists your apps largest first and points out folders left behind by apps you removed.
> - Move a large game or app to another drive, and it keeps working from its old path.
> - Deleted items go to the Recycle Bin, so nothing is lost by mistake.
>
> A BUILT-IN FILE MANAGER
> - Two side-by-side panes with Copy, Move, Delete, Rename and New Folder.
> - Drag and drop between the panes, with Replace, Keep both or Skip when a name is taken.
> - Folder sizes right in the list.
> - Filter as you type, and sort by name, size or date.
> - Batch Rename with find and replace, regular expressions, counters, dates and Undo.
>
> PRIVATE BY DESIGN
> DiskMosaic runs entirely on your PC. It has no account, no ads and no tracking, and it never sends your files or file names anywhere.
>
> FAST AND LIGHT
> DiskMosaic is a small native app. It starts instantly and stays responsive, even on drives with millions of files.

## What's new in this version

(Up to 1,500 characters.)

> - Folder sizes in the File Manager: select folders and press Space, or click Folder Sizes to measure every folder in the list.
> - Measured folders sort by size and count toward the selection total.
> - Stop Sizes stops measuring at any time.

## Product features

(Up to 20 items, 200 characters each.)

1. Treemap and list views of any drive, side by side
2. Live scanning: watch the map fill in as the scan runs
3. Analyze Drive finds caches, temp files and other space you can safely clear
4. Largest Files, filtered by video, images, archives, disk images and more
5. File Types shows how much space each kind of file uses
6. Old Files finds files you haven't changed in years
7. Duplicate Finder finds files with the same contents
8. What Changed shows which folders grew since your last scan
9. Installed Apps, largest first, with leftovers from removed apps
10. Move large apps and games to another drive and keep them working
11. Two-pane File Manager with copy, move, drag and drop
12. Folder sizes right in the File Manager
13. Batch Rename with regular expressions, counters, dates and Undo
14. Deletes go to the Recycle Bin
15. Circles or shaded spheres instead of rectangles, with editable color palettes
16. Full keyboard navigation
17. No account, no ads, no tracking; nothing leaves your PC

## Search terms

(Up to 7 terms, 30 characters each, 21 words in total.)

1. disk space
2. disk usage analyzer
3. treemap
4. storage cleanup
5. large files
6. duplicate finder
7. file manager

## Screenshots

All 1920 x 1080 PNG, in `packaging/store/screenshots/`. Each caption is up to 200 characters.

| File | Caption |
|---|---|
| `01-treemap.png` | See every folder as a tile sized by the space it uses, with a sorted list beside it. |
| `02-cleanup-suggestions.png` | Analyze Drive finds caches, temp files and old folders, and says which are safe to clear. |
| `03-largest-files.png` | Find the biggest files on the drive, filtered by kind. |
| `04-file-types.png` | See how much space video, games, archives and other kinds of files use. |
| `05-file-manager.png` | A two-pane File Manager with folder sizes, copy, move and batch rename. |

## Logos and box art

In `packaging/store/logos/`, made from `assets/diskmosaic.png`. All are optional in Partner Center, but box art is what the Store shows on its own pages and in search.

| File | Partner Center field |
|---|---|
| `box-art-2160x2160.png` | 1:1 Box art (2160 x 2160). Use `box-art-1080x1080.png` if the larger one is refused |
| `poster-art-1440x2160.png` | 2:3 Poster art (1440 x 2160) |
| `store-logo-300x300.png` | Store logo (300 x 300), transparent corners |

`packaging/msix/Assets/StoreLogo.png` (50 x 50) is the logo inside the package, not one of these.

## Other fields

| Field | Value |
|---|---|
| Category | Utilities + tools |
| Subcategory | File managers (if offered), else none |
| Privacy policy URL | https://github.com/RichardMcQuiston01/zig-disk-analyzer/blob/main/PRIVACY.md |
| Website | https://github.com/RichardMcQuiston01/zig-disk-analyzer |
| Support contact | https://github.com/RichardMcQuiston01/zig-disk-analyzer/issues |
| Copyright and trademark info | © 2026 McQ For You Design |
| Age rating questionnaire | No user interaction, no shared location, no purchases. Expect a rating of 3+ / Everyone. |
| System requirements | Windows 10 version 1809 or later, x64 |
| Store page | https://apps.microsoft.com/detail/9NZ4DB9760R0 (Store ID 9NZ4DB9760R0) |
| Pricing | $2.99 (US), with Partner Center setting other markets to matching prices. No free trial. The zip and winget stay free. |
| Capabilities to explain | `runFullTrust`: "DiskMosaic is a desktop app. It reads drives to measure folder sizes, and moves files the user picks to the Recycle Bin or to another drive." `allowElevation`: "Moving an app's folder out of Program Files, which the user starts, needs administrator rights." |
