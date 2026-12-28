# Install

There is no ready-made download of rawfuse yet, so you build it from its source code. On a Mac this takes a few commands. The command-line program also builds on Linux, where it is tested automatically. The app needs a Mac.

## What you need

- For the program: a C++17 compiler, CMake 3.18 or newer, pkg-config, LibRaw 0.21 or newer, OpenImageIO, OpenEXR 3, nlohmann/json, and the C++ library of [rawtoaces](https://github.com/AcademySoftwareFoundation/rawtoaces) 2.2, which itself needs Eigen and Ceres Solver.
- For the tests: Python 3.8 or newer.
- For the Mac app: also Xcode, Ninja and a Mac with Metal.
- For the [colour check](../app/colour-check.md): Homebrew's Python with numpy and OpenImageIO's Python module.

## On a Mac with Homebrew

The example keeps everything inside the source folder, under `build/local`, and expects the rawtoaces source beside the rawfuse source.

1. Get both sources.

   ```bash
   git clone https://github.com/soswow/rawtoaces-hdr-fuser.git
   ```

   ```bash
   git clone https://github.com/AcademySoftwareFoundation/rawtoaces.git
   ```

2. Install the build tools and libraries with [Homebrew](https://brew.sh/). `python` is needed for the tests and, together with `numpy`, for the colour check.

   ```bash
   brew install cmake ninja pkgconf libraw openimageio openexr nlohmann-json eigen ceres-solver lensfun exiftool python numpy
   ```

3. Go into the rawfuse source folder. All further commands are run there.

   ```bash
   cd rawtoaces-hdr-fuser
   ```

   Then build rawtoaces:

   ```bash
   cmake -S ../rawtoaces -B build/rawtoaces -G Ninja -DCMAKE_BUILD_TYPE=Release \
       -DCMAKE_INSTALL_PREFIX="$PWD/build/local" -DCMAKE_PREFIX_PATH="$(brew --prefix)" \
       -DEigen3_DIR="$(brew --prefix eigen)/share/eigen3/cmake" \
       -DRTA_BUILD_PYTHON_BINDINGS=OFF -DRTA_BUILD_TESTS=OFF -DRTA_INSTALL_DATABASE=ON
   ```

   ```bash
   cmake --build build/rawtoaces --parallel && cmake --install build/rawtoaces
   ```

   `RTA_INSTALL_DATABASE=ON` also installs the measured [spectral sensitivities](https://en.wikipedia.org/wiki/Spectral_sensitivity) of a number of cameras, which give the best colour. After the build, [copy them to where rawfuse looks for them](#camera-data).

4. Build rawfuse and the app.

   ```bash
   cmake -S . -B build-mac -G Ninja -DCMAKE_BUILD_TYPE=Release -DRAWFUSE_MAC_APP=ON \
       -DCMAKE_PREFIX_PATH="$PWD/build/local;$(brew --prefix)"
   ```

   ```bash
   cmake --build build-mac
   ```

5. Open the app, or run the program.

   ```bash
   open build-mac/Rawfuse.app
   ```

   ```bash
   build-mac/rawfuse --version
   ```

6. Make the command available as plain `rawfuse`, as all examples in this documentation use it. This holds for the open Terminal window; add the line with the full path to `~/.zshrc` to keep it.

   ```bash
   export PATH="$PWD/build-mac:$PATH"
   ```

If you only want the command-line program, leave out `-DRAWFUSE_MAC_APP=ON` in step 4. To build without the tests, add `-DBUILD_TESTING=OFF`.

```{note}
The app uses the Homebrew libraries installed on the Mac that built it, so a copy does not run on another Mac. Build it there instead.
```

## On Linux

Install the same libraries from your distribution. Then follow steps 1, 3 and 4 above, but leave out `-DRAWFUSE_MAC_APP=ON` and every part that contains `$(brew --prefix …)`. The project's [CI file](https://github.com/soswow/rawtoaces-hdr-fuser/blob/main/.github/workflows/ci.yml) lists the packages that work on Ubuntu, and the rawtoaces commit (`RAWTOACES_COMMIT`) that rawfuse is tested with. If the newest rawtoaces does not build, check out that commit.

## Check the build

```bash
ctest --test-dir build-mac --output-on-failure --parallel 6
```

The tests generate their own small raw files, so no photos are needed. The colour chart test is skipped when numpy or OpenImageIO's Python module is missing.

(camera-data)=
## Camera data for the best colour

rawfuse chooses the colour matrix itself. If the database of rawtoaces contains the measured spectral sensitivities of your camera, rawfuse computes the colour matrix from them. Otherwise it uses the colour matrices in the raw file, or LibRaw's matrix for the camera. rawfuse looks for the database in `/opt/homebrew/share/rawtoaces/data` and `/usr/local/share/rawtoaces/data`, not in `build/local`. Copy it to one of these places, where both the program and the app find it:

```bash
cp -R build/local/share/rawtoaces "$(brew --prefix)/share/"
```

If you only use the command line, you can set an environment variable instead of copying. The app does not see it when you start it from the Finder.

```bash
export RAWTOACES_DATA_PATH="$PWD/build/local/share/rawtoaces/data"
```

The line that starts with `colour:` in the program's output, and *Matrix* under [Inspect](../app/inspect.md), say which matrix was used: `spectral` was computed from the database, `metadata` was taken from the raw file.
