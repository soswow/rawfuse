# rawfuse

`rawfuse` merges fixed-camera Bayer RAW exposures into a single linear OpenEXR. It merges the sensor samples before demosaicing and uses rawtoaces for the ACES AP0 colour transform. The default JSON sidecar records exposure metadata, the merge statistics and each input’s embedded DNG XMP.

**[Documentation](https://soswow.github.io/rawtoaces-hdr-fuser/)**: illustrated guides, every screen of the Mac app and every option. Its source is in [`docs/`](docs/index.md).

## Build and install

Use a C++17 compiler, CMake 3.18+, pkg-config, LibRaw 0.21+, OpenImageIO, OpenEXR 3, nlohmann/json, and the rawtoaces 2.2 C++ utility library. Use the same OpenImageIO installation for rawtoaces and rawfuse. CTest uses Python 3.8+ and generates its own DNGs; the ColorChecker tool and its test also need numpy and OpenImageIO's Python module (the test is skipped without them).

When rawtoaces is already installed, configure with its installation prefix on `CMAKE_PREFIX_PATH`. CMake also accepts `-DRAWTOACES_DIR=/path/to/the/package/config/directory`.

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel
ctest --test-dir build --output-on-failure --parallel 6
cmake --install build --prefix "$PWD/build/local"
build/local/bin/rawfuse --version
```

### Build rawtoaces in a local prefix

The example assumes a neighbouring rawtoaces source checkout. On macOS with Homebrew, install the development dependencies and configure both projects against the resulting prefixes. The dependency build keeps its optional Python bindings and tests off. For spectral mode, install the rawtoaces spectral data with `RTA_INSTALL_DATABASE=ON` or point `RAWTOACES_DATA_PATH` at an existing rawtoaces database. The metadata path uses the camera's DNG tags.

```sh
brew install cmake ninja pkgconf libraw openimageio openexr nlohmann-json \
    eigen ceres-solver lensfun exiftool

prefix="$PWD/build/local"
packages="$(brew --prefix)"
cmake -S ../rawtoaces -B build/rawtoaces -G Ninja \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_PREFIX_PATH="$packages" \
    -DEigen3_DIR="$(brew --prefix eigen)/share/eigen3/cmake" \
    -DRTA_BUILD_PYTHON_BINDINGS=OFF -DRTA_BUILD_TESTS=OFF \
    -DRTA_INSTALL_DATABASE=OFF
cmake --build build/rawtoaces --parallel
cmake --install build/rawtoaces

cmake -S . -B build/fuser -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH="$prefix;$packages" -DCMAKE_INSTALL_PREFIX="$prefix"
cmake --build build/fuser --parallel
ctest --test-dir build/fuser --output-on-failure
cmake --install build/fuser
"$prefix/bin/rawfuse" --version
```

On other platforms, use the corresponding package prefixes for these dependencies. Pass `-DBUILD_TESTING=OFF` for a build without the Python test dependency. rawtoaces may invoke ExifTool for supplementary metadata.

## Usage

```sh
rawfuse shot-*.CR3 -o fused.exr
rawfuse --groups brackets.json -o fused-nd.exr
rawfuse --space camera --normalize none --aux --write-cfa mosaic.exr shot-*.dng -o camera.exr
```

- Use a fixed camera and matching Bayer layouts and active areas. Each frame is fused against its own black and white levels: LibRaw measures some cameras' black level per frame (Canon CR3 varies by 1 DN), and larger differences are reported as a warning. DNG carries the richest metadata. Its exact `ActiveArea` defines the output and mask dimensions, including odd margins; `DefaultCrop` does not crop them. Other LibRaw Bayer formats use the active area, levels and exposure metadata exposed by LibRaw.
- The output is turned upright as the camera recorded it, and so are the pixel positions you give and get (`--explain`, chart corners). If frames disagree, the first one decides. `--orientation sensor` keeps the sensor's rows and columns. Bad-pixel lists, dark models and `--write-cfa` always use the sensor's.
- Relative exposures are measured from the frames themselves. Cameras record rounded shutter labels (a "1/125" exposure may really be 1/131 s), which can leave visible steps where the merge moves from one frame to the next. Each pair of neighbouring frames is compared on sites well exposed in both, and the bracket keeps the EXIF geometric mean as its absolute scale. A step with too little overlap borrows the correction measured for the same shutter settings in another group, or uses EXIF. Corrections beyond what a shutter can be off (0.25 EV, more at very short times) are not trusted and are reported. Fast frames are also corrected for a shutter that exposes one edge of the image longer than the other, common with an electronic first curtain. `--exposures exif` uses the metadata as recorded.
- The sensor's response is measured the same way. Many sensors read a few percent high or low in bright tones, by another amount for each colour. When the frames show this clearly the correction is applied and its size printed; a scene with moving water or leaves may not show it. `--response REPORT.json` then uses what another bracket of the same camera and ISO measured, and `--response linear` turns the correction off.
- The noise model comes from the DNG `NoiseProfile`. Without one (CR3, NEF, ARW and most other formats), rawfuse measures it: read noise from the sensor's masked optical-black pixels where LibRaw exposes them, and shot noise from temporal differences between neighbouring frames. A single frame without a profile gets a generic profile and a warning. `--noise S,O` overrides both.
- Progress goes to stderr: what was read, how each bracket's exposures and noise were measured, each group's attenuation and contribution, the merge result and the files written. `-q` prints only warnings and errors.
- Positional frames can arrive in any order and form one unattenuated bracket. `--reference N` and `--wb frame:N` use the one-based order of those arguments, or of the first group's frames. Auto reference selects the frame with the widest usable Bayer-quad coverage for motion handling. White balance defaults to the first bracket's median. Use `--wb reference` for the reference frame, `--wb illuminant:D55` (or `3200K`) to name the light that should look white, or `--wb custom:R,G,B` for caller-specified multipliers.
- The default output is AP0 at the bracket’s geometric mean exposure. Its OpenEXR exposure tags describe that scale at ISO 100 and the normalization f-number. Camera RGB omits the final white balance and matrix and records them as metadata when available. `--normalize none` gives a rate per second at ISO 100 and the first group's first f-number; `--normalize luminance` gives cd/m². Neutral values are 6 times lower than rawtoaces' defaults, which add a headroom factor; [Scale and write](docs/ALGORITHM.md#12-scale-and-write) explains the scales. Linear RGB retains zero and negative values by default. Pass `--floor F` to set a positive minimum in output units for log-domain consumers.
- Colour fringes of the lens, the magenta and green edges of branches against the sky, and the purple halo beside bright edges are measured in the image and removed before the demosaic. This needs no lens profile and handles each lens of a dual-fisheye image by itself. The correction is left out where no lens curve fits. `--ca off` switches it off, and `--ca OTHER.json` uses what the report of another image from the same lens measured. [How it works](docs/ALGORITHM.md#colour-fringes-of-the-lens---ca). For fine foliage, `--demosaic mhc` leaves fewer false colours than the default.
- An optional full-frame flat field has one gain per Bayer site or three RGB gains. A per-site dark model CSV takes zero-based active-area `row,col` and `offset_dn,rate_dn_per_s` in stored sensor units. The fuser fits offset and rate scales independently for each group, estimates residual uncertainty, and marks inconsistent sites missing. A text bad-pixel list uses active-area `col row [timestamp]` with a Unix timestamp in seconds. A dated entry applies to frames captured at or after that time. The capture time is the recorded date and time at the DNG's EXIF `OffsetTimeOriginal` (or `OffsetTime`), or at `--camera-timezone +HH:MM` when the file has none, as for non-DNG raws; frames without either receive every dated entry, with a warning, so the result never depends on the host's time zone. Sidecars and masks are checked after the first frame is decoded, before the others. Embedded DNG defect coordinates are translated to the active area.
- R, G and B are half floats when every value fits, up to 65504, and 32-bit floats otherwise, as can happen with a filtered sun and `--normalize none` or `luminance`. Half rounds by at most 0.05%, below the noise, and takes about a third of the space.
- `--flags` adds contribution counts, flags and group source IDs, which take little space. `--variance` adds the propagated noise variance of each channel, which can take several times the space of the image. `--aux` adds both. `--write-cfa` records the unscaled flat-fielded mosaic before missing-site and highlight repair. EXR variance models sensor noise and interpolation weights; it does not include uncertainty in ND strength, exposure metadata, white balance or flat-field calibration. Repairs introduce correlations that the variance planes do not fully model. Repaired or saturated values carry flags for interpretation. Non-finite CFA values and overflowing output variance cause an error before outputs are published.
- The output EXR, JSON report and optional mosaic use distinct paths. Use `--force` to replace existing files. The files appear complete or not at all; on drives without hard links, such as exFAT ones, each is moved into place instead, which is not quite atomic.

### The Mac app

`Rawfuse.app` puts a window around the same program. It needs Xcode, Ninja and a Mac with Metal. With the prefixes from [the local build](#build-rawtoaces-in-a-local-prefix):

```sh
cmake -S . -B build-mac -G Ninja -DCMAKE_BUILD_TYPE=Release -DRAWFUSE_MAC_APP=ON \
    -DCMAKE_PREFIX_PATH="$PWD/build/local;$(brew --prefix)"
cmake --build build-mac
open build-mac/Rawfuse.app
```

1. **Drop the raw photos of one bracket** (or their folder) on the window. They are read where they are; nothing is copied.
2. Check where the result is saved. It starts beside the photos and is named after them, such as `0A1A6803-6809.exr` with its project, `0A1A6803-6809.project.json`. Dropping the same photos again adds `-2`, so no earlier result is replaced; fusing an open project again asks before it replaces its image.
3. Press **Fuse … & Save**. The finished EXR opens in *Inspect*.

**Several stacks at once.** Each window holds one stack, and windows can be tabs: *File > New Window* (⌘N) and *New Tab* (⌘T). Folders dropped on the app's Dock icon open as tabs of the front window, one each; drag a tab out to give it its own window. If one folder holds several brackets of different views, *Open as … Tabs* gives each its own tab. *Fuse > Fuse All Windows* (⌥⌘R) starts every stack that is not fused yet. Fuses take turns, because one alone uses the whole processor and about 2 GB; the tab titles show which is running. Each open image takes about 1 GB.

For a hand-held bracket, set *Camera* to *Hand-held*. *The same on the command line* shows the command the app runs; the results are identical because the app carries the `rawfuse` program and starts it.

For photos through a dark filter, or with the sun blocked, drop all the brackets together and press *Split into … Brackets*, or press *Add Another Bracket* and drop them in its box. Then:

1. Put the bracket that should supply most of the image first (the arrow moves one up). With the sun blocked in one bracket, that is the one.
2. Turn on *Dark filter (ND)* for the filtered bracket. Its strength is measured; turn off *Measure its strength* to type it instead. With several unfiltered brackets, *Compare with* the one that also sees the sun.
3. Press *View* to see a bracket, or click one of its photos for a darker or brighter one. They are shown as dark or bright as they were shot, at one display exposure per bracket (*Auto* evens it out). That only changes what you look at; the fuse uses them all. The one in view is highlighted. After a fuse, *View* beside the name of the finished image, above the *Fuse* button, goes back to it. *Masks* opens the mask that bracket already has; paint, then press *Save* (⌘S), or *Use in Fuse* for a new mask. Whatever blocks the sun must be outside the first bracket's *Usable area* (paint it, then *Invert*). If the filter covers only part of the view, that part is its *Usable area*.

The lens's colour fringes are removed unless you switch that off in *Settings*; *Inspect* shows how large they were.

After the fuse, *Inspect* shows how strong each filter was and warns when one number does not describe it. The photos, masks, chart and settings are a project, saved beside the result as `….project.json` with each fuse, or without one by *Save* (⌘S). It also holds, as `result`, the image's name and the report that `rawfuse` alone writes to `OUT.json`. *File > Open Project…* opens it with its finished image and says whether anything changed since that was made. Paths to photos and masks in or below the project's folder start at that folder, so it can be moved or renamed as a whole; files elsewhere keep their full path. Projects of earlier versions have only full paths: open and save them once before moving them. Those called `….groups.json` are saved under the new name; the old file and the report `….json` are then no longer needed. `rawfuse --groups` reads only the brackets from it; give it the settings as options, as listed in the app under *The same on the command line*.

- **Inspect** shows the image at any exposure, and highlights above white on an HDR display. Click a pixel for its values, noise and flags; *Explain This Pixel* repeats the fuse and lists every step, so the raw files must still be where they were. Tick a flag to tint its pixels.
- **Masks** paints bracket masks on the upright image and saves them as PNG beside the result. Hold Space and drag to move the image, also in the middle of a shape. ⇧ and the scroll wheel change the feather of the tool, ⌘ and the wheel the size of the brush. *Save* writes an edited mask back to its own file. *Feather* softens the edge of the brush, lasso, ellipse or rectangle, inside its outline: weaker orange mixes the bracket with the others.
- **Colour check** compares a photographed ColorChecker Classic or SpyderCheckr 24 with its reference after you click its four corner patches. The marks are remembered for all photos of a tripod setup and for its fused results, and kept in the project when you save it, as `chart`: the type, the image size and the four corners as row and column. *Use in Fuse* takes over the white balance it finds for that light. It runs `tools/colorchecker.py` with Homebrew's Python and needs numpy and OpenImageIO's Python module.

The app uses the libraries installed on the Mac that built it, so a copy does not run on another Mac.

### See how a pixel got its value

```sh
rawfuse shot-*.CR3 -o fused.exr --explain 1800,2700
```

prints the pixel's path from the raw numbers of every frame through the merge weights, white balance and matrix to the ACES value.

### Check the colour with a colour chart

The tool knows two charts: the X-Rite or Calibrite ColorChecker Classic, and the Datacolor SpyderCheckr 24 (`--chart spydercheckr24`; upright, its logo is top right and white top left). If the chart lies another way round, go by its patches: white, blue-green, brown and black for the SpyderCheckr 24; dark brown, blue-green, black and white for the ColorChecker.

1. Light the chart evenly with one light, 45° from the side. Keep the chart flat to the camera, in the middle half of the frame and out of focus falloff, and keep coloured surfaces away from it.
2. Shoot a raw bracket in which the white patch is unclipped and the black patch is well above noise. Do not move anything.
3. Measure the light at the chart: its spectrum if you can, and its illuminance in lux.
4. Fuse, naming the light if you know it, and note the row and column of the four corner patches' centres in any image viewer (rows count from the top, from 0).

```sh
rawfuse chart-*.CR3 -o chart.exr --aux
tools/colorchecker.py chart.exr --corners 812,640 830,2210 1890,2190 1870,655 \
    --lux 1030 --overlay chart-boxes.png
```

The corners go top left, top right, bottom right, bottom left as the chart is printed. Look at the overlay first: every box must sit inside its patch. For a chart whose reflectances you measured, and a measured light, add `--chart patches.csv --light light.csv --light-row 2`. The patch file has one row per patch with `patch_name`, `chart_row`, `chart_col` (from 0) and one column per wavelength in nm, in percent or 0–1; the light file has wavelength columns and one row per measurement. `--lux` prints the `--luminance-constant` that makes `--normalize luminance` correct for this camera and lens.

As a guide, a mean ΔE00 near 1–2 is as good as a 3 × 3 matrix gets; above 4, look for a second light, glare on the chart or the wrong illuminant. The tool estimates the glare and prints the white balance to fuse with for this light.

### Several brackets: ND filters, occluders and masks

Use `--groups` with a JSON manifest for more than one bracket: an ND-filtered bracket for the sun, a bracket with the sun blocked by a hand, or any change that makes only part of a bracket useful. The simplest ND job needs no masks:

```json
{
  "groups": [
    {"name": "plain", "frames": ["plain-1.CR3", "plain-2.CR3", "plain-3.CR3"]},
    {"name": "nd", "frames": ["nd-1.CR3", "nd-2.CR3", "nd-3.CR3"], "ev": "auto"}
  ]
}
```

The ND bracket's strength is measured against the plain bracket, and its frames fill only what the plain bracket clipped. The fuller example below combines a blocked bracket, an open bracket and a filtered view. All frames share the camera's active Bayer grid. Mask images match the upright output. Masks in the sensor's rows and columns, as earlier versions needed, still work when the image was turned by 90°, because their size tells them apart; for a camera held upside down, turn them or pass `--orientation sensor`. A nonzero grayscale or RGB sample selects the site. Missing masks select the whole grid. Paths in the manifest are relative to its directory. A `chart` entry, which the Mac app writes for its colour check, does not affect the result.

```json
{
  "groups": [
    {
      "name": "blocked",
      "frames": ["blocked-1.dng", "blocked-2.dng"],
      "valid_mask": "outside-blocker.png"
    },
    {
      "name": "open",
      "frames": ["open-1.dng", "open-2.dng"],
      "valid_mask": "reliable-open-samples.png",
      "contribution_mask": "blocker-and-support.png"
    },
    {
      "name": "filtered",
      "frames": ["nd-1.dng", "nd-2.dng"],
      "valid_mask": "filter-coverage.png",
      "contribution_mask": "highlight-patch.png",
      "ev": [9.7, 9.8, 9.9]
    }
  ]
}
```

```sh
rawfuse --groups brackets.json --aux --write-cfa fused-cfa.exr -o fused.exr
```

- `valid_mask` excludes occlusion, flare, unfiltered lenses and other unreliable samples from measurement and calibration. In the example, `outside-blocker.png` selects the usable area and `blocker-and-support.png` selects the area to replace. An area can be invalid in every group.
- At each Bayer site, a clean measurement wins over a sample adjacent to saturation, which wins over a clipping lower bound; between two lower bounds the higher bound is kept. A later group fills every valid site that earlier groups measured worse. With a `contribution_mask` it also replaces equal-quality samples inside the mask. These are binary selections, with ordinary demosaic interpolation at boundaries, unless a mask has grey.
- Grey in a `valid_mask` or `contribution_mask` is strength: white uses the group fully, black not at all, and mid grey mixes it evenly with the others. Values count as they are in the file, without a gamma curve. Every value but 0 still counts as valid, so keep grey clear of the blocker. A soft edge on a blocked bracket lets the sun's rays, which only the open bracket has, run out softly. Only measurements blend: where one group has a clipping bound or nothing, the other is used as it is. Pixels that a group covers only partly are left out of the offset match. A mask with a single value besides 0 is a plain selection, whatever the value, and so are the other two masks.
- Later groups are offset-matched to what earlier groups recorded. With the sun in view, an open bracket carries a veil of glare that a blocked bracket does not; its samples would paste a bright patch in place of the blocker. rawfuse measures the difference where both brackets are precise, interpolates it smoothly into the replaced area and subtracts it. A change of the scene itself, such as a sky that got brighter, is told apart from glare, and where glare is nearly all of the signal the remaining colour is pulled towards grey instead of turning into rainbow streaks. Set `"match": "none"` on a group to keep its values as recorded. Glare structure that exists only inside the replaced area (a diffraction spike running along a stick that points at the sun) cannot be measured; move the blocker between two blocked brackets to avoid it.
- A measurement more than 10% below an earlier group's clipping bound contradicts it and is flagged `INCONSISTENT`. Inside a contribution mask the later measurement is used, because blocked and open brackets legitimately see different glare. A filling group keeps the bound, and with it the other colours of that spot, so that a cloud that moved between the brackets does not turn green; if the group confirms the clipping in at least one colour, it supplies all of them.
- `ev` is optional attenuation in stops. Give a neutral number, an RGB array, or `"auto"`. Auto compares valid samples against the first group or the unattenuated group named by `calibration_reference`; it needs 2,000 distinct sites per colour (repeated frames of one site count once) that the reference measures with an SNR of at least 10 and an attenuated frame records with a predicted SNR of at least 5, and otherwise fails with the exposure gap between the brackets. With the sun in view, calibrate against the open bracket rather than a blocked one: the filtered bracket's glare is attenuated with the sun, so it matches the open bracket's. Give the filtered group a `valid_mask` covering only what the filter covers; a filter smaller than a fisheye's field of view, its mount, or a cloth around it otherwise bias the measurement. An optional `calibration_mask` limits the overlap independently of the insertion patch. Supplying a calibration region or reference with manual EV checks that value against the captures. A masked lens stays excluded.
- `drift_mask` marks sites that the group's frames record without the attenuation, such as the unfiltered lens of a dual-fisheye camera. They are compared against the reference to measure scene change between the brackets. Drift above 0.2 EV warns with automatic `ev` and fails with a manual `ev`, unless `--allow-scene-drift` is given.
- The first group supplies the reference metadata, white balance and geometric-mean exposure scale. The JSON report lists each group's source ID and selected-site counts. With `--flags`, the EXR stores a UINT `source` channel. IDs start at 1 in manifest order, 0 means no group, and 65535 means grey in a mask, repair, highlight reconstruction or demosaicing combined groups. Repairs retain donor provenance and quality flags. The optional CFA EXR records source IDs before any repair.
- Where no group is valid, the output has `missing` and `uncovered` (bit 8) flags and a value of zero, or the requested `--floor`. An eligible clipped site is reported as a lower bound. A halo the open bracket clips is filled by a later filtered group that is valid there; to leave it unresolved, exclude it from every group's validity mask.

The same manifest applies to a single fisheye or a packed multi-view frame. For example, make the filtered group's validity mask zero on the unfiltered half of a dual-fisheye image, and give that half as its `drift_mask`.

Read `flags` and `source` as UINT channels. OpenImageIO normalizes integer values
when converting them to float, so a whole-image float read must not be cast back
to integers to interpret these fields. Request the native `uint` type instead, for
example by passing `"uint"` as the format to OpenImageIO's `ImageInput.read_image`.

Run `rawfuse --help` for all switches. The [algorithm and output reference](docs/ALGORITHM.md) describes the processing steps, output schema and known limits.

DNG `CFAPattern` entries are colour codes. `CFAPlaneColor` assigns those colours to
planes, and the per-plane colour metadata is mapped to RGB, including white balance,
noise and the rawtoaces metadata matrix. For DNGs with a non-RGB plane order, use
`--matrix auto` (the default), `metadata`, or a custom RGB-to-AP0 matrix. Forced
`adobe` mode rejects that layout because LibRaw assumes green on plane 1 and can
supply a fallback identity matrix for those files.

## Build the documentation

```sh
python3 -m venv build-docs-env && build-docs-env/bin/pip install -r docs/requirements.txt
build-docs-env/bin/sphinx-build -W --keep-going docs build-site
open build-site/index.html
```

GitHub builds it on every push and publishes it from `main`. `docs/check.py` fails when an option, a brackets-file key or a flag is not documented.

## Licence

Apache License 2.0. See [LICENSE](LICENSE).
