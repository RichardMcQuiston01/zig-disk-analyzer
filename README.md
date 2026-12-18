# DiskMosaic

<img src="./assets/diskmosaic.png" alt="DiskMosaic icon" width="96">

- Author: [Richard McQuiston](mailto:richard.mcquiston@gmail.com)
- Website: https://richardmcquiston.com/

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/s/e2677a1b6c)

## Table of Contents

| [Overview](#overview) | [Getting Started](#getting-started) | [Features](#features) | [More Information](#more-information) | [Support DiskMosaic](#support-diskmosaic) | [License](#license) | [Copyright](#copyright) |

## Overview

DiskMosaic shows you what is using the space on a drive.
Pick a drive, and the app scans it in the background.
The results fill in live, in two views side by side.
The list view shows each file and folder with its size, largest first.
The treemap view draws each one as a tile, and a bigger tile means a bigger item.

The app is a small desktop program written in [Zig](https://ziglang.org/).
It uses [raylib](https://www.raylib.com/) for graphics.
Windows is the main target, and it also runs on Linux.

[Back to Top](#table-of-contents)

## Getting Started

### Download

Windows users can skip building. Open the [Releases page](https://github.com/RichardMcQuiston01/zig-disk-analyzer/releases), download the newest `DiskMosaic-...-windows-x64.zip`, unzip it anywhere, and run `diskmosaic.exe`.
There is no installer, and nothing is added to the system.

DiskMosaic is also on the [Microsoft Store](https://apps.microsoft.com/detail/9NZ4DB9760R0), as **DiskMosaic Disk Analyzer**, for $2.99. It's the same app. The Store version is signed by Microsoft, so there's no SmartScreen warning, and it updates on its own. See [Support DiskMosaic](#support-diskmosaic).

#### Windows SmartScreen

The first time you run the downloaded app, Windows may show a blue box saying **Windows protected your PC**.

This does not mean anything harmful was found.
Windows shows it for any program that is not signed with a paid code-signing certificate and that few people have downloaded yet.
DiskMosaic is a free hobby project and is not signed.

To run it, click **More info**, then **Run anyway**. Windows remembers the choice for that copy.

If you would rather check first:

- All the source code is in this repository. Every release zip is built from it by GitHub Actions, and the build log is public on the [Actions tab](https://github.com/RichardMcQuiston01/zig-disk-analyzer/actions).
- The app only reads your drives. Apart from saving its settings file (`diskmosaic.ini`) and folder sizes for What Changed (`snapshots`) next to the exe (or in `%LOCALAPPDATA%\DiskMosaic` for the Store version), it changes something only when you choose **Delete** (to the Recycle Bin, or the Trash on Linux and macOS), **Export Folder**, or **Empty Recycle Bin**, or click a button that opens a Windows tool such as Disk Cleanup.
- It never sends anything over the internet. The only links it opens are the DiskMosaic page on Ko-fi and GitHub, and only when you click it.
- You can also build it yourself from the source, as described below.

### Build It Yourself

The quickest way is the build script, which asks a few questions, builds the app, and offers to start it:

```bash
./build.sh
```

```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```

For the steps on Windows, Linux and macOS, and a short guide to using the app, see [Getting Started](./GETTING_STARTED.md).

[Back to Top](#table-of-contents)

## Features

DiskMosaic shows a drive as a sorted list and a treemap, filled in live while it scans. It can also suggest what is safe to clean up, move items to the Recycle Bin or Trash, and export a folder for an AI assistant to review.

See [Features](./docs/FEATURES.md) for the full list and how each part works.

[Back to Top](#table-of-contents)

## More Information

- [Getting Started](./GETTING_STARTED.md): building on Windows, Linux and macOS, build options, using the app, and tests.
- [Features](./docs/FEATURES.md): the views, live scanning, the right-click menu, cleanup suggestions, export, and how sizes are counted.
- [Configuration](./docs/CONFIGURATION.md): the settings and the settings file.
- [Tech Stack](./docs/TECH_STACK.md): the tools, the project layout, and design notes.
- [Troubleshooting](./docs/TROUBLESHOOTING.md): fixes for common problems.
- [Distribution](./docs/DISTRIBUTION.md): releases, winget, the Microsoft Store, and where settings are saved.
- [Privacy Policy](./PRIVACY.md): DiskMosaic collects no data.
- [Roadmap](./ROADMAP.md): planned features and how they could be built.

[Back to Top](#table-of-contents)

## Support DiskMosaic

DiskMosaic is free, and every feature is included. If it has helped you, you can [buy it on Ko-fi](https://ko-fi.com/s/e2677a1b6c) and pay what you want. You get the same Windows app, and your purchase helps pay for the time and tools that keep it improving.

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/s/e2677a1b6c)

You can also leave a one-time tip on [my Ko-fi page](https://ko-fi.com/P1V529Z7ZP).

You can also buy it on the [Microsoft Store](https://apps.microsoft.com/detail/9NZ4DB9760R0), as **DiskMosaic Disk Analyzer**, for $2.99. That pays for the same app, installed and kept up to date by the Store, with no SmartScreen warning.

[Back to Top](#table-of-contents)

## License

Apache 2

[Back to Top](#table-of-contents)

## Copyright

(c)2026 Richard McQuiston. All rights reserved.

[Back to Top](#table-of-contents)
