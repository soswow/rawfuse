# Sun and sky with a dark filter

The sun is far brighter than the shortest exposure can hold. Without help it becomes a flat patch, much too dark, and an HDRI made that way casts weak, soft shadows. A second bracket through a neutral density (ND) filter records it.

The example is a sunset: seven photos from 1/320 to 0.8 s, and the same seven times through a filter sold as ND1000.

```{figure} ../img/sunset-sun.webp
:alt: The sun with and without the filtered bracket

At normal brightness both look alike. Six stops darker, the open bracket shows a flat star where the filtered one shows the disc of the sun.
```

Measured in the file, the sun's brightest pixel is 102 in the open bracket and **40,736** with the filtered one, 400 times more. As light in a 3D scene, that is the difference between haze and sunlight.

## Shoot

1. Shoot the normal bracket.
2. Put the filter on without moving the camera, and shoot the bracket again. Add longer exposures if you can.

[Which filter](shooting.md#which-filter) you need depends on the sun's height and your fastest shutter time.

## Fuse

::::{tab-set}
:::{tab-item} Mac app
:sync: app

1. Drop all photos together. The exposures start over, so the app offers to split them.

   ![The offer to split the photos](../img/p-split.webp){.panel}

   Press **Split into 2 Brackets**. The picture is from another example with three.

2. Give the brackets names, such as `open` and `nd`. The normal one must be first; the arrow moves a bracket up.

3. Turn on **Dark filter (ND)** in the second. *Measure its strength* is on by itself.

   ![The filtered bracket](../img/p-bracket.webp){.panel}

4. If the filter does not cover the whole picture, [mark the part it covers](sun-blocked.md#the-filters-area).

5. Press **Fuse 14 Photos & Save**.
:::
:::{tab-item} Command line
:sync: cli

Write a [brackets file](../cli/groups.md) beside the photos, `sunset.json`:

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
rawfuse --groups sunset.json -o sunset.exr --flags
```
:::
::::

## Check

**The strength of the filter.** *Inspect* shows it beside the bracket's name, and the log says:

```{code-block} text
:class: wrap

rawfuse: nd: ev R 10.27 G 10.28 B 10.19 EV measured against open on 2,878/14,071/3,308 R/G/B sites
```

So the filter takes 10.2 to 10.3 stops, and slightly less blue. Its label promises 10. Trusting the label would have made the sun almost 20% too dark.

**The sun.** Tick *Clipped everywhere* and zoom in on the sun. No red means that the filtered bracket recorded it completely. If its core is red, it was still too bright, and its value is a minimum: use a stronger filter or a shorter time.

**The warnings.** `10 of 241 calibration blocks differ from the group's ev by more than 0.25 EV` means that some small areas do not agree, here because clouds moved. A few are normal. If most differ, the filter covers only part of the view.

(typed-strength)=
## When the strength cannot be measured

The two brackets may have too little in common, and the fuse stops with *insufficient overlap with the calibration reference*. The message says how far apart the exposures are. Then:

- **Type the strength** if you know it. Turn off *Measure its strength* and enter it, such as `10.2`, or set `"ev": 10.2` in the file. A measurement from another day with the same filter is the best source, better than the label.
- Next time, shoot longer exposures through the filter.
