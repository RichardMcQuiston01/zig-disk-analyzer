# Distribution

[Back to README](../README.md)

| [Overview](#overview) | [Releases](#releases) | [winget](#winget) | [Microsoft Store](#microsoft-store) | [Where Settings Are Saved](#where-settings-are-saved) |

## Overview

DiskMosaic is published in four places. They all get the same app with the same features.

| Channel | Price | How it's published |
|---|---|---|
| GitHub Releases (zip) | Free | Automatic when a version tag is pushed |
| [Ko-fi](https://ko-fi.com/s/e2677a1b6c) (zip) | Pay what you want | Upload the release zip by hand |
| winget | Free | The first version by hand, then automatic |
| [Microsoft Store](https://apps.microsoft.com/detail/9NZ4DB9760R0) | $2.99 | Upload the MSIX package to Partner Center by hand |

The files for winget and the Store are in `packaging/`:

- `packaging/package.ps1` builds both from the release `.exe` and zip.
- `packaging/msix/` holds the Store package manifest and its logos.
- `packaging/winget/` holds the winget manifest templates.

The **Packaging** workflow builds both on every pull request that changes them, without publishing anything. Download the `packages` artifact from the run to look at them.

[Back to Top](#distribution)

## Releases

1. Add `docs/releases/vX.Y.Z.md` with the release notes, and set `.version` in `build.zig.zon` to `X.Y.Z`.
2. Merge, then tag the merge commit and push the tag:

   ```bash
   git checkout main && git pull
   ```

   ```bash
   git tag vX.Y.Z && git push origin vX.Y.Z
   ```

3. The **Release** workflow builds the zip and publishes the GitHub release. It also builds the Store package and the winget manifests, and keeps them with the workflow run as the `packages` artifact.
4. Upload the zip to the Ko-fi product.
5. Upload the `.msix` from the `packages` artifact to the Store. See [Each Store Update](#each-store-update).
6. winget updates itself once `WINGET_TOKEN` is set. See [Later Versions](#later-versions).

[Back to Top](#distribution)

## winget

With winget, people can install DiskMosaic from a terminal:

```powershell
winget install diskmosaic
```

winget installs the zip as a portable app. It unzips it to `%LOCALAPPDATA%\Microsoft\WinGet\Packages\` and adds a `diskmosaic` command, so the app starts from the Run box (Win+R) or a terminal. winget doesn't add a Start menu shortcut for portable apps.

The package ID is `McQForYouDesign.DiskMosaic`, and the publisher is McQ For You Design, the same as in the Store.

### The First Version

Microsoft reviews the first version by hand, so submit it yourself:

1. Push a release tag. Then download the `packages` artifact from that **Release** workflow run and unzip it. The manifests are in `winget/manifests/m/McQForYouDesign/DiskMosaic/<version>/`.
2. Optional: on a Windows PC, test the manifests before submitting:

   ```powershell
   winget settings --enable LocalManifestFiles
   ```

   ```powershell
   winget install --manifest .\winget\manifests\m\McQForYouDesign\DiskMosaic\<version>
   ```

3. Fork [microsoft/winget-pkgs](https://github.com/microsoft/winget-pkgs) on GitHub.
4. In your fork, add the three manifest files at the same path, `manifests/m/McQForYouDesign/DiskMosaic/<version>/`.
5. Open a pull request to `microsoft/winget-pkgs`. Their bots check the manifests, install the app in a test machine and scan it. Then a moderator merges it, which can take a few days.

### Later Versions

Once the first version is in winget, each release can submit the next one by itself:

1. Create a GitHub personal access token (classic) with the `public_repo` scope.
2. In this repository, go to **Settings > Secrets and variables > Actions** and add it as a secret named `WINGET_TOKEN`.

The **Release** workflow then runs `wingetcreate update` after publishing. That opens the pull request on `microsoft/winget-pkgs` for you. Without the secret, the step does nothing.

[Back to Top](#distribution)

## Microsoft Store

The Store version is an MSIX package. Microsoft signs it when it is uploaded, so it needs no code-signing certificate, and people don't see a SmartScreen warning.

### Setting Up

1. **Partner Center account.** Sign up as an individual developer at [Partner Center](https://partner.microsoft.com/dashboard). Individual accounts are free.
2. **Reserve the name.** In Partner Center, go to **Apps and games > New product > MSIX or PWA app**, and reserve **DiskMosaic Disk Analyzer**. Plain "DiskMosaic" was already taken. `packaging/msix/AppxManifest.xml` uses this name as the package `DisplayName`, which must match the reserved name exactly; change both together. The Start menu still shows "DiskMosaic".
3. **Copy the identity.** Open the app's **Product identity** page. It shows three values. In this repository, go to **Settings > Secrets and variables > Actions > Variables**, and add each one as a repository variable:

   | Product identity field | Repository variable | Looks like |
   |---|---|---|
   | Package/Identity/Name | `MSIX_IDENTITY_NAME` | `McQForYouDesign.DiskMosaicDiskAnalyzer` |
   | Package/Identity/Publisher | `MSIX_PUBLISHER` | `CN=ABCD1234-...` |
   | Package/Properties/PublisherDisplayName | `MSIX_PUBLISHER_DISPLAY_NAME` | `McQ For You Design` |

   Without these, the package gets a placeholder identity that the Store rejects.

   Repository secrets with the same names work too. These values aren't secret, since they end up inside the package, but the workflows read either.

4. **Build a package.** Push a release tag, or run the **Packaging** workflow from the **Actions** tab (**Run workflow**). Download the `packages` artifact; it has `DiskMosaic-vX.Y.Z-x64.msix`.

### The First Submission

In Partner Center, start a submission for DiskMosaic Disk Analyzer and fill in each section:

- **Pricing and availability:** $2.99. People who bought it keep it if the price changes later, and a price change needs only a new submission, not a new package. A free trial is optional.
- **Properties:** the category is **Utilities + tools**. For the privacy policy, link to [PRIVACY.md](../PRIVACY.md) on GitHub.
- **Age ratings:** answer the questionnaire. DiskMosaic has no user content, chat or purchases, so it should rate for everyone.
- **Packages:** upload the `.msix`.
- **Store listing:**
  - Description: reuse the Ko-fi description, but leave out the Ko-fi and SmartScreen notes.
  - Screenshots: at least one, 1366×768 or larger.
  - Logos: the Store uses the logos in the package. A 300×300 Store logo is optional.
- **Submission options:** the package uses one restricted capability, which needs a short explanation:
  - `runFullTrust`: "DiskMosaic is a desktop app. It reads drives to measure folder sizes, and moves files the user picks to the Recycle Bin or to another drive."
  - The package doesn't ask for `allowElevation`. The Store turned it down (policy 10.6.3), so the Store version can't run as administrator.

Microsoft then reviews the submission, which usually takes one to three days.

### Each Store Update

1. Push the release tag, and download the `.msix` from that **Release** run's `packages` artifact.
2. In Partner Center, open DiskMosaic and click **Update** next to the last submission.
3. Under **Packages**, remove the old package and upload the new one. Then submit.

The Store needs each package version to be higher than the last one. The package version is the app version plus `.0`, for example `0.3.1.0`.

### Before the First Submission

The Store version runs from a read-only folder. Check these on Windows with the packaged app before submitting:

- Scanning whole drives works.
- **Delete** to the Recycle Bin works.
- Opening links works.
- Settings and palettes are kept after closing and reopening the app.
- **Export Folder** saves to Downloads.
- Moving a folder to another drive works. Folders in Program Files can't be moved from the Store version, and the Move dialog says so.

To install the unsigned package for this check, sign it with a test certificate first:

1. Make a certificate whose subject matches the package's `Publisher` value.
2. Sign the package with `signtool sign`, using that certificate.
3. Trust the certificate on your PC.

Or install it with developer mode on:

```powershell
Add-AppxPackage -Register .\msix-layout\AppxManifest.xml
```

[Back to Top](#distribution)

## Where Settings Are Saved

The app saves `diskmosaic.ini`, `palettes.json` and the `snapshots` folder in one place. That place depends on how DiskMosaic was installed:

| Installed from | Settings folder | Folder exports go to |
|---|---|---|
| The zip (GitHub or Ko-fi) | Next to `diskmosaic.exe` | Next to `diskmosaic.exe` |
| winget | Next to `diskmosaic.exe`, in winget's Packages folder | Next to `diskmosaic.exe` |
| Microsoft Store | `%LOCALAPPDATA%\DiskMosaic` (Windows keeps it with the app's data) | Downloads |

- **winget** starts the app through a link in its Links folder. The app follows the link, so its files go next to the real `.exe`, not among the links.
- **The Store** installs apps in a read-only folder, so the app checks whether it is running from a package.

`src/app_paths.zig` decides the folder.

[Back to Top](#distribution)
