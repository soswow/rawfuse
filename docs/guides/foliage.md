# Leaves against the sky

Fine twigs in front of a bright sky are the hardest subject for a lens and for [demosaicing](https://en.wikipedia.org/wiki/Demosaicing). Edges turn magenta on one side and green on the other, a purple halo surrounds them, and the wind moves everything.

```{figure} ../img/forest.webp
:alt: A fern under tall trees
```

## Colour fringes

A lens images red and blue at a slightly different size than green. This is called [lateral chromatic aberration](https://en.wikipedia.org/wiki/Chromatic_aberration), and it causes the magenta and green edges. The purple halo is known as [purple fringing](https://en.wikipedia.org/wiki/Purple_fringing). rawfuse measures both in the image and corrects them automatically, without a lens profile. The log says what it found:

```{code-block} text
:class: wrap

rawfuse: chromatic aberration: the lens puts red 0.79 px too far out and blue 1.25 px too far out at 2263 px from its centre and smears blue; corrected
```

```{figure} ../img/fringes.webp
:alt: Crops without correction, with it, and with the sharper demosaic

Two enlarged details. Left: without the correction. Middle: with the default settings. Right: with the correction and the *Sharper (mhc)* demosaic.
```

For pictures with many leaves, choose *Sharper (mhc)* under **Demosaic**. This [Malvar–He–Cutler method](https://www.ipol.im/pub/art/2011/g_mhcd/) also uses the brightness detail of the other colours, and leaves fewer false colours at fine edges:

```bash
rawfuse *.CR3 -o forest.exr --demosaic mhc
```

*Inspect* shows under *Colour fringes* what was found. *None that a lens curve fits* means that rawfuse corrected nothing: either the picture has too little sharp detail to measure the fringes, or the lens has hardly any. If you still see fringes, use the measurement of another image from the same lens at the same focus and aperture. Add `--ca other.json`, where `other.json` is the report of that image. In the app, type it into *Other options* with the full path.

## Wind

Where leaves moved, rawfuse uses only the photos that agree with the reference photo. In the example this affects 1.5% of the picture. These areas are a little noisier, because fewer photos are averaged. To keep them small:

- Shoot the bracket quickly, with the camera's automatic bracketing and a remote release if possible.
- Wait for a moment without wind, at least for the long exposures.
- If many leaves still look doubled, lower the threshold for movement from 1 stop to half a stop with `--deghost-ev 0.5`. If the shadows become noisier, noise is being mistaken for movement: return to a higher value.

rawfuse also uses the photos to measure how linear the sensor is in bright tones. If too much of the scene moves, this measurement fails, and the line `the sensor is not quite linear` is missing from the log. You can then use the measurement of another bracket from the same camera at the same ISO: `--response other.json`.

## What is not corrected

- A purple halo that is wider than about nine pixels, or that lies beside a light that was clipped in every photo.
- The blur of the lens itself.
- Purple light at the outermost rim of a fisheye picture. It lies outside the lens's image circle, so crop it.
