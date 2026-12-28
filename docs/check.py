#!/usr/bin/env python3
"""Fails when the documentation and the program do not list the same things: the options of rawfuse
and of the chart tool, the keys of a brackets file, and the names of the flags."""
import re
import sys
from pathlib import Path

root = Path(__file__).parent.parent
read = lambda path: (root / path).read_text(encoding="utf-8")
problems = []


def compare(what, program, documented):
    problems.extend(f"{what} {name} is not documented" for name in sorted(program - documented))
    problems.extend(f"{what} {name} is documented but does not exist" for name in sorted(documented - program))


headings = lambda path: "\n".join(re.findall(r"^#+ .*$", read(path), re.M))
option = r"(?<![\w-])--?[a-zA-Z][\w-]*"
source = read("src/options.cpp")
parsed = set(re.findall(r'(?:\{|== )"(--?\w[\w-]*)"', source)) | {"--help", "--version", "-h"}
compare("Option", parsed, set(re.findall(option, headings("docs/cli/options.md"))))
in_help = set(re.findall(option, "\n".join(re.findall(r"^  (-.{0,33})", source, re.M))))
problems.extend(f"Option {name} is missing from --help" for name in sorted(parsed - in_help - {"--help", "--version", "-h"}))

compare("Chart tool option", set(re.findall(r'add_argument\("(--[\w-]+)"', read("tools/colorchecker.py"))),
        set(re.findall(option, headings("docs/cli/colorchecker.md"))))

groups = read("src/groups.cpp")
keys = set(re.findall(r'"(\w+)"', re.search(r"validateKeys\(entry, \{(.*?)\}\)", groups, re.S).group(1)))
compare("Brackets file key", keys, set(re.findall(r"`(\w+)`", headings("docs/cli/groups.md"))))

flags = set(re.findall(r'\("([A-Z_]+)", "', read("mac/LoadedImage.swift")))
compare("Flag", flags, set(re.findall(r"^\| \d+ \| `([A-Z_]+)`", read("docs/cli/outputs.md"), re.M)))

for pattern in ("*.md", "*/*.md"):
    for page in (root / "docs").glob(pattern):
        for picture in re.findall(r"\bimg/([\w./-]+)", page.read_text(encoding="utf-8")):
            if not (root / "docs/img" / picture).exists():
                problems.append(f"{page.relative_to(root)} shows img/{picture}, which does not exist")

print("\n".join(problems) or "The documentation lists every option, key and flag.")
sys.exit(bool(problems))
