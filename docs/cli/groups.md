# The brackets file

`--groups FILE` reads several brackets of the same view from a JSON file. The Mac app's projects are such files too.

Save the following example as `brackets.json` beside the photos. It adds a bracket through a dark filter and lets rawfuse measure its strength. Use a different name for the [report](outputs.md#the-report), which defaults to `sunset.json` for the command below.

```json
{
  "groups": [
    {"name": "open", "frames": ["0A1A5877.CR3", "0A1A5878.CR3", "0A1A5879.CR3"]},
    {"name": "nd", "frames": ["0A1A5884.CR3", "0A1A5885.CR3", "0A1A5886.CR3"], "ev": "auto"}
  ]
}
```

```bash
rawfuse --groups brackets.json -o sunset.exr
```

This file describes three brackets. In the first the sun is covered, in the second it is visible, and the third was shot through a filter:

```json
{
  "groups": [
    {
      "name": "blocked",
      "frames": ["0A1A8661.CR3", "0A1A8662.CR3", "0A1A8663.CR3"],
      "valid_mask": "blocked-valid-mask.png"
    },
    {
      "name": "open",
      "frames": ["0A1A8654.CR3", "0A1A8655.CR3", "0A1A8656.CR3"]
    },
    {
      "name": "nd",
      "frames": ["0A1A8668.CR3", "0A1A8669.CR3", "0A1A8670.CR3"],
      "valid_mask": "nd-valid-mask.png",
      "ev": "auto",
      "calibration_reference": "open"
    }
  ]
}
```

## How the brackets are put together

1. **The first bracket is the main one.** It supplies every pixel that it measured properly, which means neither clipped nor next to a clipped pixel. Its photos also determine the white balance, the brightness scale and the orientation of the image.
2. **Each later bracket fills what the ones before could not record**: clipped pixels, and pixels outside their masks.
3. **Inside its `contribution_mask`** a later bracket also replaces pixels that were measured properly.

If no bracket measured a pixel properly, a reading next to a clipped pixel is preferred to a clipped one.

## Rules

- Relative paths start from the folder of the brackets file, not from the folder in which you run the program. The projects of the Mac app use relative paths for files in or below their own folder, and full paths for all others.
- List 1 to 65,534 groups under `groups`, with up to 65,535 photos in total. Each group needs a unique nonempty `name` and a nonempty `frames` array. A photo can appear only once across all groups, even under another name or hard link.
- Put an unfiltered group first to open the file in the Mac app.
- An unknown key is an error, so that typing mistakes are noticed.
- The file may also hold `chart`, `settings` and `result`, which the Mac app writes. The program ignores them: give the settings as [options](options.md).

## Keys of a group

### `name`

The bracket's name, for the messages and the report. Each must be different.

### `frames`

The list of raw photos, in any order. [`--reference`](#opt-reference) and `--wb frame:N` count in the order of the first group's list.

(ev)=
### `ev`

How much darker a filter made this bracket, in stops.

| Value | Meaning |
|---|---|
| no `ev` key | the bracket was shot without a filter |
| `"auto"` | the strength is measured by comparing with another bracket |
| `9.8` | the strength is 9.8 stops for all colours |
| `[10.27, 10.28, 10.19]` | the strengths for red, green and blue |

Manual values range from 0 to 64 stops. Automatic calibration needs at least 2,000 distinct sensor sites per colour that both brackets recorded well. Repeated readings of a site count once. If the overlap is too small, automatic calibration fails. Supply a measured strength or shoot a wider range of exposures. See [attenuation calibration](../ALGORITHM.md#6-attenuation-calibration) for the selection rules.

(calibration_reference)=
### `calibration_reference`

The name of the bracket with which this one is compared to measure the filter. It must be a bracket without a filter. The default is the first bracket. If the sun is in the picture, name a bracket in which the sun is visible too, because both then contain the same proportion of glare.

`calibration_reference`, `calibration_mask` and `drift_mask` all require `ev`. Even `"ev": 0` marks a group as filtered, so leave the key out of the reference group. With a manual strength, any of these keys requests a check against the photos. Where enough sites overlap, rawfuse warns if the measured strength differs by more than 0.2 stops and keeps your value.

### `match`

How to treat [glare](https://en.wikipedia.org/wiki/Lens_flare) that this bracket has and the earlier ones do not. `"offset"`, the default, measures it where the brackets overlap and subtracts it. `"none"` keeps the values as recorded. The key has no effect on the first bracket. The app calls it *Even out glare*.

## Masks

A mask is an image the size of the finished picture: PNG, TIFF or EXR, grey or RGB. White is selected and black is not. For an RGB mask, the strongest of the first three channels sets the strength. Alpha is ignored. Without a `valid_mask` the whole image is usable. The other masks have the specific roles below. The [Masks panel](../app/masks.md) of the app paints them.

(valid_mask)=
### `valid_mask`

Where this bracket can be used at all. Paint what is in the way black: a hand, a disc, the stick that holds it, or everything a filter does not cover. The app calls it *Usable area*.

(contribution_mask)=
### `contribution_mask`

Where this bracket replaces the ones before it, when both measurements are equally good. A clipped reading cannot replace a clean one. Elsewhere it only fills. Without this mask, it only fills everywhere. The app calls it *Area to replace*.

(calibration_mask)=
### `calibration_mask`

Limits where the filter's strength is measured. The app calls it *Area for measuring the filter*.

(drift_mask)=
### `drift_mask`

A part of the picture that the filter does *not* cover, such as the picture of the second lens of a dual-fisheye camera. rawfuse compares this part with the reference bracket to see how much the light changed between the two. A change above 0.2 stops gives a warning with automatic calibration and an error with a manual strength, unless you pass [`--allow-scene-drift`](#opt-allow-scene-drift). The app calls it *Unfiltered area*.

### Grey in a mask

In `valid_mask` and `contribution_mask`, grey is strength: white uses the bracket fully and half grey mixes it evenly with the others. That makes soft seams. Three things to know:

- The pixel values of the mask are used as linear strengths. No gamma curve is removed: a value of 128 in an 8-bit PNG means 50%.
- Only readings of equal quality blend. If just one bracket measures a site, its value is used in full.
- Everything except pure black counts as usable. The whole soft edge must lie outside the object you want to hide.
- If the mask contains only black and one other value, it is a plain selection without mixing, even if that value is a grey.

The other two masks are always plain selections.
