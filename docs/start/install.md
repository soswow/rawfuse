# Install

rawfuse has no ready-made download yet, so you build it from its source. On a Mac this takes a few commands. The program itself also builds and is tested on Linux; the app needs a Mac.

## What you need

- For the program: a C++17 compiler, CMake 3.18 or newer, pkg-config, LibRaw 0.21 or newer, OpenImageIO, OpenEXR 3, nlohmann/json, and the C++ library of [rawtoaces](https://github.com/AcademySoftwareFoundation/rawtoaces) 2.2.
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

2. Install the libraries. The last two are for the colour check.

   ```bash
   brew install cmake ninja pkgconf libraw openimageio openexr nlohmann-json eigen ceres-solver lensfun exiftool python numpy
   ```

3. Build rawtoaces. From here on, run everything inside `rawtoaces-hdr-fuser`.

   ```bash
   cmake -S ../rawtoaces -B build/rawtoaces -G Ninja -DCMAKE_BUILD_TYPE=Release \
       -DCMAKE_INSTALL_PREFIX="$PWD/build/local" -DCMAKE_PREFIX_PATH="$(brew --prefix)" \
       -DEigen3_DIR="$(brew --prefix eigen)/share/eigen3/cmake" \
       -DRTA_BUILD_PYTHON_BINDINGS=OFF -DRTA_BUILD_TESTS=OFF -DRTA_INSTALL_DATABASE=ON
   ```

   ```bash
   cmake --build build/rawtoaces --parallel && cmake --install build/rawtoaces
   ```

   `RTA_INSTALL_DATABASE=ON` also installs measured sensitivities of a number of cameras, which give the best colour. [Below](#camera-data) is how to make them available.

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

Leave `-DRAWFUSE_MAC_APP=ON` away if you only want the command-line program, and add `-DBUILD_TESTING=OFF` to skip the tests.

```{note}
The app uses the libraries installed on the Mac that built it. A copy does not run on another Mac.
```

## On Linux

Install the same libraries from your distribution, then configure rawtoaces and rawfuse as above without the `brew` and `RAWFUSE_MAC_APP` parts. The project's [CI file](https://github.com/soswow/rawtoaces-hdr-fuser/blob/main/.github/workflows/ci.yml) lists the packages that work on Ubuntu.

## Check the build

```bash
ctest --test-dir build-mac --output-on-failure --parallel 6
```

The tests make their own raw files. The colour chart test is skipped when numpy or OpenImageIO's Python module is missing.

(camera-data)=
## Camera data for the best colour

rawfuse chooses the colour matrix itself. When rawtoaces' database has your camera's measured sensitivities it uses them, and otherwise the matrices in the file. The database is looked for in fixed places, not in `build/local`, so put a copy where both the program and the app find it:

```bash
cp -R build/local/share/rawtoaces "$(brew --prefix)/share/"
```

For the command line alone, a variable does the same without a copy:

```bash
export RAWTOACES_DATA_PATH="$PWD/build/local/share/rawtoaces/data"
```

The line that starts with `colour:` in the program's output, and *Matrix* under [Inspect](../app/inspect.md), say which matrix was used: `spectral` comes from the database, `metadata` from the file.
