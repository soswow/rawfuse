# Inspect

Inspect answers three questions about a finished image: how was it made, what is in this pixel, and where should I not trust it. It opens by itself after a fuse. For an image made earlier use *Open Image* (⌘O).

```{figure} ../img/garden-result.webp
:alt: A result of three brackets in Inspect

A result of three brackets. The panel lists what each one gave.
```

## Image

![The Image section](../img/p-inspect.webp){.panel}

These lines come from the report. Without a report beside the image only *Colours* is shown.

**Colours**
: *ACES AP0, linear*, *Camera RGB, linear*, or *Unknown, shown as they are* for a file that rawfuse did not make.

**Camera**, **Made from**
: The camera, and how many photos in how many brackets.

**One line per bracket**
: How many pixels it supplied, and their share. For a filtered bracket also the strength of the filter in stops for each colour, and which bracket it was measured against. An orange warning appears when the filter does not have one strength over the image. Then the filter covers only part of the view: mark that part as its *Usable area* and fuse again.

**White balance**, **Matrix**, **Scale**
: What was used. *spectral, d55* means a matrix from the camera's measured sensitivities, for light like D55.

**Colour fringes**
: How far the lens spread red and blue at the edge of the image, and that this was removed. *None that a lens curve fits* means that nothing was changed.

(app-pixel)=
## Pixel

Click a pixel in the image to read it.

![The values of one pixel](../img/p-pixel.webp){.panel}

**Value**
: The linear red, green and blue values in the file.

**Stops over 0.18**
: The same, counted in stops above or below 0.18, the usual middle grey. −1 is half as bright.

**Noise ±**
: How uncertain each value is. Only in files made with *Save noise too*.

**Luminance**
: In cd/m², when the file knows its scale. See [Luminance in cd/m²](../guides/luminance.md).

**From**
: The bracket that supplied the pixel, or *Several brackets* where they were mixed.

**Photos used**
: How many photos were merged here.

**Flags**
: What is special about the pixel, or *None*.

*From*, *Photos used* and *Flags* need a file made with *Save flags and sources too*.

(app-explain)=
## How this pixel was made

**Explain This Pixel** repeats the fuse and lists every step from the raw numbers of each photo to the final value. The raw photos must still be where they were.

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
| Moved or flickered: disagreeing frames left out | Something moved. Only photos that agree were used, so there is more noise | Nothing, unless it covers large still areas: then the camera moved |
| Filled from neighbours | Computed from the pixels around it | Nothing for single pixels |
| No frame measured it | No usable reading. The value is filled in or zero | Look for a gap in the masks |
| Contradicts another frame or group | A later bracket read clearly less than an earlier one proved | A cloud or light changed between the brackets |
| Raised to the output floor | The value was below [`--floor`](#opt-floor) | Nothing |
| Only readings beside clipping | The pixel touches a clipped one, which can spill over | Nothing |
| Outside every mask | No bracket is allowed here | Check the usable areas |
| Highlight colour estimated | The colour of a clipped spot was taken from its rim | Nothing for small lamps |
| Steep edge: colour by ratio | The brightness changes steeply, so the colour was found in a way that suits this | Nothing |

```{figure} ../img/flags.webp
:alt: An image with moving parts tinted yellow

*Moved or flickered* ticked: the wind moved leaves and clouds between the photos.
```

## Warnings from the fuse

![Warnings](../img/p-warnings.webp){.panel}

The warnings of the fuse, once more. [Troubleshooting](../help/troubleshooting.md) explains them.
