# Output files

rawfuse writes an image and a report. This page describes both.

## The image

The image is an [OpenEXR](https://openexr.com/en/latest/TechnicalIntroduction.html) file with the channels `R`, `G` and `B`, compressed with ZIP (lossless) unless you choose [`--compression none`](options.md#opt-compression). It has the full size of the sensor's active area, which can be slightly larger than the camera's JPEG files.

| | |
|---|---|
| Colours | linear ACES AP0, with matching `chromaticities`, or the camera's RGB with [`--space camera`](#opt-space) |
| Number format | 16-bit [half floats](https://en.wikipedia.org/wiki/Half-precision_floating-point_format) when RGB fits in ±65,504. A larger magnitude or a positive [`--floor`](#opt-floor) below 2⁻¹⁴ selects 32-bit floats |
| Values below zero | Kept by default. Noise around black makes some values slightly negative |
| Orientation | Upright by default. [`--orientation sensor`](#opt-orientation) preserves sensor order |

For normal half floats the relative rounding error is at most about 0.05%. Below 2⁻¹⁴ in magnitude the spacing is fixed at 2⁻²⁴, so very small values can round to zero. Check `pixel_type` in the report for the format actually written.

(extra-channels)=
## Extra channels

| Channel | Option | Type | Content |
|---|---|---|---|
| `flags` | `--flags` | 32-bit unsigned integer | a bit field. The table below lists the bits |
| `frames` | `--flags` | half float | the largest frame count among the sensor readings that contributed to this pixel |
| `source` | `--flags` | 32-bit unsigned integer | the bracket that supplied the pixel: 1 is the first bracket, 2 the second and so on. 0 means none, and 65535 means several |
| `var.R`, `var.G`, `var.B` | `--variance` | 32-bit float | the [variance](https://en.wikipedia.org/wiki/Variance) of the noise in each value. Its square root is the standard deviation |

(flag-bits)=
### Flags

| Bit | Name | Meaning |
|---|---|---|
| 0 | `LOWER_BOUND` | clipped everywhere: the true value is this or higher |
| 1 | `FROM_ND` | measured through a filter |
| 2 | `MOVING` | something moved or flickered, and photos that disagree were left out |
| 3 | `FILLED` | computed from neighbours |
| 4 | `MISSING` | no photo measured it |
| 5 | `INCONSISTENT` | contradicts another photo or bracket |
| 6 | `FLOORED` | raised to [`--floor`](#opt-floor) |
| 7 | `ADJACENT_CLIP_FALLBACK` | only readings beside clipped pixels |
| 8 | `UNCOVERED` | outside every mask |
| 9 | `RECONSTRUCTED` | the colour of a clipped spot was estimated |
| 10 | `EDGE_RATIO` | on a steep edge, colour found by ratio |

Flags include readings used in repair, highlight reconstruction and interpolation. A single clipped sensor site can therefore mark several output pixels. The [diagnostic mosaic](#opt-write-cfa) shows the flags before those operations.

### Reading them in Python

First save `fused.exr` with `--flags` or `--aux`. OpenImageIO normally maps integer channels to floats between 0 and 1. Request `uint` for `flags` and `source` so you can test individual bits and read group IDs. This example uses OpenImageIO's [Python module](https://openimageio.readthedocs.io/en/latest/pythonbindings.html).

```python
import OpenImageIO as oiio

image = oiio.ImageInput.open("fused.exr")
if not image:
    raise OSError(oiio.geterror())
try:
    channels = image.spec().channelnames
    if "flags" not in channels:
        raise ValueError("Fuse again with --flags or --aux")
    i = channels.index("flags")
    flags = image.read_image(0, 0, i, i + 1, "uint")
    if flags is None:
        raise OSError(image.geterror())
finally:
    image.close()
clipped = (flags[..., 0] & 1) != 0
print(f"{clipped.mean():.4%} of pixels have the LOWER_BOUND flag")
```

## The header

The header of the EXR file records how the image was made. Attributes that do not start with `rawfuse:` are [standard OpenEXR attributes](https://openexr.com/en/latest/StandardAttributes.html):

| Attribute | Content |
|---|---|
| `rawfuse:version` | the program's version. Its presence marks a file from rawfuse |
| `rawfuse:space` | `aces-ap0` or `camera` |
| `rawfuse:whiteBalance` | the multipliers used |
| `rawfuse:matrix`, `rawfuse:matrixMethod`, `rawfuse:illuminant` | the matrix, where it came from and for which light |
| `rawfuse:exposureReference` | the factor by which the light per second was multiplied. With the default brightness, this is the first bracket's geometric mean effective exposure in seconds at ISO 100. With `--normalize none` it is 1, and with `custom:K` it is K times the square of the reference aperture |
| `rawfuse:referenceFNumber` | the f-number to which the exposures refer. 1 if no photo records one |
| `rawfuse:orientation` | how the image was turned |
| `rawfuse:report` | the report file name, without its directory. In the Mac app this names the project |
| `whiteLuminance` | the cd/m² of the value 1, when known |
| `capDate` | when the reference photo was taken, if known |
| `expTime`, `isoSpeed`, `aperture` | the exposure that the image corresponds to: the middle exposure time at ISO 100 and the reference aperture. Only with `--normalize geomean` |

(the-report)=
## The report

The command line writes `OUT.json` beside `OUT.exr` unless [`--report`](#opt-report) gives another path. In the Mac app the report is under `result` in `OUT.project.json`. Before sharing either file, check for private details such as file paths, capture dates and embedded DNG XMP.

| Key | Content |
|---|---|
| `command`, `working_directory` | the command line and the folder in which it was run, so that you can repeat it. In a project of the Mac app, the folder is given relative to the project's folder |
| `inputs` | for each photo: path, exposure, ISO, aperture, black and white level, noise and metadata |
| `groups` | for each bracket: filter strength, how each exposure step was measured, glare offset, and how many pixels it supplied |
| `white_balance`, `matrix` | what was used |
| `reference_f_number`, `reference_f_number_known` | the reference aperture and whether it came from the photos or `--f-number`. When unknown, the calculation assumes f/1 |
| `response` | the sensor's response, for [`--response`](#opt-response) on other brackets |
| `chromatic_aberration` | the lens's colour fringes, for [`--ca`](#opt-ca) on other images |
| `alignment` | how each photo moved, with `--align` |
| `merge` | shares of missing, clipped, moved and contradicting readings |
| `explain` | the pixels asked for with [`--explain`](#opt-explain) |
| `warnings` | the warnings that were printed |

For example, the measured strength of a filter:

```bash
python3 -c 'import json; print(json.load(open("sunset.json"))["groups"][1]["ev"])'
```

The [algorithm reference](../ALGORITHM.md#outputs) gives more detail on the files and [limits of the noise estimates](../ALGORITHM.md#known-limits).
