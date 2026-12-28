# Dual-fisheye cameras

A 360° camera with two lenses, such as the Gear 360 of this example, writes both round pictures into one raw file. rawfuse treats it as one image, with two things to know: a filter usually covers only one lens, and each lens has its own colour fringes.

```{figure} ../img/veranda.webp
:alt: Two fisheye pictures of a veranda side by side

The fused image, from 18 DNG files. The sun is in the right lens.
```

## The brackets

The example has six exposures, from about 1/13,500 to 1/13 s, taken three times: with a disc on a stick in front of the sun, without it, and with a dark filter in front of the right lens.

The brackets file:

```json
{
  "groups": [
    {
      "name": "blocked",
      "frames": ["20261114-155019-00407.dng", "20261114-155019-00408.dng", "20261114-155019-00409.dng",
                 "20261114-155019-00410.dng", "20261114-155019-00411.dng", "20261114-155019-00412.dng"],
      "valid_mask": "blocked-valid-mask.png"
    },
    {
      "name": "main",
      "frames": ["20261114-155057-00413.dng", "20261114-155057-00414.dng", "20261114-155057-00415.dng",
                 "20261114-155057-00416.dng", "20261114-155057-00417.dng", "20261114-155057-00418.dng"]
    },
    {
      "name": "nd",
      "frames": ["20261114-155135-00419.dng", "20261114-155135-00420.dng", "20261114-155135-00421.dng",
                 "20261114-155135-00422.dng", "20261114-155135-00423.dng", "20261114-155135-00424.dng"],
      "valid_mask": "nd-valid-mask.png",
      "ev": "auto",
      "calibration_reference": "main"
    }
  ]
}
```

In the app, follow [The full sun, blocked and filtered](sun-blocked.md). The steps are the same.

## The masks

```{figure} ../img/veranda-masks.webp
:alt: The usable areas of the blocked and the filtered bracket, in orange

The usable areas in the right lens. The blocked bracket is good everywhere but behind the disc and its stick. The filtered one is used only in a circle around the sun.
```

The filter's mask leaves out the other lens and everything beside the filter. Its mount and the cloth around it let light in from the side, and would spoil the measurement.

## Fuse

```bash
rawfuse --groups groups.json -o veranda.exr --flags
```

```{code-block} text
:class: wrap

rawfuse: read 18 frames in 3 groups from Samsung SM-R210 (5824x2896 GRBG)
rawfuse: main: offset matched to earlier groups from 14,109,933 overlap sites; subtracted a median 0.133 (G, camera RGB at output scale), 59% of its signal, at 272,569 sites …
rawfuse: nd: ev R 14.19 G 14.06 B 13.98 EV measured against main on 2,831/25,790/7,872 R/G/B sites
rawfuse: nd: supplies 4,755 sites (fills gaps)
rawfuse: chromatic aberration, lens 1 of 2: the lens puts red 0.91 px too far out and blue 0.07 px too far out at 1460 px from its centre and smears blue; corrected
rawfuse: chromatic aberration, lens 2 of 2: the lens puts red 0.75 px too far out and blue 0.31 px too far out at 1448 px from its centre; corrected
```

- The **filter** is one of 14 stops, strong enough for a full sun.
- **Glare** was 59% of the light behind the disc and the stick. It was measured around them and subtracted. In the hedge behind the stick, where little light remains, the colour is uncertain and some streaks stay. A second blocked bracket with the stick on the other side avoids them.
- Each **lens** got its own correction of the colour fringes.

## Did the light change?

The uncovered lens sees the scene without the filter in all brackets, so it can show whether a cloud passed in between. Give the filtered bracket a second mask that is white on that lens, as `drift_mask` (*Unfiltered area* in the app). rawfuse then warns when the light changed by more than 0.2 stops.
