# Dual-fisheye cameras

A 360° camera with two [fisheye lenses](https://en.wikipedia.org/wiki/Fisheye_lens), such as the Samsung Gear 360 of this example, writes both circular pictures into one raw file. rawfuse treats the file as one image. Two things are different from other cameras: a filter usually covers only one of the lenses, and each lens has its own colour fringes, which rawfuse corrects separately.

```{figure} ../img/veranda.webp
:alt: Two fisheye pictures of a veranda side by side

The fused image, made from 18 DNG files. The right-hand picture contains the sun.
```

## The brackets

The example has six exposures, from about 1/13,500 to 1/13 s, taken three times: with a disc on a stick in front of the sun, without it, and with a dark filter in front of the right lens.

Save this [brackets file](../cli/groups.md) as `groups.json` beside the photos and masks. Here `main` is the bracket without disc and filter. The `nd` bracket is compared with it (`calibration_reference`) because both see the sun:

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

In the app, the steps are the same as in [The full sun, blocked and filtered](sun-blocked.md).

## The masks

```{figure} ../img/veranda-masks.webp
:alt: The usable areas of the blocked and the filtered bracket, in orange

The usable areas in the right-hand picture, in orange. The blocked bracket is usable everywhere except behind the disc and its stick. The filtered bracket is used only in a circle around the sun.
```

The mask of the filtered bracket excludes the other lens and everything the filter does not cover. Light that enters beside the filter would make the measured strength wrong.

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

- **Filter:** its measured strength is about 14 stops, enough for the midday sun at these exposure times.
- **Glare:** the area hidden by the disc and the stick is filled from the `main` bracket. There, a median of 59% of that bracket's signal was glare. rawfuse measured it around the area and subtracted it. Where little light remains after that, as in the hedge behind the stick, the colour is uncertain and faint streaks can remain. A second blocked bracket with the stick on the other side avoids this.
- **Colour fringes:** each lens got its own correction.

## Did the light change?

The lens without the filter sees the same scene in all brackets. rawfuse can use it to check whether the light changed between them, for example because a cloud passed. Paint a second mask for the filtered bracket that selects the picture of that lens, and use it as `drift_mask` (*Unfiltered area* in the app). rawfuse then warns if the light changed by more than 0.2 stops.
