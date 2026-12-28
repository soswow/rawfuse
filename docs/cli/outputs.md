# Output files

rawfuse writes an image and a report. This page describes both.

## The image

The image is an [OpenEXR](https://openexr.com/en/latest/TechnicalIntroduction.html) file with the channels `R`, `G` and `B`, compressed with ZIP (lossless). It has the full size of the sensor's active area, which can be slightly larger than the camera's JPEG files.

| | |
|---|---|
| Colours | linear ACES AP0, with matching `chromaticities`, or the camera's RGB with [`--space camera`](#opt-space) |
| Number format | 16-bit [half floats](https://en.wikipedia.org/wiki/Half-precision_floating-point_format) if no value is above 65,504, the largest a half float can hold. Otherwise 32-bit floats, as can happen with the sun in cd/m² |
| Values below zero | Kept. Noise around black makes some values slightly negative |
| Orientation | Upright, so no viewer needs to turn it |

Half floats round each value by at most 0.05%, which is far below the noise. The file is about a third of the size of one with 32-bit floats.

(extra-channels)=
## Extra channels

| Channel | Option | Type | Content |
|---|---|---|---|
| `flags` | `--flags` | 32-bit unsigned integer | a bit field. The table below lists the bits |
| `frames` | `--flags` | half float | the number of photos merged for this pixel |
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

The flags of a pixel also include those of the neighbouring pixels from which its two missing colours were calculated. A single clipped sensor pixel therefore marks several pixels in the image.

### Reading them in Python

By default, OpenImageIO converts integer channels to floats between 0 and 1, which destroys the bits. Read the `flags` channel as `uint` instead. This example uses OpenImageIO's [Python module](https://openimageio.readthedocs.io/en/latest/pythonbindings.html):

```python
import OpenImageIO as oiio

image = oiio.ImageInput.open("fused.exr")
spec = image.spec()
i = spec.channelindex("flags")
flags = image.read_image(0, 0, i, i + 1, "uint")[..., 0]
clipped = (flags & 1) != 0
print(f"{clipped.mean():.4%} of the image is clipped")
```

## The header

The header of the EXR file records how the image was made. Attributes that do not start with `rawfuse:` are [standard OpenEXR attributes](https://openexr.com/en/latest/StandardAttributes.html):

| Attribute | Content |
|---|---|
| `rawfuse:version` | the program's version. Its presence marks a file from rawfuse |
| `rawfuse:space` | `aces-ap0` or `camera` |
| `rawfuse:whiteBalance` | the multipliers used |
| `rawfuse:matrix`, `rawfuse:matrixMethod`, `rawfuse:illuminant` | the matrix, where it came from and for which light |
| `rawfuse:exposureReference` | the factor by which the light per second was multiplied. With the default brightness, this is the bracket's middle exposure in seconds at ISO 100. With `--normalize none` it is 1 |
| `rawfuse:referenceFNumber` | the f-number to which the exposures refer. 1 if no photo records one |
| `rawfuse:orientation` | how the image was turned |
| `rawfuse:report` | the name of the report |
| `whiteLuminance` | the cd/m² of the value 1, when known |
| `capDate` | when the reference photo was taken |
| `expTime`, `isoSpeed`, `aperture` | the exposure that the image corresponds to: the middle exposure time at ISO 100 and the reference aperture. Only with `--normalize geomean` |

(the-report)=
## The report

`OUT.json` records everything that was measured and decided. In a project of the Mac app the same content is under `result`. Some useful parts:

| Key | Content |
|---|---|
| `command`, `working_directory` | the command line and the folder in which it was run, so that you can repeat it. In a project of the Mac app, the folder is given relative to the project's folder |
| `inputs` | for each photo: path, exposure, ISO, aperture, black and white level, noise and metadata |
| `groups` | for each bracket: filter strength, how each exposure step was measured, glare offset, and how many pixels it supplied |
| `white_balance`, `matrix` | what was used |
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

The [algorithm reference](../ALGORITHM.md#outputs) describes every part in detail.
