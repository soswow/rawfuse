# rawfuse

rawfuse merges a bracket of Bayer RAW photos into one linear HDR [OpenEXR](https://openexr.com/) image. It combines sensor readings before demosaicing, measures exposure differences between frames and uses [rawtoaces](https://github.com/AcademySoftwareFoundation/rawtoaces) to convert camera RGB to ACES AP0. A JSON report records what each photo contributed, the corrections applied and any warnings.

Use the command line on macOS or Linux, or the **Rawfuse** Mac app to preview exposures, paint masks and inspect individual pixels. The app runs the same command-line program.

**[Read the illustrated manual](https://soswow.github.io/rawtoaces-hdr-fuser/)** · [Build and install](docs/start/install.md) · [First HDR](docs/start/first-hdr.md) · [Troubleshooting](docs/help/troubleshooting.md)

![A sunset fused from seven exposures and seven more through a dark filter](docs/img/hero.webp)

## The Mac app

[![The Fuse screen with three brackets of a garden](docs/img/brackets.webp)](docs/app/fuse.md)

*[Fuse](docs/app/fuse.md)*: three brackets of one view, 21 photos in all. In the first, a disc on a stick covers the sun to keep its glare out of the lens. The second has the sun in the open, and the third was shot through a dark filter to record the sun itself. The other screens are below. Click a picture to read about that screen.

| [![Drawing an ellipse around the disc that covers the sun](docs/img/mask-ellipse.webp)](docs/app/masks.md) | [![The finished garden image, with the sun back in the sky](docs/img/garden-result.webp)](docs/app/inspect.md) |
|---|---|
| *[Masks](docs/app/masks.md)*: mark the disc and the stick, so that the other brackets fill that area. | *[Inspect](docs/app/inspect.md)*: the finished image. The panel shows how many pixels each bracket supplied and the measured strength of the filter. |
| [![The steps behind one pixel, starting with its reading in every photo](docs/img/explain.webp)](docs/app/inspect.md#how-this-pixel-was-made) | [![A colour chart with measuring boxes and the colour differences](docs/img/colour-result.webp)](docs/app/colour-check.md) |
| *[How this pixel was made](docs/app/inspect.md#how-this-pixel-was-made)*: follow one pixel from its raw readings to the final colour. | *[Colour check](docs/app/colour-check.md)*: compare a photographed colour chart with its reference values. |

## Fuse a bracket

Use photos of one view from the same camera, with the same active area and Bayer pattern. Keep the aperture and focus fixed and vary the shutter speed. Make sure the shortest exposure captures the highlights you need. If every photo clips the sun, rawfuse can only estimate its colour and give a lower bound on its brightness.

In the **Mac app**, drop the photos or their folder on the window, check **Save as** and press the **Fuse … Photos & Save** button. The EXR opens in *Inspect*. The adjacent `NAME.project.json` holds settings, paths and the report. Keep it with the image, photos and masks when [moving a project](docs/app/projects.md#moving-a-project).

On the **command line**, run this in a folder containing one bracket. Change the extension to match your camera.

```sh
rawfuse *.CR3 -o fused.exr --flags
```

Open `fused.exr` as **linear ACES2065-1 (AP0)**. The default scale corresponds to the geometric mean exposure of the bracket. Values above 1 are expected. The report is `fused.json`. Choose a new output name for each run or use `--force` to replace existing outputs.

| To do this | Use |
|---|---|
| [Align a hand-held bracket](docs/guides/hand-held.md) | `rawfuse *.CR3 -o aligned.exr --align apply` |
| [Merge a second bracket through an ND filter](docs/guides/sun-nd.md) | `rawfuse --groups brackets.json -o sunset.exr --flags` |
| [Trace a pixel](docs/guides/odd-pixel.md) | `rawfuse *.CR3 -o traced.exr --explain 1500,2560` using zero-based row and column |
| [Measure luminance](docs/guides/luminance.md) | `--normalize luminance` with a known aperture and a calibrated `--luminance-constant` |
| [Check colour with a chart](docs/guides/colour-chart.md) | *Colour check* in the app or [tools/colorchecker.py](docs/cli/colorchecker.md) |

For multiple brackets, save a file like this as `brackets.json` beside the photos. The first bracket supplies the base image. The second fills clipped or missing areas. `"ev": "auto"` measures filter strength from the overlap.

```json
{
  "groups": [
    {"name": "open", "frames": ["open-1.CR3", "open-2.CR3", "open-3.CR3"]},
    {"name": "nd", "frames": ["nd-1.CR3", "nd-2.CR3", "nd-3.CR3"], "ev": "auto"}
  ]
}
```

See the [brackets file reference](docs/cli/groups.md) for masks, calibration and blending, and the [blocked sun guide](docs/guides/sun-blocked.md) for a worked example. A Mac project also works with `--groups`. Supply its processing settings separately as [options](docs/cli/options.md).

## Build and test

Building from scratch? Follow the [installation guide](docs/start/install.md) for the dependencies, the tested rawtoaces revision, optional camera data and the Mac app.

If the rawtoaces 2.2 C++ libraries are already installed, run the following from this checkout. Add `-DCMAKE_PREFIX_PATH=/path/to/prefix` to the configure command for a local installation. Both projects must use the same OpenImageIO installation.

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build --parallel
(cd build && ctest --output-on-failure --parallel 4)
cmake --install build --prefix "$PWD/build/local"
build/local/bin/rawfuse --version
```

The tests generate their own Bayer DNGs. The chart test needs NumPy and OpenImageIO's Python bindings. Pass `-DBUILD_TESTING=OFF` to configure without tests.

## Documentation and development

- [Command line](docs/cli/index.md) and [output files](docs/cli/outputs.md) cover automation, metadata, flags and noise variance.
- [Algorithm and known limits](docs/ALGORITHM.md) describes the processing stages and links to the implementation.
- [Alignment design](docs/ALIGNMENT.md) and [open work](TODO.md) distinguish implemented features from planned work.

To preview the manual locally, use Python 3.13 or newer. Run these commands from the repository root and open `build-site/index.html`.

```sh
python3.13 -m venv build-docs
build-docs/bin/python -m pip install -r docs/requirements.txt
build-docs/bin/python docs/check.py
build-docs/bin/sphinx-build -W --keep-going docs build-site
```

The [documentation workflow](.github/workflows/docs.yml) checks the reference and examples, builds the site with warnings treated as errors and publishes the site from `main`.

## Licence

Apache License 2.0. See [LICENSE](LICENSE).
