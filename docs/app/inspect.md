# Inspect

The Inspect panel answers three questions about a finished image. How was it made? What is the value of this pixel, and where does it come from? Which areas are not reliable? The panel opens automatically after a fuse. To inspect an image that you made earlier, open it with the **Open Image** button (⌘O).

```{figure} ../img/garden-result.webp
:alt: A result of three brackets in Inspect

An image fused from three brackets. The panel lists how many pixels each bracket supplied.
```

## Image

![The Image section](../img/p-inspect.webp){.panel}

These lines come from the report, which is in the project file or in the `.json` file beside the image. If there is neither, only *Colours* is shown.

**Colours**
: *ACES AP0, linear*, *Camera RGB, linear*, or *Unknown, shown as they are* for a file that rawfuse did not make.

**Camera**, **Made from**
: The camera, and how many photos in how many brackets.

**One line per bracket**
: The number of pixels that the bracket supplied, and their share of the image. For a filtered bracket, the line also shows the strength of the filter in stops for each colour, and the bracket it was measured against. An orange warning appears if the measured strength differs by more than 0.25 stops from this value in more than half of the image blocks that were compared. The usual reason is that the filter covers only part of the view. Mark that part as the *Usable area* of the bracket and fuse again.

**White balance**, **Matrix**, **Scale**
: The white balance multipliers, the source of the colour matrix and the brightness scale of the image. For example, *spectral, d55* means that the matrix was computed from the camera's measured spectral sensitivities for [D55](https://en.wikipedia.org/wiki/Standard_illuminant), a standard daylight.

**Colour fringes**
: How many pixels red and blue were displaced at the edge of the image by the lens's [chromatic aberration](https://en.wikipedia.org/wiki/Chromatic_aberration). This was corrected. *None that a lens curve fits* means that rawfuse could not measure a displacement that a lens would cause, and corrected nothing.

(app-pixel)=
## Pixel

Click a pixel in the image to read it.

![The values of one pixel](../img/p-pixel.webp){.panel}

**Value**
: The linear red, green and blue values in the file.

**Stops over 0.18**
: The same values, in stops above or below 0.18, the usual value of [middle grey](https://en.wikipedia.org/wiki/Middle_gray): 0 is middle grey, −1 is half as bright and +1 is twice as bright.

**Noise ±**
: The [standard deviation](https://en.wikipedia.org/wiki/Standard_deviation) of the noise in each value, in the same unit as the value. Shown only for files made with *Save noise too*.

**Luminance**
: The brightness of the spot in cd/m². Shown only when the image was fused with *Brightness* set to *cd/m²* or with a luminance constant. See [Luminance in cd/m²](../guides/luminance.md).

**From**
: The bracket that supplied the pixel, or *Several brackets* where they were mixed.

**Photos used**
: How many photos were merged for this pixel. Two of the three colours come from neighbouring pixels, so the number is the largest among the pixels that contributed.

**Flags**
: The [flags](#app-flags) of the pixel, such as *Clipped everywhere*, or *None*.

*From*, *Photos used* and *Flags* need a file made with *Save flags and sources too*.

(app-explain)=
## How this pixel was made

The **Explain This Pixel** button repeats the fuse and lists every step from the raw readings of each photo to the final value. The image is not changed. The app uses the brackets saved with the result, even if you have since edited the project. Older results that refer to a project without saving a copy of the brackets use the project's current brackets.

The app reads the photos, masks and other input files again. If you replaced a file, the explanation may differ from the original fuse. You can [move a project folder](projects.md#moving-a-project) with its contents.

```{figure} ../img/explain.webp
:alt: The steps behind one pixel

The table shows the pixel in every photo. *Weight* is each photo's share in the result.
```

The steps are: reading the pixel in every photo, the flat field and the colour fringes, the demosaic, the white balance, the matrix and the output scale. [Finding out why a pixel looks odd](../guides/odd-pixel.md) reads such a table line by line.

(app-flags)=
## Flags

![The list of flags](../img/p-flags.webp){.panel}

Tick a flag to tint its pixels in the image.

| Flag | What it means | What to do |
|---|---|---|
| Clipped everywhere: the value is a minimum | Even the shortest photo was too bright here. The true value is this or higher | Shoot shorter exposures, or a bracket [through a dark filter](../guides/sun-nd.md) |
| Measured through a filter | The value comes from a bracket with a dark filter | Nothing |
| Moved or flickered: disagreeing frames left out | The photos disagree here, usually because something moved. Only those that agree with the reference photo were used, so there is more noise | Nothing, if only moving things are tinted. If objects that cannot move are tinted too, the camera moved: set *Camera* to [*Hand-held*](../guides/hand-held.md) |
| Filled from neighbours | Computed from the pixels around it | Nothing for single pixels |
| No frame measured it | No photo has a usable reading here. The value was calculated from the neighbours, or is zero | For large areas, check that the usable areas of the masks leave no gap |
| Contradicts another frame or group | An earlier bracket was clipped here, so the true value must be at least its clipping level. A later bracket measured clearly less (more than 10%) | Usually a cloud or the light changed between the brackets. Check the strength of the filter, and shoot the brackets faster if the area is large |
| Raised to the output floor | The value was below [`--floor`](#opt-floor) | Nothing |
| Only readings beside clipping | The only usable readings are from a pixel next to a clipped one. Charge can spill over from a full pixel ([blooming](https://en.wikipedia.org/wiki/Charge-coupled_device#Blooming)), so the value may be slightly too high | Nothing |
| Outside every mask | The masks exclude every bracket here | Enlarge the usable area of one bracket |
| Highlight colour estimated | The spot was clipped, so its colour was estimated from the unclipped pixels around it | Nothing for small lamps. For large areas, add shorter exposures |
| Steep edge: colour by ratio | The brightness changes steeply, so the missing colours were calculated from ratios instead of averages, which avoids coloured edges | Nothing |

```{figure} ../img/flags.webp
:alt: An image with moving parts tinted yellow

*Moved or flickered* ticked: the wind moved leaves and clouds between the photos.
```

## Warnings from the fuse

![Warnings](../img/p-warnings.webp){.panel}

The panel repeats the warnings that the fuse printed in its log. [Troubleshooting](../help/troubleshooting.md#warnings) explains what they mean.
