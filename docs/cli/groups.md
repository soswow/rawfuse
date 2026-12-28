# The brackets file

`--groups FILE` reads several brackets of the same view from a JSON file. The Mac app's projects are such files too.

The simplest useful one adds a bracket through a dark filter and lets rawfuse measure the filter:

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

This one has the sun covered in the first bracket, the open sun in the second and a filter in the third:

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

1. **The first bracket is the main one.** It supplies every pixel that it measured properly. Its photos also set the white balance, the brightness scale and the orientation.
2. **Each later bracket fills what the ones before could not record**: clipped pixels, and pixels outside their masks.
3. **Inside its `contribution_mask`** a later bracket also replaces pixels that were measured properly.

A proper reading wins over one beside a clipped pixel, which wins over a clipped one.

## Rules

- Paths are relative to the folder of the file.
- `name` and `frames` are required for each group.
- An unknown key is an error, so a typing mistake is not missed.
- The file may also hold `chart`, `settings` and `result`, which the Mac app writes. The program ignores them: give the settings as [options](options.md).

## Keys of a group

### `name`

The bracket's name, for the messages and the report. Each must be different.

### `frames`

The list of raw photos, in any order. [`--reference`](#opt-reference) and `--wb frame:N` count in the order of the first group's list.

(ev)=
### `ev`

How much darker a filter made this bracket, in stops.

| Value | |
|---|---|
| left out | no filter |
| `"auto"` | measure it against another bracket |
| `9.8` | the same for all colours |
| `[10.27, 10.28, 10.19]` | for red, green and blue |

Numbers go from 0 to 64. To measure, at least 2,000 pixels per colour must be readable in both brackets. If there are fewer, the program stops and says how far the exposures are apart.

(calibration_reference)=
### `calibration_reference`

The name of the bracket without a filter that this one is measured against. Without the key it is the first. With the sun in view name the one that also sees the sun, because both then have the same glare.

With a typed `ev`, this key or a `calibration_mask` checks your number against the photos and warns when it is off by more than 0.2 stops.

### `match`

`"offset"`, the default, subtracts the smooth haze of glare that this bracket has and the ones before do not. `"none"` keeps its values as recorded. The first group is never changed.

## Masks

A mask is an image the size of the finished picture: PNG, TIFF or EXR, grey or RGB. White is selected and black is not. Without a mask everything is selected. The [Masks panel](../app/masks.md) of the app paints them.

(valid_mask)=
### `valid_mask`

Where this bracket can be used at all. Paint what is in the way black: a hand, a disc, the stick that holds it, or everything a filter does not cover. The app calls it *Usable area*.

(contribution_mask)=
### `contribution_mask`

Where this bracket replaces the ones before it, even if they measured the spot properly. Elsewhere it only fills. The app calls it *Area to replace*.

(calibration_mask)=
### `calibration_mask`

Limits where the filter's strength is measured. The app calls it *Area for measuring the filter*.

(drift_mask)=
### `drift_mask`

A part of the picture that these photos see *without* the filter, such as the uncovered lens of a camera with two. Comparing it with the reference shows how much the light itself changed between the brackets. More than 0.2 stops gives a warning, or an error when `ev` is a number. The app calls it *Unfiltered area*.

### Grey in a mask

In `valid_mask` and `contribution_mask`, grey is strength: white uses the bracket fully and half grey mixes it evenly with the others. That makes soft seams. Three things to know:

- Values count as they are in the file, without a gamma curve.
- Everything but pure black counts as usable. Keep the whole soft edge clear of what you want to hide.
- If a mask has only one value besides black, it is a plain selection, whatever the value.

The other two masks are always plain selections.
