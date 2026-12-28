# One bracket from a tripod

The everyday case: one view, one bracket, nothing in the way. The example is a garden with clouds, seven photos from 1/800 to 1/13 s.

## Fuse it

::::{tab-set}
:::{tab-item} Mac app
:sync: app

1. Drop the folder on the window. All seven photos appear with their exposure times.

   ![The photos in the Fuse panel](../img/hedge-view.webp)

2. Click the darkest photo and look at the brightest part of the scene, here the cloud. If it is not white there, the bracket is short enough. Then click the brightest one and look at the shadows.
3. Leave *Camera* on *On a tripod*, and the settings as they are.
4. Press **Fuse 7 Photos & Save**.
:::
:::{tab-item} Command line
:sync: cli

```bash
rawfuse 0A1A8675.CR3 0A1A8676.CR3 0A1A8677.CR3 0A1A8678.CR3 0A1A8679.CR3 0A1A8680.CR3 0A1A8681.CR3 -o hedge.exr --flags
```

`--flags` records what the app shows under *Flags*. Leave it out if you only want the picture.
:::
::::

```{figure} ../img/done.webp
:alt: The finished image

The finished image.
```

## Judge it

**1. Is anything clipped?** In *Inspect*, tick *Clipped everywhere*. On the command line look at `clipped lower bounds` in the `result` line. This bracket has none. If the sun or a lamp is red, its real brightness is missing: shoot shorter, or [use a filter](sun-nd.md).

**2. Did something move?** Tick *Moved or flickered*. Yellow leaves and cloud edges are normal. Here it is 0.16% of the picture.

```{figure} ../img/flags.webp
:alt: Moved pixels tinted yellow

Leaves moved in the wind. In the yellow pixels only the photos that agree were used.
```

If still things such as walls are yellow along their edges, the camera moved. Try [Hand-held](hand-held.md).

**3. Were the exposures measured?** The log should say `exposure steps measured 6 of 6`, or whatever number of steps you have. If fewer were measured, the rest rely on the camera's labels, and faint steps in smooth skies are possible.

**4. Is the light the right colour?** The white balance is what the camera chose. To set it by a known light or a chart see [Colour that matches a chart](colour-chart.md).

## Keep the project

`0A1A8675-8681.project.json` beside the image holds the photos, the settings and the report. Open it later to change a setting and fuse again.
