# Leaves against the sky

Fine twigs in front of a bright sky are the hardest thing for a lens and for a demosaic. Edges turn magenta on one side and green on the other, purple light spills around them, and the wind moves everything.

```{figure} ../img/forest.webp
:alt: A fern under tall trees
```

## Colour fringes

rawfuse measures how far the lens spreads red and blue, and undoes it. That happens by itself, without a lens profile:

```{code-block} text
:class: wrap

rawfuse: chromatic aberration: the lens puts red 0.79 px too far out and blue 1.25 px too far out at 2263 px from its centre and smears blue; corrected
```

```{figure} ../img/fringes.webp
:alt: Crops without correction, with it, and with the sharper demosaic

Two places enlarged. Left without the correction, in the middle with the default settings, on the right with the *Sharper (mhc)* demosaic.
```

For pictures full of leaves, choose **Sharper (mhc)** under *Demosaic*. It leaves fewer false colours:

```bash
rawfuse 0A1A57*.CR3 -o forest.exr --demosaic mhc
```

*Inspect* shows under *Colour fringes* what was found. When it says *None that a lens curve fits*, the picture had too little sharp detail or the lens has hardly any fringes. For the first case, another image from the same lens, focus and aperture can lend its measurement: `--ca other.json`, under *Other options* in the app.

## Wind

Where leaves moved, rawfuse uses only the photos that agree. In the example that is 1.5% of the picture. The cost is a little more noise in those spots. To keep it small:

- Shoot fast. Electronic remote releases and fast cards help.
- Wait for a calm moment, at least for the bright exposures: they decide how the edges against the sky look.
- If many leaves still look doubled, lower the threshold with `--deghost-ev 0.5`. If shadows get noisy instead, go back.

A scene in which everything moves also hides how the sensor behaves in bright tones. The log then says nothing about the sensor being *not quite linear*. Another bracket at the same ISO that shows it can lend this too: `--response other.json`.

## What stays

- A halo wider than about nine pixels, or beside light that clipped in every photo.
- The blur of the lens itself.
- Purple light at the very rim of a fisheye picture. It is outside what the lens can draw; crop it.
