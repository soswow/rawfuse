# Making a release

1. In `CMakeLists.txt`, set the new version after `project(rawfuse VERSION`.
2. In [CHANGELOG.md](../../CHANGELOG.md), rename `## Unreleased` to the version and the date, such as `## 0.4.0 (2027-01-31)`. Its text becomes the text of the release.
3. Commit both and push them to `main`.
4. Tag that commit and push the tag:

   ```bash
   git tag v0.4.0 && git push origin v0.4.0
   ```

GitHub then runs the [release workflow](../../.github/workflows/release.yml). It builds the app, tests the packaged program and makes a **draft** on the [releases page](https://github.com/soswow/rawfuse/releases), which only you can see. Download the disk image from there, try the app and press **Publish release**.

The workflow stops at once if the tag differs from the version, or if the changelog has no text for it. To repeat a failed release, delete the tag with `git push --delete origin v0.4.0 && git tag -d v0.4.0`, fix the problem and tag again.

To build the app without a release, start the workflow by hand: **Actions → Release → Run workflow**. The disk image is then at the bottom of the page of that run.

## What is in this folder

- `dependencies.sh PREFIX` builds OpenImageIO, Ceres and rawtoaces without the parts that the app does not use. Homebrew's versions bring in libraries under the GPL, whose terms would then apply to the whole download.
- `package.py APP PREFIX IMAGE` copies the libraries, their licences and the camera data into the app, signs it and makes the disk image. It stops if a library is new, so that somebody checks its licence.
- `notes.py TAG IMAGE` writes the text of the release from the changelog.

The same steps work on your own Mac. The app then needs the macOS version of that Mac, because Homebrew's libraries do.

## Signing

The app has a signature without a name, so macOS warns before the first start. With an Apple Developer membership, set `CODESIGN_IDENTITY` for `package.py` to a Developer ID certificate. Notarising also needs `--options runtime --timestamp` for `codesign`, and `notarytool` and `stapler` after it.
