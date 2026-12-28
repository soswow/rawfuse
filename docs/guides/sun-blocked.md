# The full sun, blocked and filtered

The midday sun causes two problems in a picture. It is clipped even in the shortest exposure, and its light scatters in the lens. This [glare](https://en.wikipedia.org/wiki/Lens_flare) covers the picture with a bright veil, a star and coloured spots. For a clean HDRI, shoot three brackets of the same view:

| Bracket | What it shows | What it contributes to the result |
|---|---|---|
| `blocked` | the scene with the sun covered by a disc | nearly everything |
| `open` | the scene as it is | what the disc and its stick hide |
| `nd` | the sun, through a dark filter | the sun itself |

```{figure} ../img/garden-brackets.webp
:alt: The open bracket, the blocked one and the fused image

Left to right: the open bracket, with a veil of glare and a flare at the top rim; the blocked bracket, with a deep blue sky; and the fused image, which has the sky of the blocked bracket and the sun.
```

## 1. Add the photos

Drop all 21 photos (three brackets of seven) on the window together, and press the **Split into 3 Brackets** button.

```{figure} ../img/split.webp
:alt: The app offers to split 21 photos
```

## 2. Say what each bracket is

1. **Name the brackets** `blocked`, `open` and `nd`. The names appear in the messages and in the file names of the masks.
2. **Move `blocked` to the top** with its **↑** button. The first bracket supplies every pixel that it recorded properly, so it must be the one without glare.
3. In `nd`, turn on **Dark filter (ND)** and set **Compare with** to `open`. Both brackets see the sun and therefore contain the same proportion of glare, which cancels out. `blocked` has no glare, so compared with it the filtered photos would look too bright, and the filter weaker than it is.
4. Leave **Even out glare** on for `open` and `nd`. rawfuse then subtracts their glare, so that they match the glare-free first bracket.

```{figure} ../img/brackets.webp
:alt: The three brackets set up
```

## 3. Mask the disc

The blocked bracket is usable everywhere except where the disc and its stick cover the scene. A mask tells rawfuse where that is.

1. Press the **View** button in the box of the `blocked` bracket, then open the **Masks** panel. Check that *Bracket* is `blocked` and *Used as* is *Usable area*.
2. Press the **New Mask** button.
3. Choose **Brush**, set **Brush size** to a little more than the width of the stick, and paint along the stick.
4. Choose **Ellipse**, set **Feather** to about 60 px, and drag from corner to corner around the disc. Make the ellipse clearly larger than the disc. The feather is a soft edge *inside* the outline, and all of it must lie outside the disc.

   ![Drawing the ellipse around the disc, with the stick already painted](../img/mask-ellipse.webp)

   The disc and the stick are now both orange:

   ![The disc and the stick, selected](../img/mask-brush.webp)

5. **Press the Invert button.** You have marked the disc and the stick, but *Usable area* must be the opposite: everything else.

   ![After Invert](../img/mask-invert.webp)

6. Press the **Use in Fuse** button. The mask is saved beside the result, and the app returns to the *Fuse* panel.

```{admonition} Keep the mask narrow
:class: tip

Everything you mask out of the blocked bracket comes from the open one, including its flares. In this example the open bracket has a strong orange flare at the rim of the picture, exactly where the stick enters it. A mask over the whole stick would copy this flare into the clean sky. The mask in the pictures therefore stops just short of the rim. A short piece of the stick stays in the result, but it is easier to retouch than the flare.
```

(the-filters-area)=
## 4. Mark the filter's area

A filter held in front of a fisheye lens covers only a circle in the picture. Outside this circle, light reaches the lens past the filter or is reflected by the filter's mount.

1. In the *Fuse* panel, click the last thumbnail of `nd`, its longest exposure, in which the filter's outline is easiest to see. Then open **Masks**, check that *Bracket* is `nd`, and raise the display exposure below the image.
2. Press the **New Mask** button, choose **Ellipse** with the same feather, and draw a circle around the sun that lies completely inside the filter. This time do *not* invert the mask: the circle is the usable area.
3. Press the **Use in Fuse** button.

```{figure} ../img/mask-nd.webp
:alt: The usable area of the filtered bracket

The usable area of the filtered bracket, in orange. The filter covers only a circle. The bright specks outside it are light that passed beside the filter.
```

Without this mask, rawfuse would also measure the filter's strength where there is no filter, and the result could be wrong by many stops.

## 5. Fuse and check

Press the **Fuse 21 Photos & Save** button. When the fuse is done, *Inspect* lists how much each bracket supplied:

```{figure} ../img/garden-result.webp
:alt: The result with the share of each bracket

98% of the pixels come from the blocked bracket, 1.26% from the open one and 0.03%, the sun, from the filtered one. The measured strength of the filter is 10.23 stops for red, 10.24 for green and 10.17 for blue.
```

Look at three places:

- **Where the disc was.** You should see no edge and no change of colour. If you do, see the entry about the ring in [Troubleshooting](../help/troubleshooting.md#the-app).
- **Where the stick was.** The same applies here.
- **The sun.** Tick *Clipped everywhere* and *Measured through a filter*:

```{figure} ../img/sun-flags.webp
:alt: The sun with flags

The pixels tinted blue were measured through the filter. The middle of the sun, tinted red, was clipped even there, so its true value is higher than the one in the file. In this example the sun was about three stops too bright for a 10-stop filter at 1/800 s. A filter of 14 stops would have been enough.
```

```{figure} ../img/garden-sun.webp
:alt: The sun in the open bracket and in the result

The rays around the sun are [diffraction spikes](https://en.wikipedia.org/wiki/Diffraction_spike), which the edges of the aperture blades cause inside the lens. Only the open bracket contains them, because the sun is covered in the blocked one. In the result they therefore fade out at the soft edge of the disc's mask.
```

## On the command line

Make the masks in the app or in any image editor. A mask must have the size of the finished, upright image; white is usable and black is not. Then write `garden.groups.json` in the folder of the photos:

```json
{
  "groups": [
    {
      "name": "blocked",
      "frames": ["0A1A8661.CR3", "0A1A8662.CR3", "0A1A8663.CR3", "0A1A8664.CR3",
                 "0A1A8665.CR3", "0A1A8666.CR3", "0A1A8667.CR3"],
      "valid_mask": "blocked-valid-mask.png"
    },
    {
      "name": "open",
      "frames": ["0A1A8654.CR3", "0A1A8655.CR3", "0A1A8656.CR3", "0A1A8657.CR3",
                 "0A1A8658.CR3", "0A1A8659.CR3", "0A1A8660.CR3"]
    },
    {
      "name": "nd",
      "frames": ["0A1A8668.CR3", "0A1A8669.CR3", "0A1A8670.CR3", "0A1A8671.CR3",
                 "0A1A8672.CR3", "0A1A8673.CR3", "0A1A8674.CR3"],
      "valid_mask": "nd-valid-mask.png",
      "ev": "auto",
      "calibration_reference": "open"
    }
  ]
}
```

```bash
rawfuse --groups garden.groups.json -o garden.exr --flags
```

Keep `garden.groups.json` as the input. The command writes its [report](../cli/outputs.md#the-report) to `garden.json`.

## Two blocked brackets

You may have shot two blocked brackets, with the stick coming from different sides. Put both before the others, in the order `blocked`, `blocked 2`, `open`, `nd`, and give each its own *Usable area*. The second bracket then supplies what the stick hides in the first. The open bracket, with its glare, is needed only for the small area around the sun that the disc covers in both.
