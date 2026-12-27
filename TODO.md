# TODO

What each step does today is in [ALGORITHM.md](docs/ALGORITHM.md). This file lists only
what is not done.

## Next

1. **Correct the sensor's response near the top of its range.** The R6 reads about 2% high there
   ([Known limits](docs/ALGORITHM.md#known-limits)). The frames of a bracket show it, as they
   show the shutter's error, so it can be measured the same way for any camera.

2. **Measure colour under a known light.** The R6 is checked under unmeasured light
   ([results](docs/ALGORITHM.md#colour-accuracy-toolscolorcheckerpy)). Photograph the chart with
   the R6 and the Gear 360 under a light whose spectrum and lux are measured, and record the
   luminance constant of each camera.

2. **Try two blocked brackets with the blocker moved in between.** A streak of glare that lies
   only behind the blocker cannot be measured from the open bracket, and still leaves faint
   colour there (veranda set). Needs a new capture.

## Known bugs

- **Two-frame brackets blend moving objects** without a flag; motion rejection needs three
  frames.
- **Unattenuated groups are not matched in exposure.** Two groups whose shutter labels are
  off by 8% leave a 0.056 EV step at the seam.
- **A single frame cannot reveal a wrong white level.** `--saturation auto` needs a bracket;
  `--saturation DN` sets it by hand.
- **LED edges are coloured in hand-held brackets.** Short frames take their motion from a
  neighbour, off by up to one site at a point light.

## rawtoaces

Worth fixing upstream; rawfuse works around both ([Colour](docs/ALGORITHM.md#11-colour)).

- `D65_to_ACES` maps D65 to XYZ (0.9484, 1.0000, 1.0093) instead of the ACES white (0.9526, 1, 1.0088).
- The scale of the DNG matrix follows the white balance multipliers' scale.

## Later

- **Make the Mac app run on other Macs**: put its libraries, the spectral data and a
  replacement for the Python colour check inside it, then sign and notarise it.
- Alignment stages 4–5 and a manifest `shift` for groups that cannot be measured
  ([ALIGNMENT.md](docs/ALIGNMENT.md)). On hold until real colour is checked.
- Windows build, automatic tests with real raw files, and the Mac app in CI.
