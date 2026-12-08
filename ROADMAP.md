# Roadmap

[Back to README](./README.md)

| [Status](#status) | [Distribution](#distribution) | [Tile Colors](#tile-colors) |

Planned features, with notes on how each could be built.
Finished features are described in [Features](./docs/FEATURES.md) and [Configuration](./docs/CONFIGURATION.md), not here.

## Status

Every planned app feature is done. Next up is [Distribution](#distribution): getting DiskMosaic into winget and the Microsoft Store.

[Back to Top](#roadmap)

## Distribution

The app stays free and open source, with the same features everywhere. The Microsoft Store version costs a small amount, paid for the convenience of the Store, not for extra features. Tips go through [Ko-fi](https://ko-fi.com/P1V529Z7ZP).

| Channel | Price | Why use it |
|---|---|---|
| GitHub Releases (zip) | Free | Portable; settings saved next to the app. |
| winget | Free | `winget install DiskMosaic`, with no SmartScreen warning. |
| Microsoft Store | Small price, about $3 to $5 | Signed by Microsoft, so no SmartScreen warning; updates install automatically. |

There is no paid tier and no license key yet. A large, separate feature built later can become a paid add-on kept in a private module; the first candidate is [Move to a NAS or Cloud Storage](#move-to-a-nas-or-cloud-storage). Existing features stay free.

### Move to a NAS or Cloud Storage

Free up local space by moving folders to a NAS or to Google Drive, and moving them back later. This builds on **Move to Another Drive**.

| Part | Free or paid | Notes |
|---|---|---|
| Move to a mapped drive letter | Free | Today **Move** refuses network drives and drives that aren't NTFS or ReFS, so a mapped NAS drive and Google Drive for desktop's `G:` drive are both turned away. Allow them, linking with a symbolic link where a junction can't reach (junctions need a local NTFS drive). On `G:`, set Google Drive to stream files, so they don't take local space. |
| Move to a NAS share (`\\nas\share`) without mapping a drive | Paid | A junction can't point to a network share. Use a symbolic link (needs Developer Mode or administrator rights), or move without a link and keep a record so **Move Back** works. |
| Upload to Google Drive directly | Paid | Sign in with Google and use the Drive API, with resumable uploads and storage quota checks. Ask only for the `drive.file` permission (files the app itself creates), which keeps Google's app review lighter. |
| OneDrive, Dropbox | Paid, later | Each is a separate integration. |

Rules for every move:

- **Copy, check, then delete.** Compare sizes, and ideally checksums, before removing the local copy. Networks and uploads can stop partway.
- **Always reversible.** Keep a record of every move, so **Move Back** works even after a restart or with the network share mapped to a different letter.
- **Say what changes.** Before moving, tell the user that files on a NAS or in the cloud aren't available offline or away from home.

Paid parts live in a private module that only the Store build includes (see [Distribution](#distribution)). Start with the NAS share; it reuses the most code.

### winget

Do this first; it's the least work and reuses the release zip.

- Write a manifest (package ID, version, the release zip's address and its SHA-256) and submit it as a pull request to Microsoft's `winget-pkgs` repository.
- Each new release needs a new manifest. A GitHub Action such as `wingetcreate` can submit it.

### Microsoft Store

- **Settings location.** The Store installs apps in a read-only folder, so `diskmosaic.ini`, `palettes.json` and the `snapshots` folder can't be saved next to the app. Save them to `%LOCALAPPDATA%\DiskMosaic` when the app runs from a Store package, or when its own folder isn't writable. The zip version keeps saving next to the app.
- **Package.** An MSIX package with an `AppxManifest.xml` that declares `runFullTrust`, Store-sized icons made from the app icon, and a `package-msix.ps1` script that runs `MakeAppx.exe` from the Windows SDK. Microsoft signs Store packages, so no certificate is needed.
- **Store listing.** A free individual Partner Center account, the reserved name "DiskMosaic", screenshots, the age-rating questions, and a privacy policy page saying the app collects no data.
- **Check before release.** Scanning whole drives, Delete to the Recycle Bin, and opening links all work from the packaged app.

[Back to Top](#roadmap)

## Tile Colors

The **Tile colors** setting, its built-in palettes (including **Colorblind-safe** and **High contrast**), **Seasonal**, **Color tiles by**, and following Windows' contrast themes are done; see [Configuration](./docs/CONFIGURATION.md#tile-colors).

### Not planned: Thanksgiving and other moving holidays

Thanksgiving isn't built in, since its date differs between the US and Canada and most countries don't mark it. Anyone can add it in the [palette editor](./docs/CONFIGURATION.md#palette-editor) with a **Weekday** rule (4th Thursday of November). A southern hemisphere option is not planned; people there can change the season dates in the editor.

[Back to Top](#roadmap)

---

[Back to README](./README.md)
