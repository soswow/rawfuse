# Colour check

The Colour check panel compares a photographed [colour chart](https://en.wikipedia.org/wiki/ColorChecker) with its reference colours. It shows how accurate the colours of the image are, and calculates the white balance and the brightness for the light. It needs a finished image in ACES AP0, the default. [Colour that matches a chart](../guides/colour-chart.md) goes through the whole job.

```{figure} ../img/colour-result.webp
:alt: A chart with measuring boxes and the result

A SpyderCheckr 24 after measuring. The boxes show where each patch was read.
```

The check needs Homebrew's Python with numpy and OpenImageIO:

```bash
brew install python numpy openimageio
```

## Chart

**Chart**
: *ColorChecker Classic* (X-Rite or Calibrite), *SpyderCheckr 24* (Datacolor), or *My measured patches* for a chart whose patches you measured with a spectrophotometer.

**Click the centre of the … corner patch**
: Click the centres of the four corner patches in the order the panel asks for. Go by their colours, because the chart may lie any way round:

  | | 1 | 2 | 3 | 4 |
  |---|---|---|---|---|
  | ColorChecker Classic | dark brown | blue-green | black | white |
  | SpyderCheckr 24 | white | blue-green, by the logo | brown | black |
  | My measured patches | top left | top right | bottom right | bottom left |

  Zoom in first, and lower the exposure if the patches look washed out. Drag still moves the image.

**The boxes and the ring**
: After the fourth click the app shows where it will read each patch. The boxes are turned and distorted like the chart. Every box must lie inside its patch. A [fisheye lens](https://en.wikipedia.org/wiki/Fisheye_lens) shows straight lines as curves, and then the boxes in the middle of the chart are off centre. Drag the ring in the middle of the chart until they are centred. The corners stay where they are. The ring works for each picture of a [dual-fisheye camera](../guides/dual-fisheye.md) too.

**The corners**
: Drag a marked corner to correct it. You can do this at any time, also before all four are marked. The boxes follow while you drag.

**Box size**
: The width of the boxes, as a percentage of the distance between the centres of two neighbouring patches. The default is 40%. Make the boxes smaller if they touch the edge of a patch, a shadow or a reflection. Larger boxes average more pixels, which helps if the image is noisy or the chart is small in it. The slider appears after the fourth click.

**Undo Last**, **Start Over**
: Take back the last click, or all of them. Both also remove the bend.

**Remove Bend**
: Put the boxes back on straight lines.

```{figure} ../img/colour-marks.webp
:alt: Two of four corners marked

Two corners marked, two to go.
```

The app remembers the marks, the bend and the box size for the photos of this bracket and for every image fused from them, so you do not have to mark the chart again after the next fuse. They are also saved in the project.

## Reference

If you choose *My measured patches*, two more fields appear:

**Patches**
: A CSV file with your measured reflectances. [The format](../cli/colorchecker.md#measured-patches) is explained with the command-line tool. The file `charts/spydercheckr24-measured.csv` in the source code of rawfuse is a complete example. It holds the measurements behind the built-in *SpyderCheckr 24*, so you do not need it for that chart in daylight.

**Light**
: The light on the chart, which is needed to calculate the colours of the patches from their reflectances. *As the image assumed* uses the light that the colour matrix was made for. *Named* takes a [standard illuminant](https://en.wikipedia.org/wiki/Standard_illuminant) or colour temperature, such as `D55` or `3200K`. *My measured spectrum* reads a CSV file; *Row in the file* selects the spectrum.

For every chart:

**Lux at the chart**
: The [illuminance](https://en.wikipedia.org/wiki/Illuminance) in lux that you measured at the chart with a light meter. Optional. The app uses it to calculate the constant for [luminance in cd/m²](../guides/luminance.md). If the lens does not report its aperture, the image must have been fused with [`--f-number`](#opt-f-number).

**Measure**
: Starts the check. It takes a moment.

![The question whether the chart is another one](../img/p-suggest.webp){.panel}

If the colours fit another chart or another order of the corners much better, the panel says so. The **Measure It That Way** button repeats the measurement with that chart or order.

## Result

![The result of the check](../img/p-chart.webp){.panel}

The numbers are **ΔE00**, the [CIEDE2000 colour difference](https://en.wikipedia.org/wiki/Color_difference), which describes how different two colours look. A difference of about 1 is barely visible. The table shows the mean of all patches:

| Row | Meaning |
|---|---|
| As rendered | the difference of the image as it is, apart from its overall brightness |
| Greys made neutral | the difference that remains after correcting the white balance |
| And glare removed | the difference that remains after also subtracting the light that the chart reflected |

**Glare on the chart**
: The light that the surface of the chart reflected towards the camera, as a percentage of a white surface. About 1% is good. The 4% in the picture is a lot: the chart was held by hand and reflected the open sky.

**White for this light** → *Use in Fuse*
: The three multipliers that make the greys neutral. The button enters them as *White: My multipliers* in the Fuse panel. Fuse again to apply them.

**Brightness for this light** → *Use in Fuse*
: The number that makes a surface that reflects all light have the value 1 in the image. The glare on the chart is left out of it. The button enters it as *Brightness: My number* in the Fuse panel. Copy it from there into other tabs whose photos were taken in the same light.

**Luminance constant** → *Use in Fuse*
: Shown when you gave the lux. The button sets *Brightness* to cd/m² with this constant.

## Patches

![All patches with their differences](../img/p-patches.webp){.panel}

For each patch the reference colour on the left and the photographed one on the right, then ΔE00 as rendered and, in grey, with neutral greys. An orange note marks a patch that could not be measured well. *uneven* means that the values inside the box vary by more than 5%, usually because the box overlaps the edge of the patch or a shadow. *clipped* means that the patch was too bright. Check that every box in the image lies completely inside its patch.
