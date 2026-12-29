---
hide-toc: true
---

# rawfuse

```{figure} img/hero.webp
:alt: Sunset over a valley, fused from fourteen raw photos
:width: 100%

One view, fourteen raw photos: seven exposures as they are and seven through a dark filter for the sun. The sun reaches a value of about 40,000 in the fused file. The value 1 is the brightest white that the bracket's middle exposure could record.
```

**rawfuse turns a bracket of raw photos into one linear HDR image**, an [OpenEXR](https://openexr.com/en/latest/TechnicalIntroduction.html) file whose pixel values are proportional to the light that reached the camera. Use it where that proportion matters: for HDRIs that light a 3D scene, for measuring light, and for colours that must match between images.

It comes as a command-line program, `rawfuse`, and as a Mac app, *Rawfuse*, which runs the same program from a graphical window. Both give the same result.

::::{grid} 1 1 2 2
:gutter: 3

:::{grid-item-card} Start here
:link: start/first-hdr
:link-type: doc

Install rawfuse, fuse your first bracket and see what is in the file.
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

- **It merges before it develops.** Most HDR programs first convert each raw photo to a colour image and then merge those images. rawfuse merges the raw sensor readings pixel by pixel and converts the result to colour once, at the end.
- **It measures exposures instead of trusting the camera's settings.** A shutter set to 1/125 s may really open for 1/131 s. rawfuse compares the photos with each other to measure the real exposure ratios, the noise and the linearity of the sensor. It also measures the [chromatic aberration](https://en.wikipedia.org/wiki/Chromatic_aberration) of the lens in the merged image.
- **It takes several brackets of one view.** One may be shot through a dark filter to record the sun, another with the sun covered to keep its glare out. Masks say where each can be trusted.
- **It says what it does not know.** You can trace any pixel back to its raw readings. The app saves flags for clipping, movement and repairs by default. On the command line, add [`--flags`](#opt-flags) to save them.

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
