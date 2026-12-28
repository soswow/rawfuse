# Sun and sky with a dark filter

The sun is far brighter than the shortest exposure can record. In a normal bracket it is clipped: a flat patch whose value is much too low. An HDRI made from it lights a 3D scene too weakly, and the shadows are too soft. A second bracket through a [neutral density (ND) filter](https://en.wikipedia.org/wiki/Neutral-density_filter) records the sun.

The example is a sunset: seven photos from 1/320 to 0.8 s, and the same seven times through a filter sold as ND1000.

```{figure} ../img/sunset-sun.webp
:alt: The sun with and without the filtered bracket

The fused image without the filtered bracket and with it. At normal display exposure both look alike. With the display exposure lowered by six stops, the first shows only a flat, star-shaped patch, while the second shows the disc of the sun.
```

In the EXR file, the sun's brightest pixel has the value 102 when only the open bracket is fused, and **40,736** with the filtered one: 400 times (8.6 stops) more. In a 3D scene, that is the difference between hazy light and direct sunlight.

## Shoot

1. Shoot the normal bracket.
2. Put the filter on without moving the camera, and shoot the bracket again. Add longer exposures if you can.

[Which filter](shooting.md#which-filter) you need depends on the height of the sun, the aperture and your shortest exposure time.

## Fuse

::::{tab-set}
:::{tab-item} Mac app
:sync: app

1. Drop all photos on the window together. The app sees that the series of exposure times starts again from the beginning, and offers to split the photos into brackets.

   ![The offer to split the photos](../img/p-split.webp){.panel}

   Press the **Split into 2 Brackets** button. (The screenshot is from another example, which has three brackets.)

2. Give the brackets names, such as `open` and `nd`. The bracket without the filter must be the first; the **↑** button moves a bracket up.

3. Turn on **Dark filter (ND)** in the second bracket. *Measure its strength* is on by default.

   ![The filtered bracket](../img/p-bracket.webp){.panel}

4. If the filter does not cover the whole picture, [mark the part it covers](sun-blocked.md#the-filters-area).

5. Press the **Fuse 14 Photos & Save** button.
:::
:::{tab-item} Command line
:sync: cli

Write a [brackets file](../cli/groups.md), here `sunset.groups.json`, in the folder of the photos. `"ev": "auto"` tells rawfuse that the second bracket was shot through a filter, and to measure its strength:

```json
{
  "groups": [
    {
      "name": "open",
      "frames": ["0A1A5877.CR3", "0A1A5878.CR3", "0A1A5879.CR3", "0A1A5880.CR3",
                 "0A1A5881.CR3", "0A1A5882.CR3", "0A1A5883.CR3"]
    },
    {
      "name": "nd",
      "frames": ["0A1A5884.CR3", "0A1A5885.CR3", "0A1A5886.CR3", "0A1A5887.CR3",
                 "0A1A5888.CR3", "0A1A5889.CR3", "0A1A5890.CR3"],
      "ev": "auto"
    }
  ]
}
```

```bash
rawfuse --groups sunset.groups.json -o sunset.exr --flags
```

Keep `sunset.groups.json` as the input. The command writes its [report](../cli/outputs.md#the-report) to `sunset.json`.

If the filter does not cover the whole picture, also add a [`valid_mask`](sun-blocked.md#the-filters-area).
:::
::::

## Check

**The strength of the filter.** *Inspect* shows it beside the bracket's name, and the log says:

```{code-block} text
:class: wrap

rawfuse: nd: ev R 10.27 G 10.28 B 10.19 EV measured against open on 2,878/14,071/3,308 R/G/B sites
```

So the filter reduces red and green light by about 10.3 stops and blue by 10.2. It is sold as a 10-stop filter. With 10 stops instead of the measured strength, the sun would be about 17% too dark in red and green and 12% in blue, and so also slightly too blue.

**The sun.** Tick *Clipped everywhere* and zoom in on the sun. If nothing is tinted red, the filtered bracket recorded the whole sun. If the middle of the sun is tinted red, it was clipped even through the filter, and its true value is higher than the one in the file. Use a stronger filter or a shorter exposure time.

**The warnings.** `10 of 241 calibration blocks differ from the group's ev by more than 0.25 EV` means that the filter's strength was also measured in blocks of 64 × 64 pixels, and that 10 of them gave a clearly different value, here because clouds moved. A few such blocks are normal. If most blocks differ, the filter probably covers only part of the view: [mark that part](sun-blocked.md#the-filters-area).

(typed-strength)=
## When the strength cannot be measured

The strength is measured on pixels that both brackets recorded well, and at least 2,000 of each colour are needed. If there are fewer, the fuse stops with the error *insufficient overlap with the calibration reference*. The message also says how many stops are missing between the two brackets. You can then do one of two things:

- **Type the strength** if you know it. Turn off *Measure its strength* and enter it, such as `10.2`, or set `"ev": 10.2` in the file. The best source is the strength that rawfuse measured for the same filter in another set of photos. It is more accurate than the number printed on the filter.
- **Shoot again**, with longer exposures through the filter.
