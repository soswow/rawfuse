# Several views of one place

A panorama or a full HDRI needs several views, each with its own bracket. rawfuse makes one image per view, and a stitching program joins them. The images must match in white balance and brightness, or the seams show.

```{figure} ../img/patio.webp
:alt: Three fisheye views of a patio

Three views of a patio with a fisheye lens, all with the same white balance.
```

## Shoot

Use the same exposure times, aperture and ISO for every view. This matters: with the default *Brightness* the value 1 depends on the bracket's exposures. If they must differ, set *Brightness* to *Rate per second* (`--normalize none`) for all views.

## Fuse them as tabs

1. **Drop the folders of all views on Rawfuse's icon in the Dock.** Each opens as a tab. If all photos are in one folder, drop it on a window and press **Open as … Tabs**.

   ![Three views as tabs](../img/tabs.webp)

2. **Set the same white in every tab.** Under *Settings*, set *White* to *My multipliers* and type the same numbers in each, for example from a [colour chart](colour-chart.md). *Under a named light* with the same name works as well. Left on *As shot*, the views may differ, because the camera may have chosen differently for each.

   ![The white balance as multipliers](../img/p-white.webp){.panel}

3. Choose **Fuse › Fuse All Windows** (⌥⌘R). The tabs take turns.

   ![One tab fusing and two waiting](../img/tabs-fusing.webp)

## On the command line

With one folder per view:

```bash
for view in patio/*/; do rawfuse "$view"*.CR3 -o "${view%/}.exr" --wb custom:2.02,1,1.47; done
```

## Stitch

Give the EXR files to a stitching program that keeps linear data, and tell it that they are linear ACES AP0. Turn its exposure and colour corrections off: the images already match.

Only the view with the sun needs the extra brackets for it. Fuse that one with [three brackets](sun-blocked.md) and the others with one.

```{tip}
Colour fringes are measured in each view. If one view has little detail, such as a bare wall, give it the measurement of a neighbour from the same lens with `--ca neighbour.json`. In the app this goes in *Other options*. A project file works too.
```
