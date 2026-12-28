# The full sun, blocked and filtered

With the midday sun in the picture there are two problems. The sun clips, and its glare lies over everything: a bright veil, a star and coloured spots. For a clean HDRI, shoot the view three times:

| Bracket | Shows | Supplies |
|---|---|---|
| `blocked` | the scene with the sun covered by a disc | nearly everything |
| `open` | the scene as it is | what the disc and its stick hide |
| `nd` | the sun, through a dark filter | the sun itself |

```{figure} ../img/garden-brackets.webp
:alt: The open bracket, the blocked one and the fused image

The open bracket has a veil and a flare at the top rim, the blocked one has a deep blue sky, and the fused image has the best of both.
```

## 1. Add the photos

Drop all 21 photos on the window and press **Split into 3 Brackets**.

```{figure} ../img/split.webp
:alt: The app offers to split 21 photos
```

## 2. Say what each bracket is

1. **Name them**: `blocked`, `open` and `nd`. The names appear in the messages and in the masks' files.
2. **Put `blocked` first** with the arrow. The first bracket supplies most of the picture, so it must be the one without glare.
3. In `nd`, turn on **Dark filter (ND)** and set **Compare with** to `open`. Both see the sun and so have the same glare. Compared with `blocked` the filter would seem weaker than it is.
4. Leave **Even out glare** on.

```{figure} ../img/brackets.webp
:alt: The three brackets set up
```

## 3. Mask the disc

The blocked bracket is good everywhere but where the disc and its stick are.

1. Press **View** in the `blocked` box, then open **Masks**. *Bracket* is `blocked` and *Used as* is *Usable area*.
2. Press **New Mask**.
3. Choose **Ellipse**, set **Feather** to about 60 px, and draw around the disc. Start well outside it: the whole soft edge must be clear of the disc.

   ![Drawing the ellipse](../img/mask-ellipse.webp)

4. Choose **Brush** with a narrow size and paint along the stick.

   ![Painting the stick](../img/mask-brush.webp)

5. **Press Invert.** You painted what is in the way, but the mask must show what is usable.

   ![After Invert](../img/mask-invert.webp)

6. Press **Use in Fuse**.

```{admonition} Keep the mask narrow
:class: tip

Everything you mask out is taken from the open bracket, with its flares. In this example the open photos have a strong orange flare where the stick meets the rim of the picture. A wide stroke there pasted the flare into the clean sky. So the mask stops a little below it and leaves a short stub of the stick, which is easier to retouch.
```

(the-filters-area)=
## 4. Mark the filter's area

A filter held in front of a fisheye covers only a circle. Outside it, light reaches the lens without the filter or bounces off its mount.

1. In **Masks** choose the bracket `nd`. Its brightest photo is easiest to see; raise the exposure.
2. Press **New Mask**, choose **Ellipse** and draw a circle inside the filter, around the sun. This time do *not* invert it.
3. Press **Use in Fuse**.

```{figure} ../img/mask-nd.webp
:alt: The usable area of the filtered bracket

The usable area of the filtered bracket. The filter covers only a circle, and the bright specks outside come around it.
```

Without this mask the filter's strength is measured partly where there is no filter. In an earlier shoot that gave 5 stops for a filter of 14.

## 5. Fuse and check

Press **Fuse 21 Photos & Save**. *Inspect* lists what each bracket gave:

```{figure} ../img/garden-result.webp
:alt: The result with the share of each bracket

98% comes from the blocked bracket, 1.26% from the open one, and the sun, 0.03%, from the filtered one. The filter was measured as R 10.23, G 10.24, B 10.17 stops.
```

Look at three places:

- **Around the disc.** There should be no edge and no change of colour.
- **Along the stick.** The same.
- **The sun.** Tick *Clipped everywhere* and *Measured through a filter*:

```{figure} ../img/sun-flags.webp
:alt: The sun with flags

Blue is measured through the filter. The red core clipped even there: a 10-stop filter at 1/800 s is about three stops too weak for this midday sun. Its value is a minimum. A filter of 14 stops would have caught it.
```

```{figure} ../img/garden-sun.webp
:alt: The sun in the open bracket and in the result

The sun's rays are real light in the lens, but only the open bracket has them. So they end softly where the mask of the disc ends.
```

## On the command line

Make the masks in the app or in any painting program, and write `garden.json`:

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
rawfuse --groups garden.json -o garden.exr --flags
```

## Two blocked brackets

If you shot two blocked brackets with the disc held from different sides, put both first, each with its own *Usable area*. The second fills what the first one's stick hides, so nearly nothing is left for the open bracket but the sun's surroundings. The order is `blocked`, `blocked 2`, `open`, `nd`.
