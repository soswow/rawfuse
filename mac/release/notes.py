#!/usr/bin/env python3
"""Prints the text of a release: notes.py v0.3.0 [Rawfuse.dmg]

Fails if the tag is not the version in CMakeLists.txt or CHANGELOG.md does not describe it."""

import hashlib
from pathlib import Path
import re
import subprocess
import sys

REPOSITORY = "https://github.com/soswow/rawfuse"
root = Path(__file__).resolve().parents[2]
tag = sys.argv[1]
version = re.search(r"project\(\w+ VERSION ([\d.]+)", (root / "CMakeLists.txt").read_text())[1]
if tag != f"v{version}":
    raise SystemExit(f"the tag is {tag}, but CMakeLists.txt has version {version}")
section = re.search(rf"^## {re.escape(version)}\b.*?\n(.*?)(?=^## |\Z)", (root / "CHANGELOG.md").read_text(encoding="utf-8"), re.M | re.S)
if not section or not section[1].strip():
    raise SystemExit(f"CHANGELOG.md has no text under ## {version}")
print(section[1].strip())

for image in map(Path, sys.argv[2:]):
    print(f"""
## Install

Download `{image.name}` below, open it and drag Rawfuse to Applications. It needs a Mac with Apple silicon and macOS 26 or newer.

Rawfuse is not notarised by Apple, so macOS refuses to open it the first time. Close that message, open **System Settings → Privacy & Security**, scroll down to **Security** and click **Open Anyway**. The [manual](https://soswow.github.io/rawfuse/start/install.html) has the details.

SHA-256: `{hashlib.sha256(image.read_bytes()).hexdigest()}`""")

tags = subprocess.run(["git", "tag", "--list", "v*", "--merged", tag, "--sort=-version:refname"], cwd=root, capture_output=True, text=True).stdout.split()
earlier = [t for t in tags if t != tag]
if earlier:
    print(f"\n[All changes since {earlier[0]}]({REPOSITORY}/compare/{earlier[0]}...{tag})")
