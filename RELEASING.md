# Releasing

[Back to README](./README.md)

| [How It Works](#how-it-works) | [Making a Release](#making-a-release) | [If the Release Fails](#if-the-release-fails) | [Code Signing](#code-signing) |

## How It Works

Pushing a tag such as `v0.2.0` starts the **Release** workflow in `.github/workflows/release.yml`.
On a Windows machine run by GitHub, it:

1. Checks that the tag matches `.version` in `build.zig.zon`, and stops if they differ.
2. Runs the tests.
3. Builds `diskmosaic.exe` with `-Doptimize=ReleaseFast`.
4. Zips the exe with `README.md` and `LICENSE` as `DiskMosaic-v0.2.0-windows-x64.zip`.
5. Creates the GitHub Release for the tag with the zip attached. The notes list the pull requests merged since the previous tag, under a short note about Windows SmartScreen.

The version in `build.zig.zon` is also what the `.exe` shows under **Properties > Details**, which is why the two must match.

[Back to Top](#releasing)

## Making a Release

1. Change `.version` in `build.zig.zon`, for example from `"0.1.0"` to `"0.2.0"`, and merge that change to `main`.

2. Tag the merged commit on `main` and push the tag:

   ```sh
   git checkout main
   git pull
   git tag v0.2.0
   git push origin v0.2.0
   ```

3. Watch the run on the repository's **Actions** tab. When it finishes, the release is on the **Releases** page.

Use versions of the form `MAJOR.MINOR.PATCH`. Only tags that look like `v1.2.3` start the workflow.

[Back to Top](#releasing)

## If the Release Fails

| Problem | Fix |
|---|---|
| `Tag v0.2.0 doesn't match .version` | The version wasn't bumped, or the tag is on an older commit. Delete the tag (below), bump or merge, then tag again. |
| Tests or build fail | Fix the problem on `main`, then delete and recreate the tag on the fixed commit. |

To delete a tag so you can push it again:

```sh
git tag -d v0.2.0
git push origin :refs/tags/v0.2.0
```

If a release was already created for the tag, delete it on the **Releases** page first.

[Back to Top](#releasing)

## Code Signing

Release builds are not signed, so Windows SmartScreen warns the first time someone runs one. The README explains this to users.
Removing the warning needs a code-signing certificate, which costs money every year, and signing steps in the workflow.

[Back to Top](#releasing)
