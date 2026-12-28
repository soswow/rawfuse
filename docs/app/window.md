# The window

```{figure} ../img/tour.webp
:alt: The Rawfuse window with numbered parts
:width: 100%
```

1. **Title.** The name of the result. The line below it describes the displayed image: the size of the finished image, or the bracket and file name of a single photo. During a fuse, the title and the window's tab show *Fusing …* or *Waiting: …*.
2. **Panels.** *Fuse*, *Inspect*, *Masks* and *Colour check*. ⌥⌘1 to ⌥⌘4 switch between them.
3. **Open Image** (⌘O). Opens a fused EXR, or shows one raw photo without adding it to the fuse.
4. **The image.** The app displays the linear values of the file, brightened or darkened by the display exposure (6). You can drop photos, folders, an EXR or a project anywhere on it.
5. **The current panel.** It shows the fields of the panel chosen above. Drag its left edge to change its width.
6. **Exposure.** Brightens or darkens the picture on the screen only; the file never changes. The **Auto** button (⌘\\) sets the median brightness of the image to middle grey (0.18), or lower if too many highlights would be cut off. ⌘] and ⌘[ change the exposure by half a stop.
7. **Channel.** *Colour*, or only *Red*, *Green* or *Blue* in grey.
8. **HDR.** On an HDR screen, such as that of a MacBook Pro, values above 1 are shown brighter than white, as far as the screen allows. When HDR is off, everything above 1 is shown as white.
9. **Zoom.** *Fit* (⌘0) shows the whole image. *1:1* (⌘1) shows one image pixel per screen pixel. When the pointer is over the image, its row and column and the linear RGB values of that pixel are shown to the left of these buttons.
10. **The last fuse.** This line shows whether the image is up to date. It has three buttons: **Log** shows the messages of the program, the folder button shows the file in the Finder, and **View** returns to the finished image after you have looked at a photo.
11. **The Fuse & Save button.** Starts the fuse and saves the image. It stays visible while you scroll the Fuse panel.

## Moving around the image

| To | Do this |
|---|---|
| Move the image | Drag it, scroll with two fingers, drag with the middle mouse button, or use the arrow keys |
| Zoom | Pinch, turn the mouse wheel, or hold ⌘ and scroll with two fingers |
| Switch between the whole image and actual pixels | Double-tap with two fingers |
| Read a pixel | Click it while *Inspect* is open |

While a mask is open in *Masks*, a drag paints. Hold Space or ⇧ and drag to move the image there.

## Before the first photo

```{figure} ../img/empty.webp
:alt: The window before any photo is added
```

*Choose Photos…* adds raw photos to the fuse, and *Open an Image…* opens a finished EXR or shows a single raw photo. Dropping does the same: raw photos and folders go into the fuse, an `.exr` opens in Inspect and a `.project.json` opens as a project.

Raw files with these endings are recognised: `dng`, `cr2`, `cr3`, `nef`, `nrw`, `arw`, `raf`, `orf`, `rw2`, `pef`, `srw`, `3fr`, `iiq` and `raw`. The sensor must have the usual Bayer pattern of red, green and blue; Fujifilm's X-Trans is not supported.
