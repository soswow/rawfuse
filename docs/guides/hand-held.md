# Hand-held brackets

Without a tripod, the camera points in a slightly different direction in each photo. If you merge such photos without aligning them, edges get coloured rims and bright points appear twice. rawfuse can measure how far each photo is shifted and rotated, and take this into account while merging.

The example is a workshop at night, shot hand-held in seven photos.

```{figure} ../img/workshop.webp
:alt: A workshop, fused from hand-held photos
```

## Fuse it

::::{tab-set}
:::{tab-item} Mac app
:sync: app

1. Drop the photos on the window.
2. Set **Camera** to **Hand-held, align the photos**.

   ![Camera set to Hand-held](../img/hand-setup.webp)

3. Press the **Fuse 7 Photos & Save** button.
:::
:::{tab-item} Command line
:sync: cli

```bash
rawfuse *.CR3 -o workshop.exr --align apply
```
:::
::::

The log says how far the photos are shifted against each other:

```{code-block} text
:class: wrap

rawfuse: plain: motion against plain #7 measured on 4 frames (2 more take a neighbour's); largest shift 2.92 px (plain #1: rows -2.20, cols 1.92)
rawfuse: alignment: the merge reads 6 frames through their motion fields
```

The first line gives the largest shift, 2.92 pixels between photo 1 and photo 7. For two photos, the movement could not be measured directly, so the measurement of the photo with the next exposure is used. A shift of three pixels is clearly visible:

```{figure} ../img/hand-held.webp
:alt: Details fused with and without alignment

A strip of LEDs and a shelf of paint bottles, enlarged. Without alignment, the lamps are broken up and edges have coloured specks, and in 4.0% of the picture photos were left out because they disagreed. With alignment it is 0.87%.
```

## Which demosaic

The [demosaicing](https://en.wikipedia.org/wiki/Demosaicing) method *Merge each colour (splat)* is made for hand-held brackets. Because the photos are shifted against each other, a point of the scene falls on a red pixel in one photo and on a green or blue one in another. Together, the photos therefore measured all three colours at most points, and fewer colours have to be guessed. The method needs about twice the memory of the default. Compare both: with few photos, or in the dark, the difference is small.

```bash
rawfuse *.CR3 -o workshop-splat.exr --align apply --demosaic splat
```

## Limits

- The alignment corrects rotation of the camera and small changes of its position. When the position changes, near objects shift more than the background ([parallax](https://en.wikipedia.org/wiki/Parallax)). This cannot be corrected everywhere, so keep the camera in one place and away from near objects.
- Motion blur within a photo is not removed. Hold the camera especially still for the longest exposure, or leave that photo out if it is blurred.
- Very dark photos, such as those through a dark filter, may show too little detail to be aligned. They are then merged without alignment.
- One mask applies to all photos of its bracket and is not moved along with them. If the camera or an object in front of the lens, such as a disc that covers the sun, moves between the photos, the mask no longer fits all of them. Shoot such brackets from a tripod.

If you are not sure whether the camera moved, *Only measure the movement* (`--align report`) fuses as usual and warns when a photo is off by more than half a pixel.
