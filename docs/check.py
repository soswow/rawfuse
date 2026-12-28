#!/usr/bin/env python3
"""Check the reference and copyable examples against the program, without building it."""
import json
import re
import shlex
import sys
import textwrap
from pathlib import Path

root = Path(__file__).resolve().parent.parent
problems = []


def read(path):
    return (root / path).read_text(encoding="utf-8")


def compare(what, program, documented):
    problems.extend(f"{what} {name} is missing" for name in sorted(program - documented))
    problems.extend(f"{what} {name} is listed but does not exist" for name in sorted(documented - program))


def headings(path):
    return "\n".join(re.findall(r"^#+ .*$", read(path), re.M))


revision = re.search(r"RAWTOACES_COMMIT: (\w+)", read(".github/workflows/ci.yml"))[1]
if f"checkout --detach {revision}" not in read("docs/start/install.md"):
    problems.append("The rawtoaces revision in install.md differs from CI")

option = r"(?<![\w-])--?[a-zA-Z][\w-]*"
source = read("src/options.cpp")
parsed = set(re.findall(r'(?:\{|== )"(--?\w[\w-]*)"', source + read("src/main.cpp")))
compare("Option in options.md", parsed, set(re.findall(option, headings("docs/cli/options.md"))))
help_lines = re.findall(r"^  (-.*)$", source, re.M)
compare("Option in --help", parsed, {name for line in help_lines for name in re.findall(option, line.split("  ")[0])})

chart_options = set(re.findall(r'add_argument\("(--[\w-]+)"', read("tools/colorchecker.py")))
compare("Chart tool option", chart_options, set(re.findall(option, headings("docs/cli/colorchecker.md"))))

groups = read("src/groups.cpp")
keys = set(re.findall(r'"(\w+)"', re.search(r"validateKeys\(entry, \{(.*?)\}\)", groups, re.S).group(1)))
compare("Brackets file key", keys, set(re.findall(r"`(\w+)`", headings("docs/cli/groups.md"))))

# The C++ constants set the bit numbers, --explain names them, and the app indexes by position.
bits = re.findall(r"(\w+) = 1u << (\d+)", read("src/pipeline.h"))
names = dict(re.findall(r'\{(\w+), "([A-Z_]+)"\}', read("src/explain.cpp")))
compare("Flag in --explain", {key for key, _ in bits}, set(names))
flags = sorted((int(bit), names.get(key, key)) for key, bit in bits)
app = re.findall(r'\("([A-Z_]+)", "', read("mac/LoadedImage.swift"))
table = re.findall(r"^\| (\d+) \| `([A-Z_]+)`", read("docs/cli/outputs.md"), re.M)
for where, entries in (("Mac app", list(enumerate(app))), ("outputs.md", [(int(i), name) for i, name in table])):
    if entries != flags:
        problems.append(f"{where}: expected flag bits {flags}, got {entries}")


def check_command(line):
    words = shlex.split(line)
    chart = words[0] == "python3"
    args = words[2:] if chart else words[1:]
    if "--" in args:
        args = args[:args.index("--")]
    options = {arg.split("=")[0] for arg in args if re.match(option, arg)}
    unknown = options - (chart_options if chart else parsed)
    if unknown:
        raise ValueError(f"unknown options {sorted(unknown)}")
    if "--groups" in args:
        def value(key):
            return Path(args[args.index(key) + 1])
        image = value("-o" if "-o" in args else "--output")
        report = value("--report") if "--report" in args else image.with_suffix(".json")
        if value("--groups") in (image, report):
            raise ValueError("the image or report would overwrite the brackets file")


def check_example(language, code):
    if language == "python":
        compile(code, "<example>", "exec")
    elif language == "json":
        manifest = json.loads(code)
        for group in manifest.get("groups", []):
            if not group.get("name") or not group.get("frames") or set(group) - keys:
                raise ValueError(f"invalid bracket {group}")
    elif language in ("bash", "sh"):
        for line in code.replace("\\\n", " ").splitlines():
            if re.match(r"\s*(rawfuse|python3 \S*colorchecker\.py) ", line):
                check_command(line)


for page in [root / "README.md", *sorted((root / "docs").rglob("*.md"))]:
    if page.name in ("PIPELINE_DESIGN.md", "REVIEW.md"):
        continue
    content = read(page)
    for target in re.findall(r"\]\(([^)#]+)(?:#[^)]*)?\)", content):
        if "://" not in target and not (page.parent / target).exists():
            problems.append(f"{page.relative_to(root)} links to missing {target}")
    for picture in re.findall(r"\bimg/([\w./-]+)", content):
        if not (root / "docs/img" / picture).is_file():
            problems.append(f"{page.relative_to(root)} shows img/{picture}, which does not exist")
    for block in re.finditer(r"^[ \t]*```(\w+)\n(.*?)^[ \t]*```", content, re.M | re.S):
        try:
            check_example(block[1], textwrap.dedent(block[2]))
        except (ValueError, SyntaxError, IndexError) as error:
            line = content.count("\n", 0, block.start()) + 1
            problems.append(f"{page.relative_to(root)}:{line}: {error}")

print("\n".join(problems) or "Documentation checks passed.")
sys.exit(bool(problems))
