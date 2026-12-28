# Colour check

Compares a photographed colour chart with its reference colours, says how far the image is off, and finds the white balance for the light. It works on a finished image in ACES. [Colour that matches a chart](../guides/colour-chart.md) goes through the whole job.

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
: *ColorChecker Classic* (X-Rite or Calibrite), *SpyderCheckr 24* (Datacolor), or *My measured patches* for any chart of 24 patches that you measured yourself.

**Click the centre of the … corner patch**
: Click the centres of the four corner patches in the order the panel asks for. Go by their colours, because the chart may lie any way round:

  | | 1 | 2 | 3 | 4 |
  |---|---|---|---|---|
  | ColorChecker Classic | dark brown | blue-green | black | white |
  | SpyderCheckr 24 | white | blue-green, by the logo | brown | black |

  Zoom in first, and lower the exposure if the patches look washed out. Drag still moves the image.

**Undo Last**, **Start Over**
: Take back the last click, or all of them.

```{figure} ../img/colour-marks.webp
:alt: Two of four corners marked

Two corners marked, two to go.
```

The marks are remembered for all photos of the same tripod setup and for results fused from them. They are also kept in the project.

## Reference

With *My measured patches* there are more fields:

**Patches**
: A CSV file with your measured reflectances. [The format](../cli/colorchecker.md#measured-patches) is explained with the command-line tool.

**Light**
: The light on the chart: *As the image assumed*, *Named* with a *Name* such as `D55` or `3200K`, or *My measured spectrum* with a CSV file and the *Row in the file*.

For every chart:

**Lux at the chart**
: The illuminance you measured there with a light meter. Optional. It gives the constant for [output in cd/m²](../guides/luminance.md).

**Measure**
: Starts the check. It takes a moment.

![The question whether the chart is another one](../img/p-suggest.webp){.panel}

If another chart, or another order of the corners, fits much better, the panel says so and *Measure It That Way* tries it.

## Result

![The result of the check](../img/p-chart.webp){.panel}

The numbers are **ΔE00**, a measure of how different two colours look. About 1 is barely visible.

| Row | Means |
|---|---|
| As rendered | the image as it is, apart from its overall brightness |
| Greys made neutral | what remains after correcting the white balance |
| And glare removed | what remains after also taking away light that the chart mirrored |

**Glare on the chart**
: Light mirrored by the chart, as a share of white. Around 1% is good. The 6% in the picture is a lot: the chart was held in the hand and mirrored the open sky.

**White for this light** → *Use in Fuse*
: The three multipliers that make the greys neutral. The button enters them as *White: My multipliers* in the Fuse panel. Fuse again to apply them.

**Luminance constant** → *Use in Fuse*
: Shown when you gave the lux. The button sets *Brightness* to cd/m² with this constant.

## Patches

![All patches with their differences](../img/p-patches.webp){.panel}

For each patch the reference colour on the left and the photographed one on the right, then ΔE00 as rendered and, in grey, with neutral greys. Orange notes, such as *uneven*, mean that the box probably does not sit on a single patch. Check that every box in the image lies inside its patch.
