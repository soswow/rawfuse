# Colour that matches a chart

With automatic white balance the camera estimates the colour of the light, and its estimate changes with what is in the picture. A [colour chart](https://en.wikipedia.org/wiki/ColorChecker) photographed in the same light shows how accurate the colours are. It also gives a white balance and a brightness that you can use for every image shot in that light.

The example is a SpyderCheckr 24, a chart with 24 colour patches, held by hand on a covered veranda.

```{figure} ../img/chart.webp
:alt: The chart in the scene
```

## Shoot the chart

- Use a single light source, and let it fall on the chart from the side. Hold the chart parallel to the sensor, in the middle of the frame.
- Make sure that the chart does not reflect a bright surface, such as the sky or a window, towards the camera. Keep strongly coloured objects away from it, because they tint the light.
- The white patch must not be clipped, and the black patch must be well above the noise. A normal bracket does both.
- If you have a light meter that shows [lux](https://en.wikipedia.org/wiki/Lux), note the value at the chart. With it, rawfuse can write [luminance in cd/m²](luminance.md).

## Measure it in the app

1. Fuse the chart's bracket with the default settings and open **Colour check**.
2. Select your chart under **Chart**. Zoom in until the chart fills the window.
3. Click the centres of the four corner patches in the order that the panel asks for.

   ![Marking the corners](../img/colour-marks.webp)

4. The app draws a box where it will read each patch. Check that every box lies completely inside its patch. Drag a corner if you did not hit the centre of its patch, or make the boxes smaller with **Box size**. If a fisheye lens bows the chart, drag the ring in the middle of the chart until the boxes are centred.
5. Press the **Measure** button.

   ![The result](../img/colour-result.webp)

## Read the result

The numbers are [ΔE00](https://en.wikipedia.org/wiki/Color_difference) (CIEDE2000), a measure of how different two colours look. A difference of 1 is barely visible. The panel shows the mean of the 24 patches in three rows, each with one more error removed:

| Row | Mean ΔE00 | Meaning |
|---|---|---|
| As rendered | 3.72 | the image as it is, apart from its overall brightness |
| Greys made neutral | 2.85 | with the correct white balance |
| And glare removed | 2.01 | also without the light that the chart reflected |

- **If the first number is much larger than the second,** the white balance is wrong. The next section corrects it.
- **If the second number is much larger than the third,** the chart reflected something bright. In this example the reflection is 4.2% as bright as a white surface, which is a lot; about 1% is good. It lightens the dark patches most, so the black and dark brown patches have the largest errors. This is a fault of the chart photo, and your other images do not have it.
- **If the third number is large,** the cause is the light or the colour matrix. LEDs and other lamps with an uneven spectrum give larger differences than daylight. Try another [matrix](../app/fuse.md#app-settings).

As a guide, a mean of 1 to 2 in the last row is about the best that a 3 × 3 colour matrix can reach. For example, the same camera and chart gave 1.4 in direct sunlight. If the mean is above 4, look for a second light source, for reflections or for a wrongly marked corner.

## Use the white balance

Press the **Use in Fuse** button beside *White for this light*. The app returns to the *Fuse* panel, sets *White* to *My multipliers* and fills in the three factors for red, green and blue, here `1.9642,1.0000,1.4729`. Fuse again to apply them.

In the example, the mean ΔE00 in the row *As rendered* falls from 3.72 to 2.60, and the greys are neutral.

Use the same three numbers for **every image in that light**, not only for the one with the chart.

## Use the brightness

By default, the brightness of an image depends on the exposure times of its bracket. The chart can fix it to the scene instead: a surface that reflects 18% of the light then has the value 0.18, and a surface that reflects all of it has the value 1.

1. Press the **Use in Fuse** button beside *Brightness for this light*. The app sets *Brightness* to *My number* and fills in the number, here `0.01339`.
2. For a bracket without a chart, set *Brightness* to *My number* in its tab and paste the same number, together with the three factors of the white balance.
3. Fuse again.

The number belongs to the light, the camera and the lens. Measure it again when the light changes, for example when a cloud covers the sun. The brackets can have different exposure times. The brightness then differs by a few percent, because the real times of a shutter are not exactly the ones it reports. If the lens does not report its aperture, use the same aperture for all brackets.

The patches of the chart itself can be a little brighter than their reflectance, because the glare on the chart is still in the image. In the example, the 60% grey patch reflects 18.4% of the light and has the value 0.225, because the chart also reflected the sky. In a photo without that reflection it has the value 0.184. "60%" is the name of its shade in print, not the share of light that it reflects.

## On the command line

Fuse the bracket of the chart. Then find the row and column of the centre of each corner patch in an image viewer that shows pixel positions. Many viewers show the column (x) first; the tool expects the row first. Run these commands from the folder with the photos. Replace `/path/to/rawfuse` with the path to the source checkout.

```bash
rawfuse *.CR3 -o chart.exr --flags
```

```bash
python3 /path/to/rawfuse/tools/colorchecker.py chart.exr --chart spydercheckr24 --corners 3727,1701 3536,1761 3527,2230 3723,2271 --overlay boxes.png
```

```{figure} ../img/chart-overlay.webp
:alt: The overlay with the measured boxes

The image written by `--overlay`. Every box must lie completely inside its patch.
```

The tool prints the options for the next fuse:

```bash
rawfuse *.CR3 -o chart-neutral.exr --wb custom:1.9642,1.0000,1.4729 --normalize custom:0.01339
```

The tool can also use your own measurements of the chart and of the light: see [all its options](../cli/colorchecker.md).
