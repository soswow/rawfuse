# Several views of one place

A panorama or a full HDRI needs several views, each with its own bracket. rawfuse makes one image per view, and a stitching program joins them. The images must match in white balance and brightness, or the seams show.

```{figure} ../img/patio.webp
:alt: Three fisheye views of a patio

Three views of a patio with a fisheye lens, all with the same white balance.
```

## Shoot

Use the same exposure times, aperture and ISO for every view. With the default *Brightness*, the value 1 stands for the bracket's middle exposure, so brackets with different exposures give images of different brightness. If the exposure times must differ, set **Brightness** to *Rate per second* (`--normalize none`) for all views, or to *My number* with the number from a [colour chart](colour-chart.md#use-the-brightness). Keep the aperture the same even then.

## Fuse them as tabs

1. **Drop the folders of all views on Rawfuse's icon in the Dock.** Each folder opens as a tab. If the photos of all views are in one folder, drop that folder on a window and press the **Open as … Tabs** button.

   ![Three views as tabs](../img/tabs.webp)

2. **Set the same white in every tab.** Under *Settings*, set *White* to *My multipliers* and type the same numbers in each, for example from a [colour chart](colour-chart.md). *Under a named light* with the same light in each tab works as well. With *As shot*, the views can differ in colour, because an automatic white balance may give a different result for each view.

   ![The white balance as multipliers](../img/p-white.webp){.panel}

3. Choose **Fuse › Fuse All Windows** (⌥⌘R) in the menu bar. The app fuses the tabs one after another.

   ![One tab fusing and two waiting](../img/tabs-fusing.webp)

## On the command line

This example expects one folder per view inside the folder `patio`, and writes one image per view, such as `patio/view1.exr`. Replace the three multipliers with [your own](colour-chart.md):

```bash
for view in patio/*/; do rawfuse "$view"*.CR3 -o "${view%/}.exr" --wb custom:2.02,1,1.47; done
```

## Stitch

Open the EXR files in a [stitching](https://en.wikipedia.org/wiki/Image_stitching) program that supports 32-bit linear images, and set their colour space to linear ACES AP0. Turn off its exposure and colour corrections, because the images already match.

Only the view that contains the sun needs the extra brackets. Fuse it from [three brackets](sun-blocked.md) and the other views from one. The first bracket sets the brightness scale, so its exposures must be the same as in the other views.

```{tip}
rawfuse measures the [colour fringes](foliage.md#colour-fringes) of the lens in each view separately, which needs fine detail. For a view with little detail, such as a bare wall, use the measurement of another view from the same lens: add `--ca` with the path of that view's report, such as `--ca /path/to/view1.json`. In the app, type this into *Other options*, with the full path. The project file of the other view works as well.
```
