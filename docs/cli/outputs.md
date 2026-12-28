# What it writes

## The image

An OpenEXR file with the channels `R`, `G` and `B`, ZIP-compressed, in the full size of the sensor's active area.

| | |
|---|---|
| Colours | linear ACES AP0, with matching `chromaticities`, or the camera's RGB with [`--space camera`](#opt-space) |
| Number format | 16-bit half floats when every value fits, up to 65,504. Otherwise 32-bit floats, as can happen with the sun in cd/m² |
| Values below zero | are kept. They are normal noise around black |
| Orientation | turned upright; viewers need not turn it again |

Half floats round by at most 0.05%, which is far below the noise, and take about a third of the space.

(extra-channels)=
## Extra channels

| Channel | Option | Type | Content |
|---|---|---|---|
| `flags` | `--flags` | 32-bit integer | what is special about the pixel, as bits. The table below lists them |
| `frames` | `--flags` | half | how many photos were merged |
| `source` | `--flags` | 32-bit integer | which bracket it came from: 1 for the first in the file. 0 is none and 65535 is several |
| `var.R`, `var.G`, `var.B` | `--variance` | 32-bit float | the variance of each value. The square root is its noise |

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

A pixel's flags include those of the neighbours that gave it its missing colours.

### Reading them in Python

OpenImageIO turns integers into fractions when asked for floats, so ask for the channel's own type:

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

The file also carries how it was made:

| Attribute | Content |
|---|---|
| `rawfuse:version` | the program's version. Its presence marks a file from rawfuse |
| `rawfuse:space` | `aces-ap0` or `camera` |
| `rawfuse:whiteBalance` | the multipliers used |
| `rawfuse:matrix`, `rawfuse:matrixMethod`, `rawfuse:illuminant` | the matrix, where it came from and for which light |
| `rawfuse:exposureReference` | the exposure that the value 1 stands for, in seconds at ISO 100 |
| `rawfuse:referenceFNumber` | the aperture it is for |
| `rawfuse:orientation` | how the image was turned |
| `rawfuse:report` | the name of the report |
| `whiteLuminance` | the cd/m² of the value 1, when known |
| `capDate`, `expTime`, `isoSpeed`, `aperture` | when it was taken, and the equivalent exposure |

(the-report)=
## The report

`OUT.json` records everything that was measured and decided. In a project of the Mac app the same content is under `result`. Some useful parts:

| Key | Content |
|---|---|
| `command`, `working_directory` | how the program was called, to repeat it |
| `inputs` | for each photo: path, exposure, ISO, aperture, black and white level, noise and metadata |
| `groups` | for each bracket: filter strength, how each exposure step was measured, glare offset, and how many pixels it supplied |
| `white_balance`, `matrix` | what was used |
| `response` | the sensor's response, for [`--response`](#opt-response) on other brackets |
| `chromatic_aberration` | the lens's colour fringes, for [`--ca`](#opt-ca) on other images |
| `alignment` | how each photo moved, with `--align` |
| `merge` | shares of missing, clipped, moved and contradicting readings |
| `explain` | the pixels asked for with [`--explain`](#opt-explain) |
| `warnings` | the warnings, once more |

For example, the measured strength of a filter:

```bash
python3 -c 'import json; print(json.load(open("sunset.json"))["groups"][1]["ev"])'
```

The [algorithm reference](../ALGORITHM.md#outputs) describes every part in detail.
