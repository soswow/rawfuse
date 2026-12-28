# Hand-held brackets

Without a tripod each photo sees the scene from a slightly different direction. Merged as they are, edges get coloured rims and bright points double. rawfuse can measure how the camera moved and follow it while merging.

The example is a workshop at night, seven photos held in the hand.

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

3. Press **Fuse 7 Photos & Save**.
:::
:::{tab-item} Command line
:sync: cli

```bash
rawfuse 0A1A80*.CR3 -o workshop.exr --align apply
```
:::
::::

The log says how much moved:

```{code-block} text
:class: wrap

rawfuse: plain: motion against plain #7 measured on 4 frames (2 more take a neighbour's); largest shift 2.92 px (plain #1: rows -2.20, cols 1.92)
rawfuse: alignment: the merge reads 6 frames through their motion fields
```

Three pixels are enough to see:

```{figure} ../img/hand-held.webp
:alt: Details fused with and without alignment

A strip of LEDs and a shelf of paint bottles, enlarged. Without alignment the lamps are broken up and edges have coloured specks. 4.0% of the picture was rejected as moving. Aligned, it was 0.87%.
```

## Which demosaic

*Merge each colour (splat)* is made for this case. The hand moves the photos against each other by parts of a pixel, so together they measured all three colours in most places. It takes about twice the memory. Try both; with few photos or in the dark the difference is small.

```bash
rawfuse 0A1A80*.CR3 -o workshop.exr --align apply --demosaic splat
```

## Limits

- It follows the camera turning and small shifts. Things close to the lens move differently from the background when the camera changes its place, and that cannot be undone everywhere.
- Blur stays. Hold the longest exposure still, or leave it out.
- Dark photos, as through a filter, may show too little to measure. They are used without a shift.
- Masks fit the reference photo only. Shoot brackets with a covered sun from a tripod.

If you are not sure whether the camera moved, *Only measure the movement* (`--align report`) fuses as usual and warns when a photo is off by more than half a pixel.
