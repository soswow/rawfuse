# Many brackets from a script

The command line suits repeated work. These examples are for the shell of macOS and Linux.

## One folder per bracket

```bash
for folder in shoot/*/; do
  rawfuse -q "$folder"*.CR3 -o "${folder%/}.exr" --wb illuminant:D55 || echo "failed: $folder"
done
```

- `-q` leaves only warnings and errors.
- An image that already exists is an error, so finished folders are skipped when you run it again. Add `--force` to redo them.
- Run one at a time. A single fuse already uses the whole processor.
- The program ends with code 0 when it wrote the files and with 2 when it did not.

## Repeat what the app did

The project file is a [brackets file](../cli/groups.md), so all brackets, filters and masks painted in the app are there:

```bash
rawfuse --groups 0A1A8654-8674.project.json -o again.exr --flags
```

The settings are not read from it. *The same on the command line* in the app shows them as options.

## Write a brackets file

A sweep of photos that alternates between an open and a filtered bracket of seven:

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

Any image of the right size works. This one is a soft circle, white inside, for the area that a filter covers:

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

Each image has a report beside it. This lists what went wrong in a folder of them:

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

[What it writes](../cli/outputs.md) describes the report and how to read the flags.

## Lend a measurement

What one bracket measured can serve another from the same camera:

```bash
rawfuse wall-*.CR3 -o wall.exr --ca garden.json --response garden.json
```

`--ca` needs the same lens, focus and aperture, and `--response` the same ISO.
