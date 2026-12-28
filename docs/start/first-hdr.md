# Your first HDR

[Install rawfuse](install.md), then choose raw photos of the same view, shot from a tripod at different exposure times. A single photo works for testing. Use at least two exposures to extend the range, and at least three for motion rejection. Five to seven are typical. The example is a garden in seven exposures, from 1/800 to 1/13 s. [Shooting for rawfuse](../guides/shooting.md) has advice for the camera.

::::{tab-set}
:::{tab-item} Mac app
:sync: app

1. Open Rawfuse. The window is still empty.

   ![The empty Rawfuse window](../img/empty.webp)

2. **Drop the raw photos, or their folder, on the window.** The app reads them from their folder and does not copy or change them. The list on the right shows each photo with its exposure time, and the photo with the middle exposure is displayed.

3. Look at *2. Save as*. By default the result is saved in the folder of the photos and named after the first and last one, such as `0A1A8675-8681.exr`. **Change…** picks another name or folder.

4. Press the **Fuse 7 Photos & Save** button. The line above it shows what the program is doing. As a guide, seven 20-megapixel photos take about 7 seconds on an M1 Pro.

   ![Progress while fusing](../img/p-fusing.webp){.panel}

5. The finished image opens under *Inspect*. Drag the slider below the image to look into the dark and the bright parts. This changes only what you see, not the file.

   ![The finished image in Inspect](../img/inspect0.webp)
:::

:::{tab-item} Command line
:sync: cli

1. Put the photos of the bracket in a folder of their own, and go to this folder in the terminal. Then call `rawfuse` with the photos, in any order, and a name for the result. `*.CR3` stands for every Canon raw file in the folder; use the ending of your camera's files.

   ```bash
   rawfuse *.CR3 -o hedge.exr
   ```

2. While it works, the program reports what it measured:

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

   Only the first of the seven warnings is shown; there is one for each photo. It is harmless here: the lens is a manual one that does not report its aperture to the camera, and the aperture was the same in all photos. [Reading the output](#cli-messages) goes through the lines.

3. Open `hedge.exr` in a program that reads OpenEXR.
:::
::::

## What you have now

| File | What it is |
|---|---|
| `….exr` | the image: linear, ACES AP0, turned upright |
| `….project.json` (app) | paths to photos and masks, the settings and the report. Open it to go on later |
| `….json` (command line) | the report: the measured exposures, noise and colour matrix, the settings used and the warnings |

## Use it in another program

- **Colour space:** set the file's colour space to *ACES2065-1* (*ACES AP0*, linear). In Blender, for example, this is the *Color Space* of an [Environment Texture](https://docs.blender.org/manual/en/latest/render/shader_nodes/textures/environment.html) or Image Texture node.
- **Brightness:** the value 1 is a white object that just reaches the clipping level of the sensor at the bracket's middle exposure. The sun and lamps have much higher values. If the image is too dark or too bright for your scene, change the exposure in the other program. [`--normalize`](#opt-normalize) offers other scales, and a [colour chart](../guides/colour-chart.md#use-the-brightness) can fix the brightness to the scene.
- **Projection:** the image keeps the projection of the lens, for example that of a [fisheye](https://en.wikipedia.org/wiki/Fisheye_lens). rawfuse does not correct distortion. To make a panorama from several views, use a [stitching](https://en.wikipedia.org/wiki/Image_stitching) program.

## If it looks wrong

- It looks too dark or too bright: this is only the display exposure. Press the **Auto** button below the image, or change the exposure in the program you view it with.
- Something moved, or edges are doubled: see [Hand-held brackets](../guides/hand-held.md) for a moving camera and [Troubleshooting](../help/troubleshooting.md) for the rest.
- The sun is a flat patch without detail: it was clipped even in the shortest photo. See [Sun and sky with a dark filter](../guides/sun-nd.md).
