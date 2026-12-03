# DiskMosaic

<img src="./assets/diskmosaic.png" alt="DiskMosaic icon" width="96">

- Author: [Richard McQuiston](mailto:richard.mcquiston@gmail.com)
- Website: https://richardmcquiston.com/

## Table of Contents

| [Overview](#overview) | [Getting Started](#getting-started) | [Features](#features) | [More Information](#more-information) | [Buy Me a Coffee](#buy-me-a-coffee) | [License](#license) | [Copyright](#copyright) |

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

#### Windows SmartScreen

The first time you run the downloaded app, Windows may show a blue box saying **Windows protected your PC**.

This does not mean anything harmful was found.
Windows shows it for any program that is not signed with a paid code-signing certificate and that few people have downloaded yet.
DiskMosaic is a free hobby project and is not signed.

To run it, click **More info**, then **Run anyway**. Windows remembers the choice for that copy.

If you would rather check first:

- All the source code is in this repository. Every release zip is built from it by GitHub Actions, and the build log is public on the [Actions tab](https://github.com/RichardMcQuiston01/zig-disk-analyzer/actions).
- The app only reads your drives. Apart from saving its settings file (`diskmosaic.ini`) next to the exe, it changes something only when you choose **Delete** (to the Recycle Bin), **Export**, or **Empty Recycle Bin**, or click a button that opens a Windows tool such as Disk Cleanup.
- It never sends anything over the internet. The only link it opens is the Ko-fi or GitHub page, and only when you click it.
- You can also build it yourself from the source, as described below.

### Build It Yourself

To build from source on Windows, Linux or macOS, and for a short guide to using the app, see [Getting Started](./GETTING_STARTED.md).

[Back to Top](#table-of-contents)

## Features

- Results appear while the scan runs, so you do not have to wait for it to finish.
- A list view and a treemap view show the same folder side by side.
- A right-click menu can open a folder, show a file in its folder, or move an item to the Recycle Bin.
- Settings let you pick a font (Arial, Times New Roman, or Courier) and a text size.
- Names with accented, Greek, or Cyrillic letters show correctly.

See [Features](./FEATURES.md) for how each part works.

[Back to Top](#table-of-contents)

## More Information

- [Getting Started](./GETTING_STARTED.md): building on Windows, Linux and macOS, build options, using the app, and tests.
- [Features](./FEATURES.md): the views, live scanning, the right-click menu, and how sizes are counted.
- [Configuration](./CONFIGURATION.md): the settings and the settings file.
- [Tech Stack](./TECH_STACK.md): the tools, the project layout, and design notes.
- [Troubleshooting](./TROUBLESHOOTING.md): fixes for common problems.
- [Releasing](./RELEASING.md): how a new version is published.
- [Ideas](./IDEAS.md): planned improvements.

[Back to Top](#table-of-contents)

## Buy Me a Coffee

If this app, code, or repository has helped you or someone you know, please consider donating. I appreciate any help to offset the costs of development and/or AI Credits.

[![ko-fi](https://ko-fi.com/img/githubbutton_sm.svg)](https://ko-fi.com/P1V529Z7ZP)

[Back to Top](#table-of-contents)

## License

Apache 2

[Back to Top](#table-of-contents)

## Copyright

(c)2026 Richard McQuiston. All rights reserved.

[Back to Top](#table-of-contents)
