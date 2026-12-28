# The colour chart tool

`tools/colorchecker.py` measures how far an image from rawfuse is from a photographed chart with 24 patches. The *Colour check* panel of the app runs the same tool. It needs Python with numpy and OpenImageIO, and reads ACES images.

```bash
python3 tools/colorchecker.py chart.exr --chart spydercheckr24 --corners 3727,1701 3536,1761 3527,2230 3723,2271 --overlay boxes.png
```

```{figure} ../img/chart-overlay.webp
:alt: A chart with a box on each patch

The overlay. Every box must lie inside its patch.
```

It prints one line per patch and then:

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

The centres of the four corner patches: top left, top right, bottom right, bottom left of the chart *as printed*, whichever way it lies in the picture. Rows and columns count from 0 at the top left of the image. Required.

| Chart | The four corners |
|---|---|
| ColorChecker Classic | dark brown, blue-green, black, white |
| SpyderCheckr 24, logo top right | white, blue-green, brown, black |

### `--chart classic|spydercheckr24|CSV`

**`classic`** is the X-Rite or Calibrite ColorChecker Classic and `spydercheckr24` the Datacolor SpyderCheckr 24, both with their published colours for D50 light. A CSV file holds your own measurements.

(measured-patches)=
The CSV has one row per patch with the columns `patch_name`, `chart_row` and `chart_col`, counted from 0, and one column per wavelength in nm. Reflectances are in percent or from 0 to 1.

### `--light D55|3200K|CSV`

The light on the chart, for a chart you measured. Default: the light the image's matrix was made for, or D50. A CSV file holds a measured spectrum with one column per wavelength.

### `--light-row LIGHT_ROW`

Which row of that file to use. Default **1**.

### `--lux LUX`

The illuminance you measured at the chart. The tool then prints the [`--luminance-constant`](#opt-luminance-constant) for output in cd/m².

### `--overlay OVERLAY`

Write a PNG or JPEG with the measured boxes. Always look at it once.

### `--json JSON`

Also write the results as JSON.

### `--report REPORT`

The report or project that belongs to the image. Default: the one the image names.

### `--database DATABASE`

The folder with rawtoaces' data, when it is not in a usual place.
