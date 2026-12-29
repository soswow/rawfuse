# Install

On a Mac with [Apple silicon](https://support.apple.com/en-us/116943) and macOS 26 or newer, you can download the app. To use the command line on Linux, or to change the program, [build it from source](#build-from-source).

## Download the Mac app

1. Download the `.dmg` file of the newest version from the [releases page](https://github.com/soswow/rawfuse/releases).
2. Open the file and drag Rawfuse to the Applications folder.
3. Open Rawfuse from the Applications folder. macOS refuses, because the app is not [notarised](https://support.apple.com/en-us/102445): Apple has not checked it for malware and does not know who made it. Close the message, and do not move the app to the Bin.
4. Open **System Settings → Privacy & Security**, scroll down to **Security** and click **Open Anyway** beside the message about Rawfuse. Confirm with your password.

macOS remembers this choice, but asks again when you install a newer version. On a Mac that a company or school manages, *Open Anyway* may be missing. If you prefer the terminal, this command has the same effect as steps 3 and 4.

```bash
xattr -dr com.apple.quarantine /Applications/Rawfuse.app
```

The download contains all the libraries and the [camera data](#camera-data). Only the [colour check](../app/colour-check.md) needs something more, Homebrew's Python. The command-line program is inside the app, at `/Applications/Rawfuse.app/Contents/Helpers/rawfuse`.

Continue with [Your first HDR](first-hdr.md).

(build-from-source)=
## Build from source

The command line runs on macOS and Linux. The optional Mac app also needs Xcode and a Mac with Metal.

## 1. Install the dependencies

Use a C++17 compiler, CMake 3.18 or newer, Ninja, pkg-config, LibRaw 0.21 or newer, OpenImageIO, OpenEXR 3 and nlohmann/json 3.9 or newer. The next step builds rawtoaces 2.2 with Eigen and Ceres Solver. Use the same installation of OpenImageIO for both builds.

The tests need Python 3.8 or newer. The [colour check](../cli/colorchecker.md) also needs NumPy and OpenImageIO's Python bindings.

### macOS with Homebrew

Install Xcode for the app, or the Command Line Tools for a command-line build. Then install the dependencies with [Homebrew](https://brew.sh/).

```bash
brew install cmake ninja pkgconf libraw openimageio openexr nlohmann-json eigen ceres-solver exiftool python numpy
```

### Ubuntu

These are the packages used by the [test workflow](https://github.com/soswow/rawfuse/blob/main/.github/workflows/ci.yml), plus Git and the compiler tools. On other distributions check the library versions above.

```bash
sudo apt-get update
sudo apt-get install -y git build-essential cmake ninja-build pkg-config libraw-dev \
    libopenimageio-dev openimageio-tools libopenexr-dev nlohmann-json3-dev \
    libeigen3-dev libceres-dev libopencv-dev libimage-exiftool-perl \
    python3 python3-numpy python3-openimageio
```

## 2. Get the sources

If you already have the rawfuse source, open its folder in Terminal and skip the first two lines. If rawtoaces 2.2 is already installed, skip the last two lines as well. All further commands start in that folder.

```bash
git clone https://github.com/soswow/rawfuse.git
cd rawfuse
git clone https://github.com/AcademySoftwareFoundation/rawtoaces.git build/rawtoaces-src
git -C build/rawtoaces-src checkout --detach c796d675a20e6329bd75b2ab68ae29a7e1c25258
```

The last line selects the rawtoaces revision used in rawfuse's automated tests. With an existing installation, go to step 4 and replace `$PWD/build/local` there with their installation prefix.

## 3. Build rawtoaces

The following commands install the libraries under `build/local`. On a Mac, set the Homebrew prefix first.

```bash
if [ "$(uname)" = Darwin ]; then
    export CMAKE_PREFIX_PATH="$(brew --prefix eigen):$(brew --prefix)${CMAKE_PREFIX_PATH:+:$CMAKE_PREFIX_PATH}"
fi
cmake -S build/rawtoaces-src -B build/rawtoaces -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PWD/build/local" -DRTA_BUILD_PYTHON_BINDINGS=OFF \
    -DRTA_BUILD_TESTS=OFF -DRTA_ENABLE_LENSFUN=OFF -DRTA_INSTALL_DATABASE=ON
cmake --build build/rawtoaces --parallel
cmake --install build/rawtoaces
```

`RTA_INSTALL_DATABASE=ON` downloads measured camera sensitivities for [spectral colour](#camera-data). Set it to `OFF` to skip this download. The colour chart tool uses OpenImageIO's Python bindings and works without the rawtoaces Python bindings.

## 4. Build rawfuse

Choose **one** configuration. Add `-DBUILD_TESTING=OFF` if you do not want to build the tests. To select a specific Python for the tests, add `-DPython3_EXECUTABLE=/path/to/python3`.

**Mac app and command line**

```bash
cmake -S . -B build-fuser -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH="$PWD/build/local" -DRAWFUSE_MAC_APP=ON
```

**Command line only, on either system**

```bash
cmake -S . -B build-fuser -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH="$PWD/build/local" -DRAWFUSE_MAC_APP=OFF
```

For either configuration, build and test in the same directory.

```bash
cmake --build build-fuser --parallel
(cd build-fuser && ctest --output-on-failure --parallel 4)
export PATH="$PWD/build-fuser:$PATH"
rawfuse --version
```

The tests generate their own small raw files. The colour chart test is skipped if Python cannot import NumPy or OpenImageIO. Check the interpreter used by the app on a Mac with `"$(brew --prefix)/bin/python3" -c 'import numpy, OpenImageIO'`.

The `PATH` change lasts for this terminal session. To keep it, put the export in your shell startup file with the absolute path to the build directory in place of `$PWD/build-fuser`.

(camera-data)=
## 5. Enable the camera data (optional)

For command-line use, point rawtoaces at the database installed in step 3. Run this from the source folder before changing to your photos' folder.

```bash
export RAWTOACES_DATA_PATH="$PWD/build/local/share/rawtoaces/data"
```

The downloaded app contains this data. For an **app that you built and launch from Finder**, shell variables usually do not apply. rawtoaces searches `/usr/local/share/rawtoaces/data` and, on macOS, `/opt/homebrew/share/rawtoaces/data`. If you have no database there, copy the installed folder to the standard Homebrew prefix.

```bash
cp -R build/local/share/rawtoaces "$(brew --prefix)/share/"
```

With the default [matrix setting](#opt-matrix), the `colour:` line of the log and *Matrix* under [Inspect](../app/inspect.md) show the method used. `spectral` means rawtoaces used measured sensitivities for your camera. If the data is absent or the camera is unknown, rawfuse can fall back to `metadata` using colour information from the raw file or LibRaw.

## 6. Make the first image

On a Mac, start the app with the following command. Keep the local libraries in place. The app depends on them and the Homebrew installation on this Mac, so it does not run on any other Mac. [Making a release](https://github.com/soswow/rawfuse/blob/main/mac/release/README.md) explains how to package an app that does.

```bash
open build-fuser/Rawfuse.app
```

For either interface, follow [Your first HDR](first-hdr.md) with a bracket of your own.
