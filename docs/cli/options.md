# Options

Every option of `rawfuse`, grouped by what it does. The value in **bold** is used when you leave the option out. `rawfuse --help` prints a short list.

## Input and output

(opt-groups)=
### `--groups FILE`

Read the photos from a [brackets file](groups.md) instead of the command line. It names several brackets with their masks and filters. A project of the Mac app works too.

(opt-output)=
### `-o`, `--output PATH`

The EXR file to write. Required.

(opt-report)=
### `--report PATH`

Where to write the [JSON report](outputs.md#the-report). Default: beside the image under the same name, **`OUT.json`**.

(opt-force)=
### `--force`

Replace existing regular output files. Input paths remain protected, including reports read by `--response` and `--ca`. The output directory must already exist.

(opt-orientation)=
### `--orientation auto|sensor`

**`auto`** turns the image upright as the camera recorded it. `sensor` keeps the sensor's rows and columns. The positions for `--explain` and the size of the masks refer to the finished image. The positions in a `--bad-pixels` list and a `--dark-model` always refer to the sensor's rows and columns. If the photos record different orientations, the first one decides.

(opt-flags)=
### `--flags`

Add three channels to the EXR file: `flags` marks pixels that were clipped, moved, repaired and so on, `frames` is the number of photos merged, and `source` is the bracket that supplied the pixel. [These channels](outputs.md#extra-channels) take little space.

(opt-variance)=
### `--variance`

Add the channels `var.R`, `var.G` and `var.B` with the [variance](https://en.wikipedia.org/wiki/Variance) of the noise in each pixel, for denoising and measuring. The file can become several times larger. The image itself stays the same.

(opt-aux)=
### `--aux`

Both `--flags` and `--variance`.

(opt-compression)=
### `--compression zip|none`

**`zip`** packs the image without loss. `none` writes it faster, but the file becomes two or more times larger. The pixels are the same.

(opt-write-cfa)=
### `--write-cfa PATH`

Also write the merged mosaic as a second EXR file, for diagnosis. It is written after the flat field, but before clipped highlights are estimated and gaps are filled. The channel `Y` holds the light per second. `var`, `flags` and, if recorded, `source` hold the variance, the flags and the bracket. The image is always in the sensor's rows and columns.

## Colour

(opt-space)=
### `--space aces|camera`

**`aces`** writes linear ACES AP0 (ACES2065-1). `camera` writes the camera's own linear RGB without white balance or matrix, and records the multipliers and, when available, the matrix in the header.

(opt-wb)=
### `--wb METHOD`

The [white balance](https://en.wikipedia.org/wiki/Color_balance).

| Value | The white balance is |
|---|---|
| **`median`** | the median of the white balances recorded in the first bracket's photos |
| `reference` | the one recorded in the [reference photo](#opt-reference) |
| `frame:N` | the one recorded in photo number N of the first bracket, counted from 1 in the order you gave the photos |
| `custom:R,G,B` | these three factors for red, green and blue, such as `custom:2.02,1,1.47` |
| `illuminant:NAME` | calculated so that a white object in this light is neutral: daylight such as `D55`, a [colour temperature](https://en.wikipedia.org/wiki/Color_temperature) such as `3200K`, or an illuminant from the database of rawtoaces |

Use `custom` or `illuminant` for several images that must match. The [colour chart tool](colorchecker.md) prints the multipliers for the light it sees.

(opt-matrix)=
### `--matrix METHOD`

The 3 × 3 matrix that converts the white-balanced camera RGB to ACES AP0.

| Value | Matrix |
|---|---|
| **`auto`** | `spectral` when the database has the camera, otherwise `metadata` |
| `spectral` | computed from the camera's measured sensitivities and the light |
| `metadata` | from the DNG's colour matrices, or LibRaw's matrix for other files |
| `adobe` | LibRaw's matrix |
| `custom:FILE` | nine numbers in a text file, row by row, from camera RGB to AP0 |

In a test with a Canon EOS R6 and a SpyderCheckr 24 chart under five different lights, `spectral` was more accurate than `metadata` every time. In direct sun, for example, the mean [colour difference ΔE00](https://en.wikipedia.org/wiki/Color_difference) was 1.6 instead of 2.2. [Installing the database](#camera-data) explains where it must be.

(opt-normalize)=
### `--normalize geomean|none|luminance|custom:K`

What the value 1 stands for in the file.

| Value | The value 1 stands for |
|---|---|
| **`geomean`** | a white object that just reaches the clipping level at the middle exposure of the first bracket (the [geometric mean](https://en.wikipedia.org/wiki/Geometric_mean) of its exposures) |
| `none` | a white object that just reaches the clipping level in one second at ISO 100 and the first known aperture of the first bracket |
| `luminance` | a [luminance](https://en.wikipedia.org/wiki/Luminance) of 1 cd/m². Needs `--space aces` and a known aperture ([`--f-number`](#opt-f-number)) |
| `custom:K` | a white object that reflects all the light it gets, in the light for which you measured K on a [colour chart](../guides/colour-chart.md#use-the-brightness). For example, `custom:0.01339` |

K is the output for a reading of 1 per second at ISO 100 and f/1. It belongs to a light, a camera and a lens. The exposure times, the ISO and the aperture of a bracket do not change it. If the lens does not report its aperture, rawfuse calculates with f/1, so use the same aperture for all brackets that share a number.

All four differ only by a constant factor. rawtoaces multiplies its images by a headroom factor of 6 by default. To get the same scale from it as from `geomean` with a single photo, use `rawtoaces --headroom 1`.

(opt-luminance-constant)=
### `--luminance-constant C`

The constant C in: luminance = C · N² · reading per second at ISO 100, where N is the f-number. The nominal value is **1.2**, from ISO 12232. It can be wrong by half a stop or more for a real camera and lens. [Luminance in cd/m²](../guides/luminance.md) shows how to measure it. If you give the constant, the file's header also records in `whiteLuminance` how many cd/m² the value 1 stands for, whatever `--normalize` is. Needs `--space aces`.

(opt-f-number)=
### `--f-number N`

The aperture of photos that do not record one, as from a manual lens. `--normalize luminance` and `--luminance-constant` need it if no photo of the first bracket records an aperture. It also matters if only some of the photos record one, because exposures are corrected for the aperture.

(opt-floor)=
### `--floor F`

Raise every value below F to F. F must be positive. This is off by default: in dark areas, noise makes some values zero or slightly negative, and raising them would brighten the shadows on average. Use it for programs that cannot handle such values, for example because they compute logarithms.

## Exposure and noise

(opt-exposures)=
### `--exposures measured|exif`

**`measured`** finds the real steps between the photos by comparing them, and corrects a shutter that exposes one edge longer. `exif` uses the exposure times recorded in the files. If the light changed steadily during the bracket, `measured` counts this change as part of the exposures. The photos then still match each other, so keep it unless you want to compare with the recorded times.

(opt-response)=
### `--response auto|linear|REPORT.json`

Real sensors are not perfectly linear: in bright tones, many read a few percent too high or too low. **`auto`** measures this deviation from the photos and corrects it if the measurement is reliable. `linear` corrects nothing. The path of a report or project uses the deviation measured in another bracket from the same camera at the same ISO. This helps with scenes full of moving water or leaves, in which it cannot be measured. Supply a `.json` file with at least one applied response fit. For an ISO missing from that report, rawfuse warns and assumes a linear response.

(opt-saturation)=
### `--saturation auto|metadata|DN`

The raw value at which the sensor clips. Some cameras clip at a lower value than their files say. **`auto`** finds the value in the photos of the bracket. `metadata` uses the one in the file. A number sets it directly, in the units of the raw file (DN, digital numbers), for example `15800` for a 14-bit camera.

(opt-low)=
### `--low F`

The lowest reading that is used normally in the merge, as a share of the sensor's range from black (0) to clipping (1). Darker readings are mostly noise. Default **0.0083**, which is 0.83%. The two cutoffs must satisfy `0 ≤ low < high ≤ 1`.

(opt-high)=
### `--high F`

The highest reading that is used normally in the merge, as a share of the sensor's range. Brighter readings, close to clipping, are used only if no other photo has a usable reading. Default **0.88**, which is 88%.

(opt-clip-margin)=
### `--clip-margin F`

Readings that are closer to the clipping level than this count as clipped. Use a fraction from 0 up to but excluding 1. The default is **0.001**, or 0.1%.

(opt-clip-dilate)=
### `--clip-dilate N`

How many pixels around a clipped pixel are not used either, because charge can spill over from a full pixel to its neighbours ([blooming](https://en.wikipedia.org/wiki/Charge-coupled_device#Blooming)). Use an integer from 0 to 65,535. The default is **1**.

(opt-noise)=
### `--noise auto|S,O`

The noise model, which sets the weight of each photo in the merge. The variance of a reading x, as a share of the sensor's range from 0 to 1, is S · x + O. S describes the [shot noise](https://en.wikipedia.org/wiki/Shot_noise) and O the read noise. **`auto`** takes both from the DNG file, or measures them from the photos if the file has none. If you give two numbers, they are S and O, for example `--noise 9.8e-06,5.9e-09`. Both coefficients must be nonnegative, with at least one positive. A single photo without a noise profile gets a generic model and a warning.

## Movement

(opt-reference)=
### `--reference auto|N`

The reference photo. Where something moved, only photos that agree with it are used, and `--align` aligns the others to it. **`auto`** takes the photo with the most usable 2 × 2 sensor blocks. N is the number of a photo in the first bracket, counted from 1 in the order you gave the photos.

(opt-align)=
### `--align off|report|apply`

**`off`** merges the photos without aligning them, for brackets from a tripod. `apply` measures how the camera moved between the photos and aligns them while merging. `report` only measures, and warns when a photo moved by more than half a pixel. See [Hand-held brackets](../guides/hand-held.md).

(opt-no-deghost)=
### `--no-deghost`

Disable motion rejection. Moving objects may appear doubled. Clipping, masks, faulty pixels and the clipping bounds checked by [`--consistency`](#opt-consistency) can still exclude readings.

(opt-deghost-ev)=
### `--deghost-ev EV`

How much a photo may differ from the reference photo before the difference counts as movement, in stops. Default **1**, a factor of two. Use a nonnegative value. The comparison uses 2 × 2 sensor blocks and requires at least three photos in the bracket. With two photos, a moving object can appear twice without a `MOVING` flag. A lower value finds more movement, but in dark areas it also mistakes noise for movement.

(opt-consistency)=
### `--consistency auto|on|off`

What to do where the reference photo is clipped, so that movement cannot be found by comparing with it. This happens, for example, around flickering lamps. `on` compares the remaining photos with the longest one that is usable there, and leaves out those that contradict it. `off` uses them all. **`auto`** means `on` together with `--align apply`, and `off` otherwise.

## Faulty pixels and dark signal

(opt-bad-pixels)=
### `--bad-pixels dng|none|FILE`

**`dng`** uses the list of faulty pixels in a DNG. `none` ignores it. A text file gives your own list, with one pixel per line: `col row`, separated by a space, and optionally the time since when it is faulty, as a [Unix time](https://en.wikipedia.org/wiki/Unix_time) in seconds. Columns and rows count from 0 at the top left of the active area in sensor order, before the image is turned upright. Note that the column comes first here, unlike in `--explain`.

(opt-camera-timezone)=
### `--camera-timezone +HH:MM`

Give the UTC offset of the camera clock at capture, for example `+10:00` or `-05:00`. The DNG's EXIF offset takes priority. If rawfuse cannot determine the capture time in UTC, it applies every dated entry and warns.

(opt-dark-model)=
### `--dark-model CSV`

Corrects hot pixels, which have a signal even without light that grows with the exposure time ([dark current](https://en.wikipedia.org/wiki/Dark_current_(physics))). The CSV file has the columns `row,col,offset_dn,rate_dn_per_s`: the zero-based position in the active area in sensor order, a constant offset in raw units (DN) and a rate in DN per second. rawfuse scales offset and rate to fit each bracket, because the dark current depends on the temperature.

(opt-dark-model-error)=
### `--dark-model-error F`

The smallest error that is assumed for the dark model, as a share of the correction. Default **0.10**, which is 10%.

## Lens

(opt-vignette)=
### `--vignette dng|none|FILE`

Correct the [vignetting](https://en.wikipedia.org/wiki/Vignetting), the darkening of the image towards its edges. **`dng`** applies the gain maps in a DNG file, if there are any. `none` ignores them. An EXR file of the size of the image gives your own [flat field](https://en.wikipedia.org/wiki/Flat-field_correction). Its values are the factors by which the readings are multiplied: one channel with a gain for each sensor pixel, or three channels with the gains for red, green and blue.

(opt-ca)=
### `--ca auto|off|REPORT.json`

Corrects the lens's lateral [chromatic aberration](https://en.wikipedia.org/wiki/Chromatic_aberration): a lens images red and blue at a slightly different size than green, which gives edges coloured fringes. **`auto`** measures this in the image and corrects it, separately for each lens of a dual-fisheye camera. `off` does not correct it. For scenes with too little detail, supply a `.json` report or project with a fit from the same camera model and sensor dimensions. Use the same lens, focus and aperture.

```{figure} ../img/fringes.webp
:alt: Leaves against the sky with and without correction

Leaves against the sky, enlarged. Left: `--ca off`. Middle: the default. Right: with `--demosaic mhc` as well.
```

## Highlights and detail

(opt-highlights)=
### `--highlights reconstruct|neutral|bound`

What to write where even the shortest photo was clipped.

| Value | Clipped pixels get |
|---|---|
| **`reconstruct`** | the colour of the unclipped pixels around them, and a brightness that is never below the clipping level |
| `neutral` | a neutral colour at the brightest value that is certain. Where only some colours were clipped, the result can look yellow |
| `bound` | for each colour, the lowest value it can have. This usually looks magenta, because green clips first and is therefore too low |

```{figure} ../img/highlights.webp
:alt: The sun with the three settings

A clipped sun, enlarged and darkened. None of the three knows how bright it really was; that takes [a dark filter](../guides/sun-nd.md).
```

(opt-demosaic)=
### `--demosaic bilinear|mhc|splat`

How each pixel gets the two colours it did not measure.

| Value | |
|---|---|
| **`bilinear`** | the mean of the nearest neighbours of each colour ([bilinear interpolation](https://en.wikipedia.org/wiki/Bilinear_interpolation)) |
| `mhc` | the [Malvar–He–Cutler method](https://www.ipol.im/pub/art/2011/g_mhcd/): like bilinear, but corrected with the detail of the other colours. Sharper, with fewer false colours in foliage |
| `splat` | merges all three colours at every pixel from all photos. For hand-held brackets, where the photos complement each other. Needs about twice the memory |

(opt-edges)=
### `--edges ratio|linear`

How the missing colours are calculated on steep edges, such as the rim of the sun. **`ratio`** averages the ratios between the colours instead of their values, so that the very bright side does not dominate and tint the edge. `linear` averages the values everywhere. It has no effect with `--demosaic splat`.

## Several brackets

(opt-allow-scene-drift)=
### `--allow-scene-drift`

If a bracket has a typed `ev` and a [`drift_mask`](groups.md#drift_mask), the program stops when the light changed by more than 0.2 stops between the brackets. With this option it goes on and only warns. The option can be used only if there is such a bracket.

## Looking inside

(opt-explain)=
### `--explain ROW,COL`

Write the calculation to standard output and the `explain` array in the report. It includes the final flags even without `--flags`. Rows and columns count from 0 at the top left of the finished image. Give it several times for several pixels. [Finding out why a pixel looks odd](../guides/odd-pixel.md) reads an example.

(opt-verbose)=
### `-v`

Also list each photo as it is read.

(opt-quiet)=
### `-q`, `--quiet`

Suppress progress on standard error, keeping warnings and errors. The output of `--explain` still goes to standard output.

(opt-threads)=
### `--threads N`

Limit the number of worker threads to an integer from 1 to 1,024. The default uses all logical cores.

(opt-help)=
### `-h`, `--help`

Print the short list of options. Use it without any other argument.

(opt-version)=
### `--version`

Print the version. Use it without any other argument.
