# Getting Started

[Back to README](./README.md)

| [Requirements](#requirements) | [Build Script](#build-script) | [Windows](#windows) | [Linux](#linux) | [macOS](#macos) | [Build Options](#build-options) | [Using the App](#using-the-app) | [Running the Tests](#running-the-tests) |

## Requirements

On Windows you can skip building: download the app from the [Releases page](https://github.com/RichardMcQuiston01/zig-disk-analyzer/releases). See [Download](./README.md#download).

- Zig 0.16.0 or 0.17.0. Both are tested. Check your version with `zig version`.
- Older versions of Zig will not work. The code uses the newer file system interface added in 0.16.
- raylib 5.5. How you get it depends on your system. See the steps below.

[Back to Top](#getting-started)

## Build Script

Two scripts build the app for you. They check your Zig version, ask a few questions, run `zig build`, and then offer to start the app.

| System | Run |
|---|---|
| Linux, macOS, or Git Bash on Windows | `./build.sh` |
| Windows (PowerShell) | `powershell -ExecutionPolicy Bypass -File .\build.ps1` |
| PowerShell 7 on any system | `pwsh ./build.ps1` |

### If Zig Is Missing

If `zig` isn't installed, or isn't version 0.16 or 0.17, `build.sh` offers three choices on Linux and macOS:

| Choice | What it does |
|---|---|
| 1. Download from ziglang.org (default) | Reads the official list at `https://ziglang.org/download/index.json`, downloads the newest 0.17 (or 0.16) for your system, checks its SHA-256 checksum, unpacks it into `~/.local/share/zig`, and links it as `~/.local/bin/zig`. No admin rights needed. If `~/.local/bin` isn't on your PATH, the script says how to add it. Needs `curl` or `wget`, `tar`, `xz`, and `python3` or `jq`. |
| 2. Install with your package manager | Offered when it finds `brew`, `pacman`, `dnf`, `zypper`, `apk`, or `snap`, and asks for your password through `sudo`. Some systems package an older Zig, so the script checks the version afterward. `apt` isn't offered because Debian and Ubuntu don't package Zig 0.16. |
| 3. Show the steps | Prints how to install Zig yourself and stops. |

With `-y`, or on Windows, the script prints the steps and stops instead of asking. On Windows, run `winget install -e --id zig.zig`.

Set `ZIG_INDEX_URL` to use a mirror of the download list.

### Questions

They detect your system and ask:

| Question | Default | Notes |
|---|---|---|
| Build for this computer, or for Windows | This computer | Asked on Linux and macOS only. Building for Windows uses the raylib copy in `vendor/raylib`, so it works from any system. |
| Release build | Yes | No makes a debug build, which on Windows also opens a console window for error messages. |
| raylib folder | Blank | Optional. Leave it blank to use `vendor/raylib` on Windows, Homebrew's raylib on macOS, or a raylib found with `pkg-config` on Linux. On 64-bit Intel/AMD Linux with no raylib found, the script offers to download raylib 5.5 from GitHub into `~/.local/share/raylib` (checksum verified) and reuses it on later runs. Otherwise give the folder that holds raylib's `lib` and `include` folders, as in step 2 of [Linux](#linux). |
| Run the tests first | No | Runs `zig build test` before the build. |

On Linux, the script also checks for the OpenGL and X11 development files that linking needs. If they're missing, it offers to install them with your package manager (for example `sudo apt-get install -y libgl-dev libx11-dev` on Ubuntu).

On WSL, when the project is on a Windows drive (`/mnt/c`, `/mnt/d`, ...), the script keeps Zig's cache in `~/.cache/diskmosaic-zig`. Zig can't rename folders on Windows drives from WSL, so builds there would otherwise fail with `AccessDenied`. Building by hand, set `ZIG_LOCAL_CACHE_DIR` the same way.

Press Enter to take a default.
Once the build finishes, answer **Y** to start the app. It opens in its own process, so closing the terminal leaves it running.

To take every default without questions, run `./build.sh -y` or `.\build.ps1 -Yes`. This builds but doesn't start the app.

To see a script's options, run `./build.sh --help` (or `-h`), or `Get-Help .\build.ps1 -Detailed` in PowerShell.

[Back to Top](#getting-started)

## Windows

The repo comes with a copy of raylib 5.5 in `vendor/raylib`.
It is the official MinGW-w64 build, and it is linked into the app.
You do not need to download anything else.

1. Clone the repo:

   ```sh
   git clone https://github.com/RichardMcQuiston01/zig-disk-analyzer.git
   cd zig-disk-analyzer
   ```

2. Build and start the app:

   ```sh
   zig build run -Doptimize=ReleaseFast
   ```

The app is saved as `zig-out\bin\diskmosaic.exe`.
It is one file. You can copy it anywhere and run it.

On Windows, the build uses the `x86_64-windows-gnu` target by default.
That target matches the raylib copy in the repo, so you do not need to pass `-Dtarget`.

[Back to Top](#getting-started)

## Linux

These steps were tested on Ubuntu 24.04.
Ubuntu does not have a raylib package, so you use the official raylib release instead.

1. Install the development packages for OpenGL (graphics) and X11 (the X Window System, which draws windows on Linux):

   ```sh
   sudo apt install libgl-dev libx11-dev
   ```

2. Download `raylib-5.5_linux_amd64.tar.gz` from the [raylib 5.5 release page](https://github.com/raysan5/raylib/releases/tag/5.5), then unpack it:

   ```sh
   tar xzf raylib-5.5_linux_amd64.tar.gz
   ```

3. Build the app. Point `-Draylib_path` at the folder you just unpacked:

   ```sh
   zig build -Doptimize=ReleaseFast -Draylib_path=/path/to/raylib-5.5_linux_amd64
   ```

4. Start it:

   ```sh
   ./zig-out/bin/diskmosaic
   ```

The app looks for the Liberation fonts first, then DejaVu.
On Ubuntu, `sudo apt install fonts-liberation` adds them if they are missing.

On Linux, the right-click menu can open folders, and **Delete** moves items to the Trash. Your file manager can put them back.

[Back to Top](#getting-started)

## macOS

macOS support is untested.
The build should work with raylib from Homebrew:

```sh
brew install raylib pkg-config
zig build -Doptimize=ReleaseFast
```

On macOS, **Delete** in the right-click menu is not available.

[Back to Top](#getting-started)

## Build Options

Pass these to `zig build`.

| Option | What it does |
|---|---|
| `-Doptimize=ReleaseFast` | Builds a fast release version. Leave it off for a debug build. |
| `-Draylib_path=<folder>` | Uses the raylib in `<folder>`, which must hold `lib` and `include`. On Windows, this replaces the copy in `vendor/raylib`. |
| `-Dtarget=<target>` | Builds for another system, such as `x86_64-windows-gnu`. |

Release builds on Windows open only the app window.
Debug builds also open a console window, so error messages stay visible.

If you use your own raylib on Windows, pick the MinGW-w64 build.
The Microsoft Visual C++ (MSVC) build will not link with the default target.

[Back to Top](#getting-started)

## Using the App

1. Start the app: open `diskmosaic.exe`, or run `zig build run -Doptimize=ReleaseFast`.
2. Click a drive.
3. Watch the list and the treemap fill in. Click any folder to look inside it.

The buttons along the top show icons. Rest the mouse on one to see its name.

| Action | How |
|---|---|
| Open a folder | Click its row in the list, or its tile in the treemap |
| Go back up | Click **Up**, or click a folder name in the path at the top |
| Scroll the list | Use the mouse wheel over the list |
| Open, show, copy the path of, or delete an item | Right-click its row or tile |
| Switch to light colors | Pick **Edit > Settings...**, then **Light** or **System** on the **Theme** tab |
| Change the treemap colors | Pick **Edit > Settings...**, then a palette under **Tile colors** on the **Theme** tab |
| Draw circles instead of squares | Pick **Edit > Settings...**, then **Circles** or **Spheres** on the **Visualization** tab |
| Make your own palette | Pick **Edit > Settings...**, then **Edit palettes...** on the **Theme** tab |
| Share a palette | In the palette editor, click **Export...**; to bring one in, click **Import...** or drag the `.json` file onto the window |
| Change the font or text size | Pick **Edit > Settings...** |
| Hide small files | Pick **Edit > Settings...**, then a size under **Hide files smaller than** |
| Show names on the buttons | Pick **Edit > Settings...**, then **Text Only** or **Both** under **Button type** |
| See what is safe to clean up | Pick **Tools > Analyze Drive** after a scan |
| See which apps take the most space | Pick **Tools > Installed Apps**, or click it under **Tools** on the drive list |
| Find the largest files on the drive | Pick **Tools > Largest Files** after a scan |
| See how much space videos, photos, programs and so on take | Pick **Tools > File Types** after a scan, then click a kind to list its largest files |
| Find large files you haven't touched in years | Pick **Tools > Old Files** after a scan |
| Find files or folders by name | Press Ctrl+F (or pick **Tools > Find by Name...**) after a scan, then type part of a name or a pattern like `*.iso` |
| See what grew since the last scan | Scan the drive again, then pick **Tools > What Changed** |
| Find photos, videos and other files saved twice | Pick **Tools > Duplicate Finder**, or click it under **Tools** on the drive list |
| Move an app or game to another drive | Right-click its folder, then **Move to Another Drive...** (Windows) |
| Move a folder back from another drive | Pick **Tools > Installed Apps**, then **Moved**, then **Move Back** (Windows) |
| Find folders left by uninstalled apps | Scan a drive, pick **Tools > Installed Apps**, then **Leftovers** |
| Get advice from an AI assistant | Open the folder, pick **File > Export Folder...** (Ctrl+E), and give the file to the assistant |
| Scan only the open folder again | Click **Rescan Folder**, or press F5 |
| Browse without the mouse | Use the arrow keys to pick a row, Enter to open it and Backspace to go up. See [Keyboard Shortcuts](./docs/FEATURES.md#keyboard-shortcuts) |
| Use the menus from the keyboard | Press Alt plus the menu's first letter, then the arrow keys and Enter. See [Keyboard Shortcuts](./docs/FEATURES.md#keyboard-shortcuts) |
| Scan the whole drive again | Click **Rescan Drive** |
| Pick another drive | Click **Change Drive** |

### Examples

**Find what is filling up drive C**

1. Start the app and click `C:\`.
2. The largest item is at the top of the list. It is also the largest tile.
3. Click it to see what is inside. Repeat until you find the cause.

**Free up space safely**

1. Wait for the scan to finish.
2. Right-click a file or folder you no longer need.
3. Click **Delete (to Recycle Bin)**, then click **Move to Recycle Bin**. On Linux and macOS these say **Trash**.
4. Empty the Recycle Bin or Trash to get the space back.

**Make the text bigger**

1. Pick **Edit > Settings...**.
2. On the **General** tab, under **Text size**, click **Larger**. The app saves your choice for next time.

[Back to Top](#getting-started)

## Running the Tests

Run all the unit tests with:

```sh
zig build test
```

They check:

- the byte size labels, like `1.4 GB`
- the treemap and screen layouts, including where a dragged swatch lands
- packing circles: sizes keep their proportions, circles never overlap, and all fit the panel
- the scanner and the folder tree, using small folders it creates and then deletes, including deleting folders while a scan runs
- the settings file and the Last scanned dates
- the tile palettes' WCAG contrast ratios
- reading Windows' contrast theme colors
- the Easter date, which palette **Seasonal** picks on each day, and stepping dates by days and months
- sorting files into kinds by extension, and each folder's bytes per kind as the scanner adds, deletes and rescans
- reading and writing `palettes.json`, including the messages for a damaged file
- importing palettes (new, replaced, kept both, skipped) and the names of exported files
- moving files and folders to the Linux Trash, and reading where each drive is mounted
- the export file
- the cleanup suggestion rules
- the toolbar icons
- the text tools that cut long names short

The tests do not open a window, so they also run on a server or in a terminal.

[Back to Top](#getting-started)

---

[Back to README](./README.md)
