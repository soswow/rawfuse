# One bracket from a tripod

This is the everyday case: one view and one bracket, without filters or masks. The example is a garden under a cloudy sky, in seven photos from 1/800 to 1/13 s.

## Fuse it

::::{tab-set}
:::{tab-item} Mac app
:sync: app

1. Drop the folder on the window. All seven photos appear with their exposure times.

   ![The photos in the Fuse panel](../img/hedge-view.webp)

2. Check that the bracket covers the scene. Click the photo with the shortest exposure and look at the brightest part, here the cloud. If you still see detail there, the shortest exposure is short enough. Then click the photo with the longest exposure. The shadows should show detail without much noise.
3. Leave **Camera** on *On a tripod*, and leave the settings at their defaults.
4. Press the **Fuse 7 Photos & Save** button.
:::
:::{tab-item} Command line
:sync: cli

```bash
rawfuse *.CR3 -o hedge.exr --flags
```

`--flags` adds channels to the EXR file that mark clipped, moved and repaired pixels. The checks below use them. Leave the option out if you only want the image.
:::
::::

```{figure} ../img/done.webp
:alt: The finished image

The finished image.
```

## Judge it

**1. Is anything clipped?** In *Inspect*, tick *Clipped everywhere*. On the command line, look at `clipped lower bounds` in the `result` line: it is the share of pixels that were clipped in every photo. In this example it is 0%. If the sun or a lamp is tinted red, it is brighter than the file says. Add shorter exposures, or [use a dark filter](sun-nd.md).

**2. Did something move?** Tick *Moved or flickered*, which tints these pixels yellow. It is normal to see this on leaves and at the edges of clouds. On the command line, look at `motion-rejected samples` in the `result` line, which is 0.158% in this example.

```{figure} ../img/flags.webp
:alt: Moved pixels tinted yellow

Leaves moved in the wind. For the yellow pixels, rawfuse used only the photos that agree with the reference photo.
```

If objects that cannot move, such as walls, are yellow along their edges, the camera itself moved. Set **Camera** to *Hand-held, align the photos* and fuse again: see [Hand-held brackets](hand-held.md).

**3. Were the exposures measured?** The log should say `exposure steps measured 6 of 6`, or whatever number of steps you have. For the steps that could not be measured, rawfuse uses the exposure times that the camera recorded. These are rounded, often by 0.05 to 0.1 stops, which can leave faint steps in a smooth sky.

**4. Is the white balance right?** By default rawfuse uses the white balance that the camera recorded (the median of all photos). You can instead [name the light](../app/fuse.md#app-settings), such as `D55`, or [measure it with a colour chart](colour-chart.md).

## Keep the project

The app also saves a project file beside the image, here `0A1A8675-8681.project.json`. It stores the list of photos, the settings and the report, but not the photos themselves. To change a setting later, choose **File › Open Project…** and fuse again.
