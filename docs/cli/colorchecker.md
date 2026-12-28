# The colour chart tool

`tools/colorchecker.py` measures how accurate the colours of a fused image are. It reads the patches of a [colour chart](https://en.wikipedia.org/wiki/ColorChecker) in the image and compares them with the chart's reference colours. The *Colour check* panel of the app runs the same tool. It needs Python with numpy and OpenImageIO, and an image in ACES AP0, the default of rawfuse.

The tool is in the `tools` folder of the rawfuse source. Run the examples there, or give its full path.

```bash
python3 tools/colorchecker.py chart.exr --chart spydercheckr24 --corners 3727,1701 3536,1761 3527,2230 3723,2271 --overlay boxes.png
```

```{figure} ../img/chart-overlay.webp
:alt: A chart with a box on each patch

The image written by `--overlay`. Every box must lie completely inside its patch.
```

The tool prints one line per patch and then a summary. `dE00` is the [CIEDE2000 colour difference](https://en.wikipedia.org/wiki/Color_difference); about 1 is barely visible:

```text
dE00 as rendered              mean 5.07  median 4.64  max 10.91 (card black)
dE00 with greys made neutral  mean 3.95  median 3.55  max 10.45 (card black)
dE00 and glare removed        mean 2.89  median 2.30  max 10.74 (primary orange)
remaining cast on greys: R x 1.0398, B x 0.9069 would make them neutral
for this light, fuse with --wb custom:2.0110,1.0000,1.4489
glare on the chart: 6.2% of a white surface (much: the chart mirrors a bright surface, so trust only the last dE00 line)
```

[Colour that matches a chart](../guides/colour-chart.md) says what to make of these numbers.

## Options

### `--corners ROW,COL ROW,COL ROW,COL ROW,COL`

The centres of the four corner patches: top left, top right, bottom right and bottom left of the chart when you hold it upright. Keep this order even if the chart lies sideways or upside down in the picture. Rows and columns count from 0 at the top left of the image. Required.

| Chart, held upright | The four corners in this order |
|---|---|
| ColorChecker Classic | dark brown, blue-green, black, white |
| SpyderCheckr 24, logo top right | white, blue-green, brown, black |

### `--chart classic|spydercheckr24|CSV`

**`classic`** is the ColorChecker Classic from X-Rite or Calibrite, and `spydercheckr24` is the SpyderCheckr 24 from Datacolor. Both use the manufacturer's published colours for [D50](https://en.wikipedia.org/wiki/Standard_illuminant) light. The path of a CSV file uses your own measurements of a chart instead, with any number of patches in a rectangular grid.

(measured-patches)=
The CSV file has one line per patch. The columns are `patch_name`, `chart_row` and `chart_col`, both counted from 0 at the top left, and one column for each wavelength, named by its number in nm. The values are reflectances, either in percent or from 0 to 1:

```text
patch_name,chart_row,chart_col,400,410,420,…
dark skin,0,0,0.055,0.058,0.061,…
```

### `--light D55|3200K|CSV`

The light on the chart. It is used only with your own measurements, to calculate the colours of the patches from their reflectances. The default is the light for which the image's colour matrix was made, or D50 if that is not known. A CSV file holds a measured spectrum with one column per wavelength.

### `--light-row LIGHT_ROW`

Which row of that file to use. Default **1**.

### `--lux LUX`

The [illuminance](https://en.wikipedia.org/wiki/Illuminance) in lux that you measured at the chart. The tool then prints the [`--luminance-constant`](#opt-luminance-constant) for this camera and lens. If the lens does not report its aperture, fuse the image with [`--f-number`](#opt-f-number) first; otherwise the constant is wrong.

### `--overlay OVERLAY`

Write a PNG or JPEG with the measured boxes. Always look at it once.

### `--json JSON`

Also write the results as JSON.

### `--report REPORT`

The report or project that belongs to the image. By default, the tool uses the report whose name is stored in the header of the image.

### `--database DATABASE`

The folder with the database of rawtoaces. It is needed only with your own measurements of a chart. By default the tool looks in `RAWTOACES_DATA_PATH`, or else in `/usr/local/share/rawtoaces/data` and `/opt/homebrew/share/rawtoaces/data`.
