# Your first HDR

You need one bracket: at least two or three raw photos of the same view from a tripod, at different exposure times. The example is a garden in seven exposures, from 1/800 to 1/13 s. [Shooting for rawfuse](../guides/shooting.md) has advice for the camera.

::::{tab-set}
:::{tab-item} Mac app
:sync: app

1. Open Rawfuse. The window waits for photos.

   ![The empty Rawfuse window](../img/empty.webp)

2. **Drop the raw photos, or their folder, on the window.** They are read where they are; nothing is copied. The list on the right shows each photo with its exposure, and the middle one opens for a look.

3. Look at *2. Save as*. By default the result is saved in the folder of the photos and named after the first and last one, such as `0A1A8675-8681.exr`. **Change…** picks another name or folder.

4. Press the **Fuse 7 Photos & Save** button. The line above it shows what the program is doing. As a guide, seven 20-megapixel photos take 7 to 10 seconds on an M1 Pro.

   ![Progress while fusing](../img/p-fusing.webp){.panel}

5. The finished image opens under *Inspect*. Drag the slider below the image to look into the dark and the bright parts. This changes only what you see, not the file.

   ![The finished image in Inspect](../img/inspect0.webp)
:::

:::{tab-item} Command line
:sync: cli

1. Give the program the photos, in any order, and a name for the result.

   ```bash
   rawfuse 0A1A86*.CR3 -o hedge.exr
   ```

2. It says what it found on the way:

   ```text
   rawfuse: read 7 frames in 1 group from Canon EOS R6 (5496x3670 RGGB), output turned upright
   rawfuse: plain: 7 frames, 1/800 s to 1/13 s; exposure steps measured 6 of 6 (largest correction 0.06 EV)
   rawfuse: plain: the shutter exposes the image unevenly, the first row by -0.26 EV and the last by 0.35 EV at 1/800 s; corrected in every frame
   rawfuse: the sensor is not quite linear: at 70% of its range R 4.1%, G 2.6%, B 4.9% against its lower levels; corrected in every frame
   rawfuse: noise: measured from frame pairs; ISO 100 shot 9.8e-06, read 5.9e-09 (optical black)
   rawfuse: plain: supplies 20,170,320 sites (reference)
   rawfuse: colour: --matrix auto uses the spectral solver, illuminant d55
   rawfuse: chromatic aberration: the lens puts red 0.79 px too far out and blue 0.85 px too far out at 2263 px from its centre and smears blue; corrected
   rawfuse: result: 0% of sites missing, 0% clipped lower bounds, 0.158% motion-rejected samples, 0% inconsistent
   rawfuse: wrote hedge.exr (ACES AP0, half float) and hedge.json in 7.3 s; 7 warnings follow
   rawfuse: warning: 0A1A8675.CR3: no f-number; assuming the reference aperture
   ```

   The warning is harmless here: the lens is a manual one that does not tell the camera its aperture. [Reading the output](#cli-messages) goes through the lines.

3. Open `hedge.exr` in a program that reads OpenEXR.
:::
::::

## What you have now

| File | What it is |
|---|---|
| `….exr` | the image: linear, ACES AP0, turned upright |
| `….project.json` (app) | the photos, masks and settings, and the report of the fuse. Open it to go on later |
| `….json` (command line) | the report: everything that was measured and decided |

## Use it in another program

- **Colour space:** set the file's colour space to *ACES2065-1* (*ACES AP0*, linear).
- **Brightness:** a white object just at the camera's limit in the middle exposure of the bracket has the value 1. The sun and lamps are far above. Raise or lower the exposure in the other program as you need. [`--normalize`](#opt-normalize) offers other scales.
- **Shape:** the image keeps the shape of the lens. Turning fisheye views into a panorama is a job for a stitching program.

## If it looks wrong

- Too dark or too bright: that is only the display. Press *Auto* below the image, or raise the exposure in your program.
- Something moved, or edges are doubled: see [Hand-held brackets](../guides/hand-held.md) for a moving camera and [Troubleshooting](../help/troubleshooting.md) for the rest.
- The sun is a flat patch: no photo was short enough. See [Sun and sky with a dark filter](../guides/sun-nd.md).
