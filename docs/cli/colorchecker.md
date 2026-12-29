# The colour chart tool

`tools/colorchecker.py` measures how accurate the colours of a fused image are. It reads the patches of a [colour chart](https://en.wikipedia.org/wiki/ColorChecker) in the image and compares them with the chart's reference colours. The *Colour check* panel of the app runs the same tool. It needs Python with numpy and OpenImageIO, and an image in ACES AP0, the default of rawfuse.

Run this example from the root of the rawfuse checkout and adjust the path to `chart.exr`. After `cmake --install`, the script is also available under `share/rawfuse/colorchecker.py` in the installation prefix.

```bash
python3 tools/colorchecker.py chart.exr --chart spydercheckr24 --corners 3727,1701 3536,1761 3527,2230 3723,2271 --overlay boxes.png
```

```{figure} ../img/chart-overlay.webp
:alt: A chart with a box on each patch

The image written by `--overlay`. Every box must lie completely inside its patch.
```

The tool prints one line per patch and then a summary. `dE00` is the [CIEDE2000 colour difference](https://en.wikipedia.org/wiki/Color_difference); about 1 is barely visible:

```text
dE00 as rendered              mean 3.72  median 3.50  max 7.09 (classic dark skin)
dE00 with greys made neutral  mean 2.85  median 2.72  max 6.81 (card black)
dE00 and glare removed        mean 2.01  median 1.91  max 6.06 (primary orange)
remaining cast on greys: R x 1.0268, B x 0.9306 would make them neutral
for this light, fuse with --wb custom:1.9642,1.0000,1.4729
and with --normalize custom:0.01339, which gives a surface that reflects all light the value 1
glare on the chart: 4.2% of a white surface (much: the chart mirrors a bright surface, so trust only the last dE00 line)
```

[Colour that matches a chart](../guides/colour-chart.md) says what to make of these numbers.

## Options

### `--corners ROW,COL ROW,COL ROW,COL ROW,COL`

The centres of the four corner patches: top left, top right, bottom right and bottom left of the chart when you hold it upright. Keep this order even if the chart lies sideways or upside down in the picture. Rows and columns count from 0 at the top left of the image. Required.

| Chart, held upright | The four corners in this order |
|---|---|
| ColorChecker Classic | dark brown, blue-green, black, white |
| SpyderCheckr 24, logo top right | white, blue-green, brown, black |

### `--bend ROWS,COLS`

A [fisheye lens](https://en.wikipedia.org/wiki/Fisheye_lens) shows straight lines as curves, so the patches between the corners are not where straight lines put them. Give the distance in pixels by which the middle of the chart is shifted, first down and then to the right. Write it with an equals sign, because a negative number would look like an option: `--bend=12.8,-0.9`. The shift is largest in the middle of the chart and zero at the corners. The default is `0,0`.

In the app you drag the middle of the chart instead. A saved project holds the numbers as `bend`, below `chart`.

### `--box PERCENT`

The width of the measured boxes, as a percentage of the distance between the centres of two neighbouring patches. The default is `40`. The command accepts values greater than 0 and up to 100. The app's slider ranges from 10 to 80.

Use a smaller number if a box touches the edge of its patch, a shadow or a reflection. Larger boxes average more pixels, which helps if the image is noisy or the chart is small in it. A saved project of the app holds the number as `box`, below `chart`, if it is not 40.

### `--chart classic|spydercheckr24|CSV`

**`classic`** is the ColorChecker Classic from X-Rite or Calibrite (November 2014 and newer), and `spydercheckr24` is the SpyderCheckr 24 from Datacolor. Both are stored as colours under [D50](https://en.wikipedia.org/wiki/Standard_illuminant) light. Those of the ColorChecker Classic were published by the manufacturer. Those of the SpyderCheckr 24 were measured on one card with a [spectrophotometer](https://en.wikipedia.org/wiki/Spectrophotometry), because they fit photographs better than Datacolor's data sheet. The path of a CSV file uses your own measurements of a chart instead, with at least two rows and two columns. Include a neutral patch with reference L* above 30 to set the exposure.

(measured-patches)=
Include one row for each patch. Use integer `chart_row` and `chart_col` indices starting at 0 in the top left, with no gaps or duplicates. `patch_name` is optional. Supply at least ten wavelength columns named in nanometres, covering the visible range. Use one scale throughout the file. The tool treats values as percentages if the largest exceeds 2, otherwise as fractions. The first few columns look like this.

```text
patch_name,chart_row,chart_col,400,410,420,…
dark skin,0,0,0.055,0.058,0.061,…
```

The repository has a complete example: `charts/spydercheckr24-measured.csv` holds the reflectances behind the built-in SpyderCheckr 24. In light that is far from D50, such as lamplight, this file with `--light` is more accurate than the built-in colours. Two cards of the same model differ slightly, so measure your own card if you can.

With the SpyderCheckr 24 or your own measurements, the black patch is not used to calculate the glare if the chart has at least three other greys and one of them reflects less than 10% of the light. How dark a black patch looks depends on the angle of the light, and a spectrophotometer lights the patch at a different angle than your scene does.

### `--light D55|3200K|CSV`

The light on the chart. It is used only with your own measurements, to calculate the colours of the patches from their reflectances. The default is the light for which the image's colour matrix was made, or D50 if that is not known. A CSV file holds a measured spectrum with one column per wavelength.

### `--light-row LIGHT_ROW`

Which measurement in the light CSV to use. The first row after the header is **1**, the default.

### `--lux LUX`

The [illuminance](https://en.wikipedia.org/wiki/Illuminance) in lux that you measured at the chart. The tool then prints the [`--luminance-constant`](#opt-luminance-constant) for this camera and lens. If the lens does not report its aperture, fuse the image with [`--f-number`](#opt-f-number) first. The tool cannot calculate a constant from an assumed aperture.

### `--overlay OVERLAY`

Write a PNG or JPEG with the measured boxes. They are turned and distorted like the chart. Always look at it once.

### `--json JSON`

Write the measurements, summary and suggestions to a separate file, such as `--json chart-check.json`. Choose distinct paths for this file and the overlay. Existing output files are replaced. Keep the input image, original report, project and CSV files separate.

### `--report REPORT`

The report or project that belongs to the image. The tool first looks beside the image for the file named in its header, then tries `NAME.project.json` and `NAME.json`. Give the path explicitly if the report is in another folder. Without a report you can compare colours, but the tool cannot suggest a white balance and brightness or calculate the luminance constant.

### `--database DATABASE`

The folder with the database of rawtoaces. It is needed only with your own measurements of a chart. By default the tool looks in `RAWTOACES_DATA_PATH`, or else in `/usr/local/share/rawtoaces/data` and `/opt/homebrew/share/rawtoaces/data`.
