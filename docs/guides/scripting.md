# Many brackets from a script

The command line is well suited to repeated work. The examples are for the shell of macOS and Linux, and for Python.

## One folder per bracket

This loop expects one folder per bracket inside `shoot`, and writes one image per folder, such as `shoot/view1.exr`:

```bash
for folder in shoot/*/; do
  rawfuse -q "$folder"*.CR3 -o "${folder%/}.exr" --wb illuminant:D55 || echo "failed: $folder"
done
```

- `-q` leaves only warnings and errors.
- If you run the loop again, `rawfuse` refuses to replace an image that already exists. It prints *output already exists*, and the loop reports the folder as failed and goes on. Folders without an image are fused. Add `--force` to redo all of them.
- Run one at a time. A single fuse already uses the whole processor.
- The exit code of the program is 0 when it wrote the files and 2 when it did not. The part after `||` runs in the second case.

## Repeat what the app did

A project file of the app is also a [brackets file](../cli/groups.md). It contains the brackets, their filter settings and the paths of their masks, so you can fuse it from the command line:

```bash
rawfuse --groups 0A1A8654-8674.project.json -o again.exr --flags
```

`rawfuse` does not read the settings, such as the white balance, from the project. Add them as options. The app shows the options under *The same on the command line*.

## Write a brackets file

This Python script writes a brackets file for a folder with 14 photos, of which the first seven were shot without the filter and the last seven through it:

```python
import json
from pathlib import Path

photos = [str(p) for p in sorted(Path(".").glob("*.CR3"))]
json.dump({"groups": [
    {"name": "open", "frames": photos[:7]},
    {"name": "nd", "frames": photos[7:14], "ev": "auto"},
]}, open("brackets.json", "w"), indent=2)
```

## Make a mask

A mask can be any PNG, TIFF or EXR image with the size of the finished image. This script draws a white circle with a soft edge, for the area that a filter covers. It needs numpy and [Pillow](https://pillow.readthedocs.io/en/stable/) (`python3 -m pip install numpy pillow`):

```python
import numpy as np
from PIL import Image

height, width = 5496, 3670        # the finished image's size, upright
row, col, radius, feather = 1470, 1690, 300, 60
y, x = np.mgrid[:height, :width]
distance = np.hypot(y - row, x - col)
mask = np.clip((radius - distance) / feather, 0, 1)
Image.fromarray((mask * 255).round().astype(np.uint8)).save("nd-valid-mask.png")
```

## Check the results

The command line writes a JSON report beside each image. This script goes through all reports in a folder and lists the measured exposure steps and the warnings. The folder must not contain other JSON files, such as projects of the app or brackets files:

```python
import json
from pathlib import Path

for path in sorted(Path("shoot").glob("*.json")):
    report = json.loads(path.read_text())
    steps = [s for g in report["groups"] for s in g["exposure_steps"]]
    measured = sum(s["measured_ratio"] is not None for s in steps)
    print(f"{path.stem}: {measured} of {len(steps)} steps measured, {len(report['warnings'])} warnings")
    for warning in report["warnings"]:
        print("   ", warning)
```

[Output files](../cli/outputs.md) describes the report and how to read the flags.

## Reuse a measurement

If a scene has too little detail to measure the colour fringes or the sensor's response, use the report of another bracket from the same camera:

```bash
rawfuse wall-*.CR3 -o wall.exr --ca garden.json --response garden.json
```

`--ca` needs the same lens, focus and aperture, and `--response` the same ISO.
