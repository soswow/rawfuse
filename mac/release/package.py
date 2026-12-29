#!/usr/bin/env python3
"""Makes a disk image with an app that runs on other Macs: package.py Rawfuse.app PREFIX Rawfuse.dmg

Copies the app's libraries, their licences and the camera data into it. PREFIX is the folder that
dependencies.sh filled. The app in the build folder stays as it is."""

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

# Homebrew's packages whose licences were checked. A new one has to be looked at first: the
# download must not contain libraries under the GPL.
ALLOWED = {"fmt", "imath", "jpeg-turbo", "libdeflate", "libomp", "libpng", "libraw", "libtiff", "little-cms2", "minizip-ng",
           "nlohmann-json", "opencolorio", "openexr", "openjph", "openssl@3", "pystring", "robin-map", "webp", "xz", "yaml-cpp",
           "zlib-ng-compat", "zstd"}
HEADERS = ("fmt", "nlohmann-json", "robin-map")  # Compiled in, so no library shows them
SYSTEM = ("/usr/lib/", "/System/")


def run(*command):
    return subprocess.run([str(c) for c in command], check=True, stdout=subprocess.PIPE, text=True).stdout


def linked(binary):
    """The libraries a binary asks for, without its own name."""
    own = run("otool", "-D", binary).splitlines()[1:]
    names = [line.split(" (compat")[0].strip() for line in run("otool", "-L", binary).splitlines()[1:]]
    return [name for name in names if name not in own and not name.startswith(SYSTEM)]


def rpaths(binary):
    return re.findall(r"cmd LC_RPATH\n.*\n +path (.*) \(offset", run("otool", "-l", binary))


def find(name, binary, folders):
    if not name.startswith("@"):
        return Path(name).resolve(strict=True)
    base = name.split("/", 1)[1]
    for folder in [binary.parent, *folders]:
        if (folder / base).exists():
            return (folder / base).resolve()
    raise SystemExit(f"{binary}: {name} not found")


def licence_files(folder):
    return [f for f in sorted(folder.iterdir()) if f.is_file() and re.match(r"(?i)licen[cs]e|copying|copyright|notice", f.name)]


def bundle_libraries(app, prefix):
    """Copies all libraries to Frameworks and lets every binary look for them there.
    Returns the Homebrew folders they came from."""
    frameworks = app / "Contents/Frameworks"
    frameworks.mkdir()
    programs = [app / "Contents/MacOS/Rawfuse", app / "Contents/Helpers/rawfuse"]
    folders = [prefix / "lib"] + [Path(p) for program in programs for p in rpaths(program) if not p.startswith("@")]
    sources, kegs = {}, {}  # Name in the bundle: original file. Package: its folder
    waiting = [(program, program) for program in programs]
    while waiting:
        binary, original = waiting.pop()
        changes = []
        for name in linked(original):
            source = find(name, original, folders)
            base = Path(name).name
            if sources.setdefault(base, source) != source:
                raise SystemExit(f"two different libraries are called {base}: {source} and {sources[base]}")
            if not (frameworks / base).exists():
                shutil.copy(source, frameworks / base)
                (frameworks / base).chmod(0o755)
                waiting.append((frameworks / base, source))
                keg = re.match(r"(.*/Cellar/([^/]+)/[^/]+)/", str(source))
                if keg:
                    kegs[keg[2]] = Path(keg[1])
                elif prefix not in source.parents:
                    raise SystemExit(f"{source} is neither from Homebrew nor from {prefix}")
            changes += ["-change", name, f"@executable_path/../Frameworks/{base}"]
        for path in rpaths(binary):
            changes += ["-delete_rpath", path]
        if binary not in programs:
            changes += ["-id", f"@executable_path/../Frameworks/{binary.name}"]
        if changes:
            subprocess.run(["install_name_tool", *changes, str(binary)], check=True, stderr=subprocess.DEVNULL)
    return programs + sorted(frameworks.iterdir()), kegs


def add_licences(app, prefix, kegs):
    unknown = set(kegs) - ALLOWED
    if unknown:
        raise SystemExit(f"check the licences of {', '.join(sorted(unknown))}, then add them to ALLOWED or leave them out")
    cellar = Path(run("brew", "--cellar").strip())
    for name in HEADERS:
        kegs.setdefault(name, max((cellar / name).iterdir(), key=lambda p: p.stat().st_mtime))
    licences = app / "Contents/Resources/Licenses"
    shutil.copytree(prefix / "licenses", licences)
    for name, keg in kegs.items():
        files = licence_files(keg)
        if not files:
            raise SystemExit(f"no licence in {keg}")
        (licences / name).mkdir()
        for file in files:
            shutil.copy(file, licences / name)
    shutil.copy(Path(__file__).resolve().parents[2] / "LICENSE", licences / "rawfuse.txt")
    (licences / "README.txt").write_text(
        "Rawfuse contains these libraries. Each folder has the licence of one of them.\n\n"
        + "".join(f"{name} {keg.name}, as built by Homebrew: https://formulae.brew.sh/formula/{name}\n" for name, keg in sorted(kegs.items()))
        + "\nThe versions of the others are in mac/release/dependencies.sh of https://github.com/soswow/rawfuse\n")


def newest_system(binaries):
    versions = [v for b in binaries for v in re.findall(r"(?:minos|LC_VERSION_MIN_MACOSX\n.*\n +version) ([\d.]+)", run("otool", "-l", b))]
    return max(versions, key=lambda v: [int(n) for n in v.split(".")])


def check(app, binaries):
    for binary in binaries:
        wrong = [n for n in linked(binary) if not (n.startswith("@executable_path/") and (app / "Contents/MacOS" / n.split("/", 1)[1]).exists())]
        if wrong or rpaths(binary):
            raise SystemExit(f"{binary} still looks outside the app: {wrong + rpaths(binary)}")
    run("codesign", "--verify", "--deep", "--strict", app)
    # As on a Mac without Homebrew.
    hidden = "".join(f'(subpath "{p}")' for p in ("/opt/homebrew", "/usr/local"))
    print(run("sandbox-exec", "-p", f"(version 1)(allow default)(deny file-read* {hidden})", app / "Contents/Helpers/rawfuse", "--version").strip())


def main():
    source, prefix, output = (Path(p).resolve() for p in sys.argv[1:4])
    with tempfile.TemporaryDirectory(prefix="rawfuse-package-") as folder:
        app = Path(folder) / "Rawfuse/Rawfuse.app"
        shutil.copytree(source, app, symlinks=True)
        binaries, kegs = bundle_libraries(app, prefix)
        add_licences(app, prefix, kegs)
        shutil.copytree(prefix / "share/rawtoaces/data", app / "Contents/Resources/rawtoaces")
        system = newest_system(binaries)
        wanted = os.environ.get("MACOSX_DEPLOYMENT_TARGET", system)
        if int(system.split(".")[0]) > int(wanted.split(".")[0]):
            raise SystemExit(f"a program or library needs macOS {system}, newer than the {wanted} to support")
        run("plutil", "-replace", "LSMinimumSystemVersion", "-string", system, app / "Contents/Info.plist")
        # Apple silicon runs only signed code, and the changes above broke the signatures. "-" is a
        # signature without a name: macOS warns before the first start.
        identity = os.environ.get("CODESIGN_IDENTITY", "-")
        for binary in binaries[1:]:  # The app's own program is signed with the app
            subprocess.run(["codesign", "--force", "--sign", identity, str(binary)], check=True, stderr=subprocess.DEVNULL)
        subprocess.run(["codesign", "--force", "--sign", identity, str(app)], check=True, stderr=subprocess.DEVNULL)
        check(app, binaries)
        (app.parent / "Applications").symlink_to("/Applications")
        output.unlink(missing_ok=True)
        run("hdiutil", "create", "-quiet", "-volname", "Rawfuse", "-srcfolder", app.parent, "-format", "UDZO", output)
        print(f"{output.name}: {output.stat().st_size / 1e6:.0f} MB, macOS {system} or newer, {len(binaries) - 2} libraries")


main()
