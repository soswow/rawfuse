# TODO

What each step does today is in [ALGORITHM.md](docs/ALGORITHM.md). This file lists only
what is not done.

## Next

1. **Measure colour under a known light.** The R6 is checked under unmeasured light
   ([results](docs/ALGORITHM.md#colour-accuracy-toolscolorcheckerpy)). Photograph the chart with
   the R6 and the Gear 360 under a light whose spectrum and lux are measured, and record the
   luminance constant of each camera.

2. **Try two blocked brackets with the blocker moved in between.** A streak of glare that lies
   only behind the blocker cannot be measured from the open bracket, and still leaves faint
   colour there (veranda set). Needs a new capture.

3. **Know more colour charts.** The colour check has values for two, the ColorChecker Classic
   (November 2014 and newer) and the SpyderCheckr 24; any other needs a file of measured
   patches. Candidates: ColorChecker Classic before November 2014, ColorChecker Digital SG,
   SpyderCheckr 48. Add one only where the maker, or a source that measured several charts,
   publishes the values and their light, and offer it in the Mac app too.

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

rawfuse works around both ([Colour](docs/ALGORITHM.md#11-colour)). Once they are fixed in a
release, the workarounds can go.

- `D65_to_ACES` maps D65 to XYZ (0.9484, 1.0000, 1.0093) instead of the ACES white
  (0.9526, 1, 1.0088). The cause is a typo in rawtoaces' D65 white, 0.9547 for 0.95047.
  Fixed in the open
  [rawtoaces#379](https://github.com/AcademySoftwareFoundation/rawtoaces/pull/379).
- The scale of the DNG matrix follows the white balance multipliers' scale. Fixed in the draft
  [rawtoaces#377](https://github.com/AcademySoftwareFoundation/rawtoaces/pull/377), no. 4.

## Later

- Warn before explaining a pixel if a mask has changed since the fuse. The saved brackets
  record the mask's path, so painting over the same file changes what the explanation reads.
- Include the marked corners, bend and box size in the colour check's `--json` output so
  another run can measure the same pixels even after the chart is moved in the project.
- **Make the Mac app run on other Macs**: put its libraries, the spectral data and a
  replacement for the Python colour check inside it, then sign and notarise it.
- Alignment stages 4–5 and a manifest `shift` for groups that cannot be measured
  ([ALIGNMENT.md](docs/ALIGNMENT.md)). On hold until real colour is checked.
- Windows build and automatic tests with real raw files.
- The Mac app in CI. Its tests of projects, masks and charts draw nothing, so split them from
  the drawing tests, which need Metal and a desktop.
