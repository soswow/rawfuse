# Luminance in cd/m²

rawfuse can write real units: the value 1 is then one candela per square metre, and the image tells you how bright each spot was. How true that is depends on one number for your camera and lens, the **luminance constant**.

## Without measuring

```bash
rawfuse shot-*.CR3 -o lit.exr --normalize luminance
```

This uses the nominal constant 1.2, derived from the definition of ISO speed. Cameras rate their ISO differently and lenses lose light, so expect to be half a stop or more off, that is 40%. Differences *within* the image are right in any case.

A manual lens does not tell the camera its aperture. Add it with `--f-number 8`.

## Measure the constant

You need a light meter that shows lux and a [colour chart](colour-chart.md).

1. Light the chart evenly. Hold the meter where the chart is, facing the same way, and note the lux.
2. Shoot a bracket of the chart with the lens and aperture you want to calibrate, and fuse it.
3. Mark the chart in **Colour check**, enter the **Lux at the chart** and press **Measure**.

   ![The luminance constant](../img/p-chart.webp){.panel}

4. Press **Use in Fuse** beside *Luminance constant*. *Brightness* changes to *cd/m²* with the constant filled in. Fuse again.

```{note}
The 1030 lux in the picture are an example, not a measurement of that scene, so its constant 3.737 means nothing for your camera. The lens was a manual one, too: without its f-number the constant contains the aperture.
```

On the command line the tool prints the constant when you give it `--lux`:

```bash
python3 tools/colorchecker.py chart.exr --chart spydercheckr24 --corners 3727,1701 3536,1761 3527,2230 3723,2271 --lux 1030
```

```bash
rawfuse shot-*.CR3 -o lit.exr --normalize luminance --luminance-constant 1.35
```

The constant stays the same for that camera and lens at other exposure times. After changing the lens, measure again.

## Read it

Click a pixel in *Inspect*. *Luminance* shows it in cd/m² for every image whose scale is known. That includes images with the default brightness, if the constant was given: `--luminance-constant` alone keeps the scale and writes the cd/m² of the value 1 into the file as `whiteLuminance`.

In a program or script, the luminance of an ACES AP0 pixel is

```text
0.3440 R + 0.7282 G − 0.0721 B
```

times `whiteLuminance`, or as it is with `--normalize luminance`.

## Limits

- Lenses darken towards their edges. Without a [flat field](#opt-vignette) the values there are too low.
- With values above 65,504 the file changes to 32-bit floats and gets about three times larger. The sun does that.
