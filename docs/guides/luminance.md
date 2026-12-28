# Luminance in cd/m²

rawfuse can write the image in physical units. The value 1 is then a [luminance](https://en.wikipedia.org/wiki/Luminance) of one [candela per square metre](https://en.wikipedia.org/wiki/Candela_per_square_metre) (cd/m², also called a nit), so you can read how bright each spot of the scene was. The accuracy depends on one number for your camera and lens, the **luminance constant**.

## Without measuring

```bash
rawfuse shot-*.CR3 -o lit.exr --normalize luminance
```

rawfuse computes the luminance as C · N² · L. N is the f-number, L is the reading per second at ISO 100, as a share of the sensor's range, and C is the luminance constant. Without a measurement it uses the nominal C = 78 / (100 · 0.65) = 1.2, which follows from the definition of [ISO speed](https://en.wikipedia.org/wiki/Film_speed) in ISO 12232. Cameras rate their ISO differently and lenses lose light, so the result can be wrong by half a stop (about 40%) or more. The *ratio* between two spots of the image does not depend on the constant.

If the lens does not report its aperture to the camera, as with many manual lenses, you must add it, for example with `--f-number 8`. Otherwise the program stops with *luminance needs an aperture*.

## Measure the constant

You need a light meter that shows [lux](https://en.wikipedia.org/wiki/Lux) and a [colour chart](colour-chart.md).

1. Light the chart evenly. Hold the meter in the place of the chart, with its sensor facing the same way as the chart, and note the lux.
2. Shoot a bracket of the chart with the lens and aperture you want to calibrate, and fuse it. If the lens does not report its aperture, add `--f-number 8` (with your aperture) in *Other options*.
3. Mark the chart in **Colour check**, enter the lux in **Lux at the chart** and press the **Measure** button.

   ![The luminance constant](../img/p-chart.webp){.panel}

4. Press the **Use in Fuse** button beside *Luminance constant*. The app returns to the *Fuse* panel, sets *Brightness* to *cd/m²* and fills in the constant. Fuse again. For a lens that does not report its aperture, also fill in the *f-number* field.

```{note}
The values in the picture only show where the numbers appear. The 1030 lux were not measured in that scene, and the f-number of the lens was not given, so the constant 3.737 is not valid for any camera.
```

For the command line, first [fuse the chart](colour-chart.md#on-the-command-line) with the correct aperture. Run the following example from the rawfuse source folder, adjusting the image path, corner positions and lux reading. Replace `1.35` in the next command with the constant the tool prints.

```bash
python3 tools/colorchecker.py chart.exr --chart spydercheckr24 --corners 3727,1701 3536,1761 3527,2230 3723,2271 --lux 1030
```

```bash
rawfuse shot-*.CR3 -o calibrated.exr --normalize luminance --luminance-constant 1.35
```

The constant stays valid for this camera and lens at any exposure time. The aperture is part of the formula, but the real f-number differs a little from the marked one, so it is most accurate at the aperture you measured. Measure again for another lens.

## Read it

Click a pixel in *Inspect*. The line *Luminance* shows its value in cd/m².

You can also keep the default brightness and still get luminance values. Give `--luminance-constant` without `--normalize luminance`: the pixel values then stay as they are, and the file's header records in [`whiteLuminance`](https://openexr.com/en/latest/StandardAttributes.html) how many cd/m² the value 1 stands for. *Inspect* shows the luminance of such images too.

In a script, compute the luminance of an ACES AP0 pixel as

```text
Y = whiteLuminance × (0.3440 R + 0.7282 G − 0.0721 B)
```

With `--normalize luminance`, `whiteLuminance` is 1.

## Limits

- Lenses transmit less light towards the edges of the picture ([vignetting](https://en.wikipedia.org/wiki/Vignetting)). Without a [flat field](#opt-vignette) that corrects this, the values there are too low.
- The largest value of a [half float](https://en.wikipedia.org/wiki/Half-precision_floating-point_format) is 65,504. If the image contains more than 65,504 cd/m², as the sun does, rawfuse writes 32-bit floats and the file is about three times larger.
