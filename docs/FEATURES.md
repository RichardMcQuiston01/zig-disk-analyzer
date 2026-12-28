# Features

[Back to README](../README.md)

| [Two Views](#two-views) | [Live Scanning](#live-scanning) | [Moving Around](#moving-around) | [Right-Click Menu](#right-click-menu) | [Deleting Items](#deleting-items) | [Cleanup Suggestions](#cleanup-suggestions) | [Installed Apps](#installed-apps) | [Moving Apps to Another Drive](#moving-apps-to-another-drive) | [Largest Files](#largest-files) | [File Types](#file-types) | [Old Files](#old-files) | [Find by Name](#find-by-name) | [What Changed](#what-changed) | [Duplicate Finder](#duplicate-finder) | [File Manager](#file-manager) | [Batch Rename](#batch-rename) | [Exporting for an AI Assistant](#exporting-for-an-ai-assistant) | [How Sizes Are Counted](#how-sizes-are-counted) | [Drives](#drives) |

## Two Views

The app shows the current folder in two ways at once.

**List view (left).**
Each row shows a name and a size, sorted from largest to smallest.
A thin bar under the name shows how much of the folder that item uses.
Folders have a blue folder icon, and files have a gray page icon.
Names that are too long end with `...`.

**Treemap view (right).**
Each item is a tile, and the tile's area matches its size.
Tiles are rectangles by default. Under **Visualization** in [Settings](./CONFIGURATION.md#visualization), you can draw them as circles or shaded spheres instead.
Folders get a color based on their name, so a folder keeps its color while the scan runs. The colors come from the **Tile colors** palette in [Settings](./CONFIGURATION.md#tile-colors), which you can change or add to in the [palette editor](./CONFIGURATION.md#palette-editor).
Files are gray.
With **Color tiles by: File type**, tiles are colored by the kind of file instead (video, images, documents, and so on), and a folder takes the color of whatever fills most of it. See [Color Tiles By](./CONFIGURATION.md#color-tiles-by).
Big tiles show the name and size.
Hover over any tile to see its name and size in a small box.

[Back to Top](#features)

## Live Scanning

The scan runs in the background, so the window stays quick to use.
Each file and folder shows up as soon as the scan finds it.
Folder sizes grow as their contents are counted.
The views refresh four times a second while the scan runs.

The line under the path at the top shows the progress:

- `Scanning...` with the number of items and the total size so far.
- `Done` with the final numbers when the scan finishes.

You can click into a folder before the scan is done and watch it fill in.

[Back to Top](#features)

## Moving Around

- Click a folder's row or tile to open it.
- Click **Up** to go back one level.
- Click any folder name in the path at the top to jump back to it.
- To hide small files, open **Edit > Settings...** and pick a size under **Hide files smaller than** on the **General** tab. Hidden files still count toward folder sizes.
- The buttons along the top show icons, and each one's name pops up when the mouse rests on it. To show names instead, or both, pick under **Button type** in Settings.
- Pick **File > Export Folder...** to save a summary of the open folder for an AI assistant. See [Exporting for an AI Assistant](#exporting-for-an-ai-assistant).
- Click **Rescan Folder**, or press F5, to scan only the open folder again. The rest of the drive keeps its sizes, so this is much faster than a full rescan.
- Click **Rescan Drive** to scan the whole drive again.
- Click **Change Drive** to go back to the drive list.

### Menu Bar

The menu bar along the top of the window holds what isn't needed all the time:

| Menu | Items |
|---|---|
| **File** | **Export Folder...** (while a folder is open), **Quit** |
| **Edit** | **Settings...** |
| **Tools** | **Analyze Drive**, **Largest Files**, **File Types**, **Old Files** and **Find by Name...** (after a scan), **What Changed** (after a second scan of a drive), **Installed Apps**, **Duplicate Finder**, **File Manager** |
| **Help** | **About DiskMosaic**: the version, and a **GitHub** link that opens this project's page in your browser |

Click a menu's name to open it, then move along the bar to open the others. Each menu's first letter is underlined, since Alt plus that letter opens it. An item that can't be used yet is grayed out and says why. Esc or a click elsewhere closes the menu.

#### Keyboard Shortcuts

| Keys | Does |
|---|---|
| Ctrl+Q | Quit |
| Ctrl+, | Open Settings |
| Ctrl+E | Export the open folder |
| Ctrl+F | Find by Name |
| F5 | Rescan the open folder |
| Up, Down, Page Up, Page Down, Home, End | Pick a row in the folder list (outside a menu) |
| Enter | Open the picked folder |
| Backspace | Go up one folder; the folder you left stays picked |
| Delete | Delete the picked item, after asking |
| Shift+F10 or the Menu key | Open the right-click menu for the picked item |
| Tab, Shift+Tab | Move between the buttons and choices on the screen or in the open window, in reading order. A ring shows the one in focus; anything that can't be used yet is skipped |
| Enter or Space | Press the button in focus, or pick the choice in focus. While a text box takes typing, Space types a space instead |
| Right, Left | On the drive list, also move between the drive and tool cards |
| Page Up, Page Down, Home, End | Scroll the list in an open window, such as Largest Files, so Tab can reach rows further down. In Cleanup Suggestions, they turn the pages. |
| Alt+F, Alt+E, Alt+T, Alt+H | Open the File, Edit, Tools or Help menu |
| Up, Down | Move between a menu's items |
| Left, Right | Move to the next menu |
| Enter | Run the picked menu item |
| Esc | Close the menu |

In any text box, such as Find by Name or the File Manager's filter:

| Keys | Does |
|---|---|
| Left, Right, Home, End | Move the caret |
| Shift with Left, Right, Home or End | Select text |
| Ctrl+A | Select all the text |
| Ctrl+C, Ctrl+X, Ctrl+V | Copy, cut or paste |
| Backspace, Delete | Remove the selected text, or one character |

Typing replaces the selected text.

The [File Manager](#file-manager) has its own keys: F2, F5, F6, F7, Space (folder sizes), Delete, Backspace, Ctrl+A, Ctrl+Z, and Tab, Left and Right to switch sides.

On macOS, use Cmd in place of Ctrl. A menu item shows its shortcut on the right. The shortcuts work on the main screen, not while a window such as Settings is open. The picked row is highlighted in the list and outlined in the treemap. Clicking a file also picks it. While a button has the focus ring, Enter presses it instead of opening the picked folder; a click or Esc (on the main screen) hides the ring.

The drive list also shows tools as cards under the drives, under **Tools**. Installed Apps, Duplicate Finder and File Manager are there from the start, since they need no scan. After a scan, Analyze Drive and Largest Files join them, and What Changed appears once there is an earlier scan to compare with.

[Back to Top](#features)

## Right-Click Menu

Right-click any row in the list or any tile in the treemap.
The menu shows the item's name at the top, then these choices:

| Choice | Shown for | What it does |
|---|---|---|
| **Open Folder** | Folders | Opens the folder in File Explorer. |
| **Open Containing Folder** | Files | Opens the file's folder in File Explorer, with the file selected. |
| **Copy Path** | Both | Copies the item's full path, such as `C:\Program Files\Windows Kits`, so you can paste it elsewhere. |
| **Move to Another Drive...** | Folders, on Windows | Moves the folder to another drive and leaves a link in its place. See [Moving Apps to Another Drive](#moving-apps-to-another-drive). |
| **Delete (to Recycle Bin)** | Both | Asks you to confirm, then moves the item to the Recycle Bin. On Linux and macOS it reads **Delete (to Trash)** and moves the item to the Trash. |

Delete works while a scan is still running. If the scan is inside the folder you delete, it stops there first, so Windows can move the folder. If you then cancel, or the folder can't be moved, that folder is scanned again once the scan finishes, so its size is right.
On other systems, such as BSD, Delete is grayed out.

To close the menu, press Esc or click anywhere else.

[Back to Top](#features)

## Deleting Items

Delete always asks first.
The confirm box shows the item's name, type, size, and full path.
Click **Move to Recycle Bin** to go ahead, or **Cancel** to stop.

After you confirm:

1. The app moves the item to the Recycle Bin in the background. Windows may show its own progress window.
2. If the item cannot go to the Recycle Bin, Windows asks before deleting it for good. For example, it may be too large, or the drive may not have a Recycle Bin.
3. When the item is gone, it leaves both views. Its size is taken off every folder above it, so you do not need to rescan.
4. A message at the bottom of the window says what happened.

Space is only freed when you empty the Recycle Bin.
The `$Recycle.Bin` folder in the views does not grow until you rescan.

### On Linux and macOS

The same steps move the item to the Trash instead, and the buttons say **Trash**.
Nothing is ever deleted for good: if the item can't be moved to the Trash, it stays where it was and the message says why.

- **Linux**: items go to the Trash your file manager uses. Items in your home folder's drive go to `~/.local/share/Trash`. Items on another drive go to a `.Trash-<your user id>` folder at the top of that drive. Either way, the file manager can put them back where they were.
- **macOS**: items go to the Trash in Finder, the same as dragging them there, so **Put Back** works.

If only part of a folder could be moved, the app says so and asks you to rescan.
This can happen when files are in use or protected by Windows.
The app does not guess the new sizes.

[Back to Top](#features)

## Cleanup Suggestions

Pick **Tools > Analyze Drive** after a scan finishes, or click **Analyze Drive** under **Tools** on the drive list.
DiskMosaic checks the whole scan against a list of folders it knows about, with no AI and nothing sent anywhere, and lists what it finds, largest first within each group:

| Label | Meaning | Examples |
|---|---|---|
| **Safe to clear** | Caches and temporary files. Programs download or rebuild them when needed. | The Recycle Bin; temporary files (yours and Windows'); Temporary Internet Files; browser caches (Chrome, Edge, Brave and Firefox, combined into one line); thumbnails; the DirectX shader cache; error reports and crash dumps; Windows Update downloads; `Windows.old`; npm, Yarn, pnpm, Bun, pip, uv, NuGet, Go and Gradle caches |
| **Review first** | May hold something you want. | Linux (WSL) disks, Docker's disk, old Node versions under nvm, `node_modules` folders (combined into one line), Downloads, and folders of 1 GB or more where no file has changed in two years |
| **Move to free space** | Keep these, but they can live on another drive. Windows only. | Adobe Creative Cloud apps in `C:\Program Files\Adobe` (2 GB or more); the page file, when the PC has another SSD |
| **Leave alone** | Windows needs these. They are listed so they aren't deleted by hand. | `Windows\Installer`, `Windows\WinSxS` |

Each suggestion shows its size, where it is, and what to do. The buttons on it show icons, text or both, following **Button type** in Settings; with icons only, rest the mouse on a button to see its name.

- **Open Disk Cleanup**, **Open Storage Settings** or **Empty Recycle Bin** starts the Windows tool that clears it. **Open Performance Options** opens the window where the page file's drive is set. Emptying the Recycle Bin asks you to confirm first. An **Open Disk Cleanup** button is also at the top of the list, since Disk Cleanup clears several of these at once.
- **Copy Command** copies the command that clears it, such as `npm cache clean --force`, to paste into a terminal.
- **Run in Terminal** (Windows) opens a Command Prompt in your user folder that shows the command, runs it, and stays open so you can read the output. Click **Rescan Drive** afterwards to update the sizes.
- **Open Folder** opens it in File Explorer.
- **Show in DiskMosaic** closes the list and opens that folder in the main view.

When the suggestions don't fit in the window, they are split into pages. Use the **Previous** and **Next** buttons next to **Close**, or Page Up, Page Down, Home and End.

**Adobe Creative Cloud apps.** Creative Cloud installs to `C:` unless told otherwise. In the Creative Cloud app, open **Preferences > Apps** and change **Installation location** to another drive. Apps already installed don't move: uninstall each one, choosing to keep its preferences, then install it again.
It is suggested when `C:\Program Files\Adobe` holds an `Adobe ...` app folder and is 2 GB or more.

**Page file on another SSD.** Windows keeps its page file (`pagefile.sys`, often several GB) on `C:`. When the PC has another fixed SSD, and a scan of a whole drive finds a page file of 1 GB or more, DiskMosaic suggests moving it there:
in **Performance Options**, open the **Advanced** tab and click **Change** under **Virtual memory**. Untick **Automatically manage**, pick the other SSD and choose **System managed size**, then pick `C:` and set a small custom size (1024 MB keeps room for crash reports). Click **Set**, then restart.
Drives that Windows can't confirm are SSDs, such as hard disks and USB drives, don't count.

The top of the list says how much is safe to clear in total.
Suggestions smaller than 100 MB are left out, except the Recycle Bin, temporary files, Temporary Internet Files and error reports, which show from 20 MB because Windows clears them in one click.
After cleaning up, click **Rescan Drive** to update the sizes.
DiskMosaic never deletes anything from this list itself.

[Back to Top](#features)

## Installed Apps

Pick **Tools > Installed Apps**, or click **Installed Apps** under **Tools** on the drive list, to see the installed apps, largest first. You don't need to scan first: without a scan, sizes are what the installers report. After a scan, each app's folder is measured instead.

- **Windows**: the list is the one in **Settings > Apps > Installed apps**, read from the registry. System components and updates are left out.
- **Linux**: the list is the installed packages from dpkg (Debian, Ubuntu and similar), titled **Installed Packages**.
- **macOS**: the list is the `.app` folders in `/Applications`, when the scan includes it. Scan the startup disk first.

Each row shows the app's name, version, publisher and folder, and its size with where the size came from:

| Tag | Meaning |
|---|---|
| **measured** | The app's folder was in the scan, so the size is what is on the disk now |
| **reported** | The installer's own figure, which can be missing or out of date |
| **no size given** | The folder wasn't scanned and the installer gave no size |

The bar under each row shows its size next to the largest app.

- **Show** closes the list and opens the app's folder in the main view.
- **Open Folder** opens the folder in File Explorer.
- **Move** (Windows) moves the app's folder to another drive; see [Moving Apps to Another Drive](#moving-apps-to-another-drive).
  For an app that was moved, it reads **Move Back**; see [Moving a Folder Back](#moving-a-folder-back).
- **Uninstall Apps** (Windows) opens **Installed apps** in Settings. Uninstall an app there instead of deleting its folder; deleting the folder leaves the app listed and can leave other files behind.

### Possible Leftovers

Uninstallers often leave folders behind. After a scan, click **Leftovers** at the top of the **Installed Apps** list to see folders that match no installed app.

DiskMosaic looks one level down in the folders where apps keep their files:

| System | Folders checked |
|---|---|
| Windows | `Program Files`, `Program Files (x86)`, `ProgramData`, and each user's `AppData\Local`, `AppData\Local\Programs`, `AppData\Roaming` and `AppData\LocalLow` |
| Linux | `/opt` |
| macOS | `/Library/Application Support` and each user's `Library/Application Support` |

A folder is listed when no installed app's name, publisher or install folder matches it, comparing letters and digits only (so `Battle.net` matches `battlenet`).
On Windows, Microsoft Store apps (such as Claude or WSL) count as installed too, though the **Installed** list doesn't show them.
Names are also compared without an `-updater` ending (so `lm-studio-updater` matches LM Studio), and by each part of a reverse-DNS name (so `com.adobe.dunamis` matches Adobe).
These are left out:

- Folders smaller than 1 MB
- Folders with a file changed in the last 14 days, since something still uses them
- Folders Windows or macOS uses, or that many apps share, such as `Microsoft`, `Windows`, `WSL`, `Common Files`, `Packages` and `Temp`
- Package manager and developer tool caches, such as `npm`, `pip`, `uv`, `ms-playwright` and `electron`, which have no uninstaller

Each row shows the folder's path, size, and when a file in it last changed. A folder no app has touched in a long time is more likely a leftover.
Every row is marked **Review first**: this is a guess from the names, and portable apps or apps installed some other way look the same.

- **Show** opens the folder in the main view.
- **Open Folder** opens it in File Explorer, to see what is in it.
- **Delete** moves it to the Recycle Bin (or Trash), after the usual confirmation.

The scan must include these folders, so scan the whole drive (for example `C:\`), not one folder.
If the installed apps can't be read, nothing is listed, since nothing can be told apart.

[Back to Top](#features)

## Moving Apps to Another Drive

On Windows, a folder you rarely use, such as a game or a large app, can move to another drive to free space, and keep working from its old path.
Right-click the folder and pick **Move to Another Drive...**, or click **Move** on an app in the **Installed Apps** list.

The dialog lists your drives with their free space. Pick one; the folder goes to `<drive>\Moved Apps\<folder name>` there.
A drive can't be picked if it's the same drive, removable or a network drive, not NTFS (or ReFS), or doesn't have room for the folder plus 1 GB.

DiskMosaic then:

1. Renames the folder to `<name>.dm-moving`. If an app has the folder open, or Windows needs administrator rights, this fails before anything is copied, and nothing changes.
2. Copies it to the other drive, showing progress. **Cancel** stops the copy.
3. Checks the copy has the same number of files and bytes as the original.
4. Leaves a link (a *directory junction*) at the old path that points to the copy, so apps, shortcuts and Windows still find it there.
5. Deletes the original, freeing its space.

If the copy fails or is cancelled, the check finds a difference, or the link can't be made, the copy is deleted and the folder is renamed back, so nothing changes.
If even that rename fails, the message gives the folder's name so you can rename it back yourself.

Before moving:

- **Close the app or game** first.
- **Run DiskMosaic as administrator** to move folders in `Program Files`, since Windows protects them. Right-click DiskMosaic and pick **Run as administrator**. The Microsoft Store version can't run as administrator, so use the free zip version for these.
- **Keep the other drive connected.** The app won't start while its drive is missing.
- For Steam games, Steam's own **Move install folder** (in a game's **Properties > Installed Files**) keeps Steam's records right, and is better.
- Microsoft Store apps move in **Settings > Apps > Installed apps** instead.

These can't be moved: whole drives, `Windows`, `WindowsApps`, `Program Files`, `Program Files (x86)`, `ProgramData` and `Users` themselves (folders inside them can), user profiles, and folders with a link inside them.

After a move, the old path shows as an empty item until you rescan, since DiskMosaic doesn't follow links. The files are counted on the other drive.
Each move is noted in `<drive>\Moved Apps\moved-from.txt`, so DiskMosaic can move the folder back later.

### Moving a Folder Back

Open **Tools > Installed Apps**, then click **Moved** at the top, to list the folders moved with DiskMosaic, on every drive. Each row shows where the folder was and where it is now:

- **link in place**: the link at the old path leads to it.
- **the link is gone**: nothing is at the old path. It can still move back.
- **something else is at the old path**: a folder that isn't the link is there now. Move or rename it first.
- **the folder is gone**: it is no longer in `Moved Apps`.

Click **Move Back** on a row, or on the app in the **Installed** list (it replaces **Move** for moved apps), then **Move Back** in the dialog. DiskMosaic then:

1. Counts the folder and checks the old path's drive has room for it plus 1 GB.
2. Renames the folder to `<name>.dm-moving`, so it fails at once if an app has it open.
3. Copies it to `<old path>.dm-returning`, showing progress. **Cancel** stops the copy.
4. Checks the copy has the same number of files and bytes.
5. Deletes the link and renames the copy into its place.
6. Deletes the folder on the other drive, and its line in `moved-from.txt`. When nothing is left there, `Moved Apps` goes too.

As with a move, any failure deletes the copy and puts everything back as it was. Rescan to see the folder at its old path.
Folders moved before DiskMosaic kept this list aren't shown. To move one back yourself, delete the link at the old path (deleting a link doesn't delete the files it points to), then move the folder there in File Explorer.

[Back to Top](#features)

## Largest Files

Pick **Tools > Largest Files** after a scan finishes, or click **Largest Files** under **Tools** on the drive list, to see the 500 largest files in the whole scan, largest first, however deep they are.

The buttons along the top show only one kind of file: **Video**, **Images**, **Audio**, **Documents**, **Archives**, **Disk images**, **Programs**, **Code** or **Other**. The kind comes from the file's extension, the same as **Color tiles by > File type**. The line under them gives how many files of that kind there are and their total size.

Each row shows the file's name, its folder, when it last changed, its size and its kind. The bar under each row shows its size next to the largest file in the list.

- **Show** closes the list and opens the file's folder in the main view.
- **Show in Folder** opens its folder in File Explorer with the file selected.
- **Delete** moves it to the Recycle Bin (or Trash), after the usual confirmation.

[Back to Top](#features)

## File Types

Pick **Tools > File Types** after a scan finishes to see how much of the drive each kind of file takes: **Video**, **Images**, **Audio**, **Documents**, **Archives**, **Disk images**, **Programs**, **Code** and **Other**.

Each kind has a row with its color (the same as **Color tiles by > File type**), how many files it has, a bar, its total size and its share of the drive. The kind that takes the most space is at the top.

Click a kind to open [Largest Files](#largest-files) with that kind already picked.

[Back to Top](#features)

## Old Files

Pick **Tools > Old Files** after a scan finishes to see the largest files that haven't changed in a long time. Forgotten installers, old videos and disk images often turn up here.

The buttons along the top pick how old: **1 year or more**, **2 years or more** (the default) or **5 years or more**. The line under them gives how many files that old there are and their total size. The 500 largest are listed.

- A file's age is the time since it was last changed, as File Explorer shows under *Date modified*. Old doesn't mean unused, so check before deleting.
- Files dated before 1981 are left out. Files unpacked from zip files, such as Python packages, often carry the zip format's earliest date, January 1980, which says nothing about their real age.

The rows and their **Show**, **Show in Folder** and **Delete** buttons work as in [Largest Files](#largest-files).

[Back to Top](#features)

## Find by Name

Pick **Tools > Find by Name...** or press Ctrl+F after a scan finishes to search the whole drive for files and folders by name. The list updates as you type and shows the largest matches first, up to 500.

| Type | Finds |
|---|---|
| `backup` | Every name with "backup" in it, such as `old-backup.zip` |
| `node_modules` | Every `node_modules` folder |
| `*.iso` | Names ending in `.iso` |
| `IMG_????.jpg` | `IMG_` and four characters, then `.jpg` |

- `*` stands for any characters and `?` for exactly one. With either one, the pattern must match the whole name; without them, any part.
- Case is ignored.
- When a folder matches, the search doesn't look inside it, because its size already counts everything in it. So `node_modules` lists the outer folders, not each one nested in them.
- The line under the box gives how many matches there are and their total size.

The rows and their **Show**, **Show in Folder** and **Delete** buttons work as in [Largest Files](#largest-files). **Show** also picks the file in the list and outlines its tile. Find remembers what you last searched for.

[Back to Top](#features)

## What Changed

Every time a scan of a whole drive finishes, DiskMosaic saves the size of each folder of 1 MB or more. The next scan of that drive is compared with it, to answer "why is my drive full again?".

When the second scan finishes, a note says how much the drive grew or shrank. Pick **Tools > What Changed**, or click **What Changed** under **Tools** on the drive list, to see where:

- The top line gives the drive's size at both scans and when the earlier one was.
- **All**, **Grew** and **Shrank** filter the list.
- Each row is a folder that grew or shrank by 50 MB or more, biggest change first, with its size then and now. **New** means it was under 1 MB or didn't exist before. **Gone or under 1 MB** means it was deleted or emptied.
- A folder is listed where the change happened, not every folder above it. If `Videos` grew by 5 GB, you see `C:\Users\you\Videos`, not also `C:\Users\you` and `C:\Users`. When a change is spread over many small folders, their parent is listed.
- **Show** opens the folder in the main view, and **Open Folder** opens it in File Explorer.

Each scan is compared with the one just before it, so scan a drive again after a week or a month to see what built up. A Rescan Folder doesn't count; only a scan of the whole drive does.

The sizes are saved in a `snapshots` folder next to the app (in `%LOCALAPPDATA%\DiskMosaic` for the Microsoft Store version), one small text file per drive. Deleting it only means the next scan has nothing to compare with.

[Back to Top](#features)

## Duplicate Finder

Pick **Tools > Duplicate Finder**, or click **Duplicate Finder** under **Tools** on the drive list, to find files with the same contents. Photos and videos copied twice, or downloaded twice, are the usual cause. You don't need to scan a drive first.

Choose where to look:

- **Pictures**, **Videos** and **Downloads**: your own folders, when they exist. On a Mac the videos folder is **Movies**.
- **The folder open in DiskMosaic**, after a scan.
- **Another folder**: **Choose Folder...** opens a folder picker. This is on Windows only.

DiskMosaic compares files of 64 KB or more by their contents, not their names. It lists the files, sets aside any whose size is unique, reads the first 64 KB of the rest, and reads in full only the files whose start matches another file's. Files with the same contents but different names are found. Files with the same name but different contents are not. Reading is the slow part, so the progress bar counts the bytes it may have to read. **Cancel** stops the search.

Each set shows the file's name, how many copies there are, the size of one copy, and how much keeping just one would free. The sets with the most to free come first. Inside a set, the copy that changed longest ago is listed first and marked **oldest**: usually the original.

- **Show in Folder** opens the copy's folder in File Explorer with the file selected.
- **Delete** asks once more in the row, then moves the copy to the Recycle Bin (or Trash). When only one copy is left, the set leaves the list.

The kind buttons along the top work as in **Largest Files**. Nothing is deleted unless you click **Delete** twice, and deleted copies can be restored from the Recycle Bin. Rescan the drive afterwards to update the sizes in the main view.

[Back to Top](#features)

## File Manager

Pick **Tools > File Manager**, or click **File Manager** under **Tools** on the drive list, to browse two folders side by side and copy or move files between them. You don't need to scan a drive first. Each side opens on the folder it was on last time. If you open it while viewing a scan, the left side opens on the folder you were viewing instead. The first time, or if the last folder is gone (say, an unplugged drive), the left side opens on your first drive and the right side on your second.

Each side has:

- **Drive buttons** along the top. The drive you're on is highlighted.
- **The folder's path**, with a **Filter** box, a **Clear** button, a **Subfolders** button and an **Up** button.
- **The list**: name, size and date changed, folders first. A file's size is shown. A folder's size shows once you [measure it](#folder-sizes). Click a column heading (or Tab to it and press Enter) to sort by it; click again to reverse the order. Size and date start with the largest and newest first. An arrow marks the column in use. Folders stay at the top in every order, and each side keeps its own order as you move between folders. The app remembers each side's order for next time.
- **A status line**: how many items there are (or how many match the filter), or how many are selected and how much space they take. While a folder is being measured, it shows the folder's name and the bytes found so far. While [searching subfolders](#searching-subfolders), it shows how many matches and folders it has found.

**Filtering.** Click the **Filter** box, or press Ctrl+F (Cmd+F on macOS) for the outlined side, and type. The list narrows to the names that match as you type. Part of a name matches anywhere, ignoring case: `report` finds `Old Report.pdf`. Use `*` for any characters and `?` for one, as in Find by Name, so `*.iso` finds ISO files. Press Enter or Down to go to the list with its first item selected, or Esc to clear the filter. **Clear** clears it too. Items the filter hides are unselected, so Copy, Move and Delete only act on what you can see. The filter clears when you go to another folder.

<a id="searching-subfolders"></a>**Searching subfolders.** Turn on **Subfolders** (the folder tree button by the Filter box) and the filter looks through the folder on show and every folder under it, straight from the disk. You don't need to scan first. The box then reads **Search subfolders**, and the search starts a moment after you stop typing. Matches show as they're found: each one's name, with the folder it is in, dimmed, after it. The status line counts the matches and the folders searched. **Stop** ends a long search and keeps what it found. A search stops at 5,000 matches; type more of the name to narrow it. Links and junctions are listed but not searched inside.

You can open, copy, move, delete, rename and measure the matches like any other items. Opening a folder goes into it and ends the search. Rename works on one match at a time, in the folder it is in; Batch Rename and New Folder wait until you turn **Subfolders** off. Clearing the filter, turning **Subfolders** off, or going to another folder brings back the folder's own list. After a copy, move, delete or rename, the search runs again.

The side you last clicked or tabbed to is outlined, and the buttons along the top act on it:

| Button | Keys | Does |
|---|---|---|
| **Copy** | F5 | Copies the selected items to the folder open on the other side. |
| **Move** | F6 | Moves the selected items to the other side. |
| **Delete** | Delete | Moves the selected items to the Recycle Bin (or Trash), after asking. |
| **Rename** | F2 | Renames the selected item. With several selected, opens [Batch Rename](#batch-rename). |
| **New Folder** | F7 | Makes a folder here and selects it. |
| **Folder Sizes** | Space | Measures the selected folders, or every folder here if none is selected. While it runs, the button turns into **Stop Sizes**. |
| **Refresh** | | Reads both folders again. |
| **Close** | | Goes back to the screen you came from. |

Selecting works as in File Explorer: click an item, Ctrl+click to add or remove one, Shift+click (or Shift with the arrow keys) to select a range, and Ctrl+A to select everything. Double-click or Enter opens a folder, or opens a file in its usual app. Backspace goes up a folder. Tab switches between the two sides, and Left and Right pick the left or right side. Shift+Tab goes back through the buttons.

**Drag and drop.** Drag selected items onto the other side to move them into its folder, or onto a folder (on either side) to move them into it. Hold Ctrl (Cmd on macOS) as you let go to copy instead. A label by the mouse says what will happen, and the place they'll go is outlined. Press Esc, or let go anywhere else, to cancel. Drag and drop asks about names already taken, just like **Copy** and **Move**.

**Right-click menu.** Right-click an item, or press Shift+F10 or the Menu key, for:

- **Open**, and for a folder **Open on the Other Side**.
- **Show in File Explorer** (**Show in Folder** on Linux and macOS): opens the item's folder with it selected.
- **Copy to Other Side** and **Move to Other Side**.
- **Copy Path**: the full path, or one per line for several items.
- **Calculate Size**: measures the selected folders.
- **Rename** (**Batch Rename** for several items) and **Delete**.

A right-click on an item that isn't selected selects just that item first. A right-click on empty space offers **New Folder**, **Refresh**, **Calculate Folder Sizes**, **Copy Path** for the folder, **Open in File Explorer**, and **Undo Rename**. Up, Down and Enter work in the menu; Esc closes it.

<a id="folder-sizes"></a>**Folder sizes.** A folder's size is the total of everything inside it, so the app has to look through the folder to find it. Select one or more folders and press Space (or click **Folder Sizes**, or right-click and pick **Calculate Size**). With nothing selected, **Folder Sizes** measures every folder in the list. Folders are measured one at a time. A folder waiting its turn shows `...` in the Size column, and the one being measured shows the bytes found so far. Click **Stop Sizes** to stop. Once measured, folders sort by size along with the rest, still above the files. Sizes are counted [the same way as a scan](#how-sizes-are-counted). The app forgets them when you click **Refresh**, and after a copy, move, delete or rename, since those can change them; measure again to update.

**Copying and moving.** A progress bar shows the bytes and files done, and **Cancel** stops it. A move within the same drive is instant. A move to another drive copies each item, then deletes the original once the copy is complete. When an item with the same name is already there, you choose:

- **Replace**: overwrite it. For folders, the contents are merged and same-named files are replaced.
- **Keep both**: copy it under a new name, such as `report (2).pdf`.
- **Skip**: leave it out.

Tick **Do the same for the other N** to answer once for the rest. On Windows, links (junctions and symbolic links) are not copied or followed. On Linux and macOS, a link is copied as a link that points to the same place; what it points to is not copied. A copied file keeps its permissions and its date changed. When something can't be copied, the rest still goes, and the summary says what was left behind.

Everything in the File Manager works on Windows, Linux and macOS.

### Batch Rename

Select several items and press F2 (or click **Rename**, or right-click and pick **Batch Rename**) to rename them all at once, much like PowerRename in PowerToys. Nothing changes until you click **Rename**, and the list below shows every name and what it will become as you type.

- **Search for**: the text to find. It matches anywhere in the name, ignoring case unless **Match case** is ticked. Leave it empty to give every item a whole new name from **Replace with**, such as `photo_${start=1;padding=3}.jpg`, or to only change the case.
- **Replace with**: what goes in its place. Leave it empty to remove the text.
- **Regular expression**: read the search as a regular expression, such as `IMG_(\d+)`. Like plain text, it can match part of a name, and only that part is replaced. Start it with `^` and end it with `$` to match the whole name. It works like JavaScript's: `.`, `[a-z]`, `\d`, `\w`, `\s`, `^`, `$`, `\b`, `*`, `+`, `?`, `{2,4}`, `|`, `( )`, `(?: )` and lookahead `(?= )` and `(?! )`.
- **Every match**: replace each match in the name. Untick it to replace only the first.
- **Apply to**: the whole name, the name without its extension, or only the extension.
- **Text**: change the case afterwards: lowercase, UPPERCASE, Sentence case or Each Word.
- **Only changes**: hide the items whose names stay the same.

The replacement can hold:

| Write | Get |
|---|---|
| `$1` to `$9` | The text a regular expression's `( )` group matched. `$0` is the whole match. |
| `${}` | A counter: 0, 1, 2, ... for each item the search matches, in list order |
| `${start=1;increment=2;padding=3}` | A counter with its own start, step and zero padding: 001, 003, 005, ... Any of the three can be left out. |
| `$YYYY` `$YY` `$MMMM` `$MMM` `$MM` `$M` `$DD` `$D` `$DDDD` `$DDD` | When the item was last changed: year (`2026`, `26`), month (`December`, `Dec`, `12`, `12`), day (`05`, `5`) and weekday (`Saturday`, `Sat`) |
| `$hh` `$h` `$mm` `$m` `$ss` `$s` | The hour (24-hour), minute and second it was last changed |
| `$$` | A `$` sign |

For example, search for `IMG_(\d+)` with **Regular expression** ticked, and replace with `Trip ${start=1;padding=2} ($YYYY-$MM-$DD)`, to turn `IMG_2041.jpg` into `Trip 01 (2026-12-15).jpg`.

A new name shows in red when it can't be used: it has a character such as `/` or `:`, two items would get the same name, or something else in the folder already has it. Point at it to see why. Those items are left as they are, and the rest are renamed. Swapping two names works.

**Undo.** Press Ctrl+Z (Cmd+Z on macOS), or right-click empty space and pick **Undo Rename**, to put back the names from the last rename or batch rename. Only the last one can be undone.

[Back to Top](#features)

## Exporting for an AI Assistant

A scan can hold millions of files, which is too much to paste into a chat.
**File > Export Folder...** saves a short summary of the open folder that an AI assistant can read and give cleanup advice on.

1. Open the folder you want advice on, for example `C:\Users`.
2. Wait for the scan to finish, then pick **File > Export Folder...**.
3. The app saves `diskmosaic-export-<folder>-<date>.json` next to the app (in Downloads for the Microsoft Store version) and shows it in File Explorer.
4. Attach or paste the file into an AI assistant and ask what is safe to remove or move.

The file contains:

- Every folder of 100 MB or more, nested, with its size and its file and folder counts.
- The files of 10 MB or more in each of those folders, up to 15 per folder, with their modified dates.
- The newest modified date of any file inside each folder. An old date suggests the folder is no longer used.
- The five file types that take the most space in each folder, such as `.log` or `.iso`.
- Totals for everything smaller, so the numbers still add up.

The file holds folder and file names. Check it before sharing if a name could be private.

Refresh the folder before exporting if you changed files since the scan.

[Back to Top](#features)

## How Sizes Are Counted

- A file's size is its real length in bytes. A folder's size is the total of everything inside it. The File Manager's [folder sizes](#folder-sizes) are counted the same way.
- Shortcuts to other folders, called links or junctions, are not followed. This stops loops and double counting. For example, `Documents and Settings` on drive C shows as `0 B`.
- Folders you do not have permission to open count as empty.
- Windows keeps some system files locked, like `pagefile.sys`, `hiberfil.sys`, and `swapfile.sys`. The app still finds their real size, because these files are often the largest on the drive.

[Back to Top](#features)

## Drives

- On Windows, the app lists every drive letter from `A:\` to `Z:\` that it can open.
- On Linux, it lists `/` plus any folders under `/media` and `/mnt`.
- On macOS, it also lists the folders under `/Volumes`.
- A banner along the bottom links to the DiskMosaic page on Ko-fi, where you can support the app. It is taller for the first few seconds after the app starts, then shrinks. The Microsoft Store version doesn't show it.
- The drive buttons grow when there are only a few drives and shrink when there are many, so they fit the window.
- Each drive button shows a **Scan** icon on the right (or the word **Scan**, following **Button type** in Settings). Clicking anywhere on the button starts the scan.
- Under the drive letter, **Last scanned** says when that drive was last scanned all the way through: **Today, 3:05 PM**, **Yesterday, 9:12 AM**, a date such as **Dec 4, 2026**, or **Never**. A cancelled scan and **Rescan Folder** don't change it. On Windows the time is local time; on Linux and macOS it is UTC.

[Back to Top](#features)

---

[Back to README](../README.md)
