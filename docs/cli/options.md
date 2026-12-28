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

Replace files that already exist. Without it the program stops before doing any work.

(opt-orientation)=
### `--orientation auto|sensor`

**`auto`** turns the image upright as the camera recorded it. `sensor` keeps the sensor's rows and columns. All pixel positions you give or get, as for `--explain`, follow the finished image. If the photos disagree, the first one decides.

(opt-flags)=
### `--flags`

Add channels that say, for each pixel, what is special about it, how many photos were merged and which bracket it came from. [The channels](outputs.md#extra-channels) take little space.

(opt-variance)=
### `--variance`

Add the noise variance of each colour, for denoising and measuring. The file can get several times larger. The image itself stays the same.

(opt-aux)=
### `--aux`

Both `--flags` and `--variance`.

(opt-write-cfa)=
### `--write-cfa PATH`

Also write the merged mosaic, before highlights are estimated and gaps filled, as a second EXR. One channel, always in the sensor's rows and columns. For diagnosis.

## Colour

(opt-space)=
### `--space aces|camera`

**`aces`** writes linear ACES AP0 (ACES2065-1). `camera` writes the camera's own linear RGB without white balance or matrix, and records both in the file's header.

(opt-wb)=
### `--wb METHOD`

What should come out white.

| Value | White is |
|---|---|
| **`median`** | the median of what the camera chose for the first bracket's photos |
| `reference` | what it chose for the reference photo |
| `frame:N` | what it chose for photo number N, counted from 1 in the order you gave them |
| `custom:R,G,B` | whatever these three multipliers make equal, such as `custom:2.02,1,1.47` |
| `illuminant:NAME` | a white object under that light: daylight such as `D55`, a temperature such as `3200K`, or an illuminant from rawtoaces' database |

Use `custom` or `illuminant` for several images that must match. The [colour chart tool](colorchecker.md) prints the multipliers for the light it sees.

(opt-matrix)=
### `--matrix METHOD`

How the camera's colours become ACES.

| Value | Matrix |
|---|---|
| **`auto`** | `spectral` when the database has the camera, otherwise `metadata` |
| `spectral` | computed from the camera's measured sensitivities and the light |
| `metadata` | from the DNG's colour matrices, or LibRaw's matrix for other files |
| `adobe` | LibRaw's matrix |
| `custom:FILE` | nine numbers in a text file, row by row, from camera RGB to AP0 |

On a chart in five different lights, `spectral` was closer than `metadata` in all of them. [Installing the database](#camera-data) explains where it must be.

(opt-normalize)=
### `--normalize geomean|none|luminance`

What the value 1 means.

| Value | A white object has the value 1 when it |
|---|---|
| **`geomean`** | just reaches the sensor's limit at the first bracket's average exposure (the geometric mean) |
| `none` | just reaches the limit in one second at ISO 100 and the first bracket's aperture |
| `luminance` | has 1 cd/m² |

The three differ only by a factor. rawtoaces itself multiplies its images by 6; to compare them, use `rawtoaces --headroom 1`.

(opt-luminance-constant)=
### `--luminance-constant C`

The factor between the camera's readings and cd/m². The nominal value is **1.2**, which can be half a stop or more off for a real camera and lens. [Luminance in cd/m²](../guides/luminance.md) shows how to measure it. With any `--normalize`, giving the constant also records the cd/m² of the value 1 in the file.

(opt-f-number)=
### `--f-number N`

The aperture of photos that do not record one, as from a manual lens. It matters for `--normalize luminance`, and when only some of the photos name an aperture.

(opt-floor)=
### `--floor F`

Raise every value below F to F. F must be positive. Off by default: values at or slightly below zero are normal noise in the dark, and removing them brightens the shadows. Use it for programs that take logarithms.

## Exposure and noise

(opt-exposures)=
### `--exposures measured|exif`

**`measured`** finds the real steps between the photos by comparing them, and corrects a shutter that exposes one edge longer. `exif` believes the times in the files. Use it when the light changed steadily during the bracket, because that is measured as exposure too.

(opt-response)=
### `--response auto|linear|REPORT.json`

**`auto`** measures how straight the sensor's response is and corrects it when the photos show it clearly. `linear` leaves it alone. A report or project of another bracket from the same camera and ISO supplies what was measured there, for scenes with moving water or leaves that cannot show it.

(opt-saturation)=
### `--saturation auto|metadata|DN`

The raw value at which the sensor is full. Some cameras fill up earlier than their files say. **`auto`** finds this in the bracket. `metadata` believes the file. A number sets it by hand, in raw units.

(opt-low)=
### `--low F`

The lower end of the range in which a reading counts as good, as a share of the sensor's range. Default **0.0083**.

(opt-high)=
### `--high F`

The upper end of that range. Default **0.88**. Brighter readings are used only when there is nothing better.

(opt-clip-margin)=
### `--clip-margin F`

How far below the limit a reading already counts as clipped, as a share of the range. Default **0.001**.

(opt-clip-dilate)=
### `--clip-dilate N`

How many pixels around a clipped one are distrusted, because charge spills over. Default **1**.

(opt-noise)=
### `--noise auto|S,O`

The noise model. **`auto`** uses the one in the DNG, or measures it from the photos. Two numbers set it: shot noise S and read noise O, for signals between 0 and 1. The variance is then S × signal + O. A single photo without a profile gets a generic model and a warning.

## Movement

(opt-reference)=
### `--reference auto|N`

The photo that decides where something moved, and the one others are aligned to. **`auto`** takes the one with the most usable pixels. N counts from 1 in the first bracket.

(opt-align)=
### `--align off|report|apply`

**`off`** expects a tripod. `apply` measures how the camera moved between the photos and follows it while merging. `report` only measures, and warns when a photo moved by more than half a pixel. See [Hand-held brackets](../guides/hand-held.md).

(opt-no-deghost)=
### `--no-deghost`

Do not look for things that moved. All photos are then merged everywhere, and moving things appear doubled.

(opt-deghost-ev)=
### `--deghost-ev EV`

How much a photo may differ from the reference before it counts as movement there, in stops. Default **1**. Lower finds more movement, but also mistakes noise for it.

(opt-consistency)=
### `--consistency auto|on|off`

What to do where the reference photo is clipped and the others disagree, as around flickering lamps. `on` drops the readings that contradict the longest usable one. **`auto`** is on together with `--align apply` and off otherwise.

## Faulty pixels and dark signal

(opt-bad-pixels)=
### `--bad-pixels dng|none|FILE`

**`dng`** uses the list of faulty pixels in a DNG. `none` ignores it. A text file gives your own list, one pixel per line: `col row`, and optionally a Unix time from which on it is faulty. Positions count from 0 in the sensor's rows and columns.

(opt-camera-timezone)=
### `--camera-timezone +HH:MM`

The time zone of the camera's clock, for dated entries in such a list when the files do not say.

(opt-dark-model)=
### `--dark-model CSV`

Corrects pixels that glow by themselves in long exposures. The CSV has the columns `row,col,offset_dn,rate_dn_per_s`, in the sensor's rows and columns and raw units. How strongly it applies is fitted for each bracket.

(opt-dark-model-error)=
### `--dark-model-error F`

The least error assumed for that model, as a share. Default **0.10**.

## Lens

(opt-vignette)=
### `--vignette dng|none|FILE`

Correct the darkening towards the edges. **`dng`** applies the gain maps in a DNG, if there are any. `none` skips them. An EXR file gives your own flat field, with one gain per sensor pixel or three RGB gains.

(opt-ca)=
### `--ca auto|off|REPORT.json`

Colour fringes: a lens images red and blue at a slightly different size than green. **`auto`** measures this in the image and removes it, for each lens of a dual fisheye by itself. `off` leaves it. A report or project of another image from the same lens, focus and aperture supplies its measurement, for scenes with too little detail.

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
| **`reconstruct`** | the colour of their rim, at least as bright as is certain |
| `neutral` | a neutral colour at the brightest value that is certain |
| `bound` | the least value that is certain for each colour, which usually looks magenta |

```{figure} ../img/highlights.webp
:alt: The sun with the three settings

A clipped sun, enlarged and darkened. None of the three knows how bright it really was; that takes [a dark filter](../guides/sun-nd.md).
```

(opt-demosaic)=
### `--demosaic bilinear|mhc|splat`

How each pixel gets the two colours it did not measure.

| Value | |
|---|---|
| **`bilinear`** | the mean of the nearest neighbours |
| `mhc` | also uses the detail of the other colours. Sharper, and fewer false colours in leaves |
| `splat` | merges all three colours at every pixel from all photos. For hand-held brackets, where the photos complement each other. Needs about twice the memory |

(opt-edges)=
### `--edges ratio|linear`

How colours are found on steep edges, such as the rim of the sun. **`ratio`** compares brightness ratios, which keeps the colour right. `linear` takes the plain mean everywhere.

## Several brackets

(opt-allow-scene-drift)=
### `--allow-scene-drift`

Go on when the light changed by more than 0.2 stops between the brackets. Only for brackets with a typed `ev` and a [`drift_mask`](groups.md#drift_mask); otherwise it is an error.

## Looking inside

(opt-explain)=
### `--explain ROW,COL`

Print how one pixel got its value, from the raw numbers to the result. Rows and columns count from 0 at the top left of the finished image. Give it several times for several pixels. [Finding out why a pixel looks odd](../guides/odd-pixel.md) reads an example.

(opt-verbose)=
### `-v`

Also list each photo as it is read.

(opt-quiet)=
### `-q`, `--quiet`

Print only warnings and errors.

(opt-threads)=
### `--threads N`

How many processor threads to use. Default: all.

(opt-help)=
### `-h`, `--help`

Print the short list of options. Works only alone.

(opt-version)=
### `--version`

Print the version. Works only alone.
