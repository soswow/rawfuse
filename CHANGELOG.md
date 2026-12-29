# Changes

Each version has a section here, and its text is also the text of the [release](https://github.com/soswow/rawfuse/releases). Add what users will notice under `## Unreleased` while working on the next one.

## 0.3.0 (2026-12-29)

The first version to download. rawfuse merges a bracket of Bayer raw photos into one linear HDR image, in the OpenEXR format.

- **Merges raw sensor readings** before demosaicing, and converts them to ACES colours once, at the end.
- **Measures instead of trusting the camera's settings**: the exposure ratios, the noise, the sensor's response and the colour fringes of the lens.
- **Combines several brackets of one view**, such as one through a dark filter for the sun and one with the sun covered, with masks for where each may be used.
- **Aligns hand-held brackets** and leaves out things that moved.
- **Shows how each pixel was made**, with flags for clipping, movement and repairs.
- **A Mac app** to choose photos, paint masks, inspect the image and check its colours on a ColorChecker Classic, a SpyderCheckr 24 or a chart that you measured.

The colour check still needs Python from [Homebrew](https://brew.sh/): `brew install python numpy openimageio`.
