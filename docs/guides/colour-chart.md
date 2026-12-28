# Colour that matches a chart

The camera guesses the white balance, and its guess changes with what is in the picture. A colour chart in the same light tells you how good the colours are, and gives a white balance you can use for every image shot there.

The example is a SpyderCheckr 24 held in the hand on a covered veranda.

```{figure} ../img/chart.webp
:alt: The chart in the scene
```

## Shoot the chart

- One light, from the side, and the chart flat to the camera in the middle of the frame.
- No bright surface where the chart could mirror it, and nothing strongly coloured close by.
- The white patch must not be clipped, and the black patch must be well above the noise. A normal bracket does both.
- If you have a light meter, note the lux at the chart. It allows [output in cd/m²](luminance.md).

## Measure it in the app

1. Fuse the chart's bracket with the default settings and open **Colour check**.
2. Choose the chart. Zoom in until it fills the window.
3. Click the four corner patches as the panel asks.

   ![Marking the corners](../img/colour-marks.webp)

4. Press **Measure**, and check that every box lies inside its patch.

   ![The result](../img/colour-result.webp)

## Read the result

| | Mean ΔE00 | |
|---|---|---|
| As rendered | 5.07 | the image as it is |
| Greys made neutral | 3.95 | with the right white balance |
| And glare removed | 2.89 | without the light that the chart mirrored |

- **The first much larger than the second:** the white balance is off. The next step corrects it.
- **The second much larger than the third:** the chart mirrors something bright. Here glare is 6.2% of white, which is a lot. It lightens the dark patches most: the black one is the worst in the list. This is a fault of the chart photo, not of the image.
- **The third large:** the light or the matrix is the reason. LEDs and other lamps with an uneven spectrum give larger differences. Try another [matrix](../app/fuse.md#app-settings).

As a guide, a mean near 1 to 2 is as good as this kind of colour correction gets. In direct sun the same camera and chart gave 1.6 in the last row. Above 4, look for a second light, glare or a wrong corner.

## Use the white balance

Press **Use in Fuse** beside *White for this light*. The panel changes to *Fuse*, with *White* on *My multipliers* and `2.0110,1.0000,1.4489` filled in. Fuse again.

In the example the mean difference as rendered falls from 5.07 to 3.75, and the greys are neutral.

Use the same three numbers for **every image in that light**, not only for the one with the chart.

## On the command line

Find the row and column of the four corner patches in any image viewer, then:

```bash
rawfuse 0A1A69*.CR3 -o chart.exr
```

```bash
python3 tools/colorchecker.py chart.exr --chart spydercheckr24 --corners 3727,1701 3536,1761 3527,2230 3723,2271 --overlay boxes.png
```

```{figure} ../img/chart-overlay.webp
:alt: The overlay with the measured boxes

The overlay.
```

The tool prints the option for the next fuse:

```bash
rawfuse 0A1A69*.CR3 -o chart-neutral.exr --wb custom:2.0110,1.0000,1.4489
```

[All options of the tool](../cli/colorchecker.md) include your own measurements of the chart and the light.
