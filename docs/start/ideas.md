# The ideas in five minutes

This page explains the terms that the rest of the documentation relies on, such as *bracket*, *linear*, *mosaic* and *ND*. If you know them, go on to [Your first HDR](first-hdr.md).

## Why several photos

A camera sensor records only part of the [range of light](https://en.wikipedia.org/wiki/Multi-exposure_HDR_capture) in a real scene. Where there is too much light, its pixels are full and all read the same maximum: they are **clipped**. Where there is too little, the signal disappears in [noise](https://en.wikipedia.org/wiki/Shot_noise).

```{figure} ../img/single-fused.webp
:alt: The same sunset at three exposures, and the fused image

Three photos of a seven-photo bracket, as dark and as bright as they were shot, and the fused image. The long exposure records the rock but clips the sky. The short one records the sky, but the rock is dark and noisy. The fused image has both.
```

A set of photos of the same view at different exposure times is called a [**bracket**](https://en.wikipedia.org/wiki/Bracketing). rawfuse divides each reading by the exposure of its photo, which is the exposure time corrected for ISO and aperture. After that, all photos measure the same quantity: light per second. For every pixel it then takes a [weighted average](https://en.wikipedia.org/wiki/Inverse-variance_weighting) of the photos in which that pixel is not clipped. Readings with less noise get more weight, so the longest usable exposure counts most.

## Linear light

The values in the resulting EXR file are proportional to light: a spot with the value 2 sent twice as much light to the camera as a spot with the value 1. JPEG files and screens work differently. Their values are [gamma-encoded](https://en.wikipedia.org/wiki/Gamma_correction), which spends more of the available steps on dark tones, and cameras add a contrast curve on top. rawfuse applies neither.

Linear values are what you need for measuring and for [lighting a 3D scene](https://en.wikipedia.org/wiki/Image-based_lighting). To look right on a screen, they need a display transform, which applies the gamma encoding that the screen expects. A program that shows the file without one makes it look too dark and too contrasty.

Differences in light are counted in **stops**, also written [**EV**](https://en.wikipedia.org/wiki/Exposure_value). One stop is a factor of two: two stops are 4 times as much light, ten stops 1,024 times.

## Merging the raw readings

In front of each pixel of the sensor sits a red, green or blue filter, usually in the repeating 2 × 2 [Bayer pattern](https://en.wikipedia.org/wiki/Bayer_filter). So each pixel measures one colour only. The resulting one-colour-per-pixel image is the **mosaic**. Calculating the two missing colours of each pixel from its neighbours is called [**demosaicing**](https://en.wikipedia.org/wiki/Demosaicing).

Most HDR programs demosaic each photo first and merge the finished colours. rawfuse merges the mosaics and demosaics once, at the end. This way every value that enters the merge is a real measurement whose noise can be predicted. Demosaicing first would also spread the wrong value of a clipped pixel to its neighbours.

rawfuse works in this order:

1. Read the mosaic of every photo, without white balance, noise reduction or any other processing.
2. Measure the real exposure of each photo by comparing it with the next shorter and longer one in the bracket. Measure the noise and the linearity of the sensor.
3. Merge the readings of each sensor pixel. Where something moved, leave out the photos that disagree.
4. Do this for each bracket, then combine the brackets.
5. Correct the lens's [colour fringes](https://en.wikipedia.org/wiki/Chromatic_aberration), estimate clipped spots and fill in faulty pixels.
6. Demosaic, then apply the white balance and the colour matrix.
7. Write the [OpenEXR](https://openexr.com/) file and a report.

The [algorithm reference](../ALGORITHM.md) describes each step with its formulas.

## Colour: camera RGB, white balance, ACES

Every camera model has its own red, green and blue filters, so the same light gives different RGB values in different cameras. Two steps turn these camera values into standard colours:

- The [**white balance**](https://en.wikipedia.org/wiki/Color_balance) multiplies red, green and blue so that a white or grey object in the light of the scene gets three equal values.
- A 3 × 3 **matrix** converts the camera's colours to a standard colour space. rawfuse writes [**ACES**](https://docs.acescentral.com/) AP0, also called ACES2065-1, a linear colour space that covers all visible colours. When you open the file in another program, set its colour space to *ACES2065-1*. A program that takes it for sRGB shows pale colours.

## Several brackets

The midday sun can be more than ten stops (1,000 times) brighter than the brightest light that the shortest exposure can record. The solution is a second bracket of the same view through a dark [**neutral density (ND) filter**](https://en.wikipedia.org/wiki/Neutral-density_filter). rawfuse measures how much light the filter takes away, compensates for it, and uses this bracket where the first one is clipped.

The sun also causes [glare](https://en.wikipedia.org/wiki/Lens_flare): its light scatters inside the lens and lies like a veil over the whole picture. The solution is another bracket in which a small disc, held in front of the lens, covers the sun.

The order of the brackets matters. The first one supplies every pixel it recorded properly, and the later ones fill the gaps. A **mask**, a black and white image of the same size, limits a bracket to the part of the view where it is usable: for example everywhere except behind the disc. [Sun and sky with a dark filter](../guides/sun-nd.md) shows the simple case with two brackets, and [The full sun, blocked and filtered](../guides/sun-blocked.md) the complete one with three.
