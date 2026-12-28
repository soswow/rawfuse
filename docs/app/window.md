# The window

```{figure} ../img/tour.webp
:alt: The Rawfuse window with numbered parts
:width: 100%
```

1. **Title.** The result's name, and below it what is shown now: the size of the finished image, or the bracket and name of a single photo. During a fuse it says *Fusing …* or *Waiting: …*, also on the window's tab.
2. **Panels.** *Fuse*, *Inspect*, *Masks* and *Colour check*. ⌥⌘1 to ⌥⌘4 switch between them.
3. **Open Image** (⌘O). Opens a fused EXR, or shows one raw photo without adding it to the fuse.
4. **The image.** Always linear data with a display exposure on top. Drop photos, folders, an EXR or a project anywhere on it.
5. **The panel's fields.** Drag its left edge to make it wider.
6. **Exposure.** Brightens or darkens the picture on the screen. The file is never changed. *Auto* places the middle brightness of the scene at middle grey (⌘\\). ⌘] and ⌘[ change it by half a stop.
7. **Channel.** *Colour*, or only *Red*, *Green* or *Blue* in grey.
8. **HDR.** On a screen that can go brighter than white, highlights are shown brighter, as far as the screen allows. Off, they are cut at white.
9. **Zoom.** *Fit* shows the whole image (⌘0) and *1:1* its actual pixels (⌘1). To their left, while the pointer is over the image, are the row, the column and the linear values under it.
10. **The last fuse.** Its state, its *Log*, a button that shows the file in the Finder, and *View*, which goes back to the finished image after you looked at a photo.
11. **Fuse & Save.** Makes the image. Always in view in the Fuse panel.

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
