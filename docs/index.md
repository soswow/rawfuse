---
hide-toc: true
---

# rawfuse

```{figure} img/hero.webp
:alt: Sunset over a valley, fused from fourteen raw photos
:width: 100%

One view, fourteen raw photos: seven exposures as they are and seven through a dark filter for the sun. The sun reaches about 40,000 in this file, where 1 is white in the middle exposure.
```

**rawfuse turns a bracket of raw photos into one linear HDR image**, an OpenEXR file whose numbers are proportional to the light that reached the camera. It is made for work where that matters: HDRIs that light a 3D scene, measurements of light, and colour that has to match.

It comes as a command-line program, `rawfuse`, and as a Mac app, *Rawfuse*, that puts a window around the same program. Both give the same result.

::::{grid} 1 1 2 2
:gutter: 3

:::{grid-item-card} Start here
:link: start/first-hdr
:link-type: doc

Install it, fuse your first bracket and see what is in the file.
:::

:::{grid-item-card} Guides
:link: guides/index
:link-type: doc

Whole jobs from the shoot to the finished file: the sun, a dark filter, a colour chart, a hand-held camera and more.
:::

:::{grid-item-card} The Mac app
:link: app/index
:link-type: doc

Every screen, button and field.
:::

:::{grid-item-card} The command line
:link: cli/index
:link-type: doc

Every option, the brackets file and the files it writes.
:::
::::

## What it does differently

- **It merges before it develops.** Most HDR programs develop each photo to colour first and merge the results. rawfuse merges the sensor's own readings, one by one, and makes colour from them once, at the end.
- **It measures instead of trusting labels.** A shutter set to 1/125 s may really open for 1/131 s. rawfuse compares the photos with each other to find the real exposures, the noise, how straight the sensor's response is, and how far the lens spreads its colours.
- **It takes several brackets of one view.** One may be shot through a dark filter to record the sun, another with the sun covered to keep its glare out. Masks say where each can be trusted.
- **It says what it does not know.** Pixels that were clipped, moved or filled in are flagged, and any pixel can be traced back to the raw numbers.

```{toctree}
:hidden:
:caption: Start here

start/ideas
start/install
start/first-hdr
```

```{toctree}
:hidden:
:caption: Guides

All guides <guides/index>
guides/shooting
guides/tripod
guides/sun-nd
guides/sun-blocked
guides/hand-held
guides/colour-chart
guides/several-views
guides/foliage
guides/dual-fisheye
guides/luminance
guides/odd-pixel
guides/scripting
```

```{toctree}
:hidden:
:caption: The Mac app

Overview <app/index>
app/window
app/fuse
app/inspect
app/masks
app/colour-check
app/projects
app/shortcuts
```

```{toctree}
:hidden:
:caption: The command line

Overview <cli/index>
cli/options
cli/groups
cli/outputs
cli/colorchecker
```

```{toctree}
:hidden:
:caption: Help and background

help/troubleshooting
help/glossary
The algorithm <ALGORITHM>
Design of the alignment <ALIGNMENT>
```
