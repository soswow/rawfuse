"""Makes a small synthetic bracket and runs the Mac app's tests on it: check.py TESTS RAWFUSE"""

import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path.insert(0, str(ROOT / "tests"))
from synthetic import dng  # noqa: E402

tests, rawfuse = (str(Path(p).resolve()) for p in sys.argv[1:3])
with tempfile.TemporaryDirectory(prefix="rawfuse-mac-") as folder:
    folder = Path(folder).resolve()
    (folder / "bracket").mkdir()
    for name, seconds in (("a1", 100), ("a2", 25), ("a10", 6)):  # 1/100, 1/25 and 1/6 s
        dng(folder / "bracket" / f"{name}.dng", (1, seconds),
            lambda y, x, c: (2 + math.sin(x / 7) + math.cos(y / 5)) * (0.8, 1, 0.6)[c] * (30 if x > 90 else 1) / seconds)
    sys.exit(subprocess.run([tests, str(folder)], env={**os.environ, "RAWFUSE_TOOL": rawfuse}).returncode)
