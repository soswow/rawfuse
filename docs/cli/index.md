# The command line

```text
rawfuse [options] FRAME... -o OUT.exr
rawfuse [options] --groups FILE -o OUT.exr
```

The first form fuses one bracket. List its raw photos in any order. The second form reads several brackets, with their masks and filters, from a [brackets file](groups.md).

```bash
rawfuse shot-*.CR3 -o fused.exr
```

```bash
rawfuse --groups brackets.json -o fused.exr
```

- [Options](options.md) explains every option.
- [The brackets file](groups.md) explains every key.
- [Output files](outputs.md) describes the EXR and the report.
- [The colour chart tool](colorchecker.md) measures how accurate the colours are.

## Rules

- All photos must come from the same camera, with the same size and Bayer pattern.
- `-o` is required. `FRAME...` and `--groups` cannot be used together.
- Use a different path for each output and keep them separate from every input, including calibration reports. For example, `-o sunset.exr` writes `sunset.json`, so name the brackets file `sunset.groups.json` or choose another [`--report`](#opt-report) path.
- Existing files are not replaced unless you give [`--force`](#opt-force).
- For options that take a value, the last value wins. Each [`--explain`](#opt-explain) adds a pixel. `-q` takes precedence over `-v`.
- Everything after `--` is taken as a file name. You need this only for file names that start with a hyphen.
- The program writes temporary files first, then publishes the mosaic, report and image in that order. It attempts to roll back a failed publication. An interruption or drive failure can leave only part of the set.

(cli-messages)=
## Reading the output

While it works, the program writes its messages to the standard error stream. This is the output for a sunset, with a second bracket shot through a dark filter:

```{code-block} text
:class: wrap

rawfuse: read 14 frames in 2 groups from Canon EOS R6 (5496x3670 RGGB), output turned upright
rawfuse: open: 7 frames, 1/320 s to 0.8 s; exposure steps measured 6 of 6 (largest correction 0.08 EV)
rawfuse: nd: 7 frames, 1/320 s to 0.8 s; exposure steps measured 2 of 6, 4 borrowed (largest correction 0.08 EV)
rawfuse: the sensor is not quite linear: at 70% of its range R 3.9%, G 2.5%, B 4.7% against its lower levels; corrected in every frame
rawfuse: noise: measured from frame pairs; ISO 100 shot 9.1e-06, read 5.6e-09 (optical black)
rawfuse: open: supplies 20,169,118 sites and 69 clipped lower bounds (reference)
rawfuse: nd: ev R 10.27 G 10.28 B 10.19 EV measured against open on 2,878/14,071/3,308 R/G/B sites
rawfuse: nd: supplies 1,109 sites and 24 clipped lower bounds (fills gaps)
rawfuse: nd: offset matched to earlier groups from 3,161,546 overlap sites; subtracted a median 1.65 (G, camera RGB at output scale), 3% of its signal, at 1,133 sites
rawfuse: colour: --matrix auto uses the spectral solver, illuminant d45
rawfuse: chromatic aberration: the lens puts red 0.99 px too far out and blue 1.03 px too far out at 2263 px from its centre and smears blue; corrected
rawfuse: result: 0% of sites missing, 0.0005% clipped lower bounds, 0.731% motion-rejected samples, 0.0015% inconsistent
rawfuse: wrote sunset.exr (ACES AP0, half float) and sunset.json in 11.5 s; 1 warning follows
```

| Line | What it tells you |
|---|---|
| `read …` | The camera, the size and the mosaic. A *group* is a bracket and a *frame* is a photo |
| `exposure steps measured` | For how many pairs of consecutive photos the real exposure ratio was measured, and the largest difference from the recorded exposure times. If two photos share too few usable pixels, the correction measured for the same exposure times in another bracket is used (`borrowed`) |
| `the shutter exposes the image unevenly` | One edge of the picture was exposed longer than the other, which is common with an electronic first curtain at short exposure times. This is corrected. The line does not appear in this example |
| `the sensor is not quite linear` | By how many percent the readings at 70% of the sensor's range are too high or too low, for red, green and blue. This is corrected |
| `noise` | How the noise was determined, and the [shot noise](https://en.wikipedia.org/wiki/Shot_noise) and read noise that were found ([`--noise`](#opt-noise)). *Generic estimate* means that it could not be measured and typical values are used |
| `supplies … sites` | How many sensor pixels (*sites*) this bracket supplied. *Clipped lower bounds* are pixels that were clipped even here, so the true value is higher |
| `ev R … G … B …` | The measured strength of the filter in stops, and the number of red, green and blue pixels it was measured on. At least 2,000 of each colour are needed |
| `offset matched` | How much [glare](https://en.wikipedia.org/wiki/Lens_flare) was subtracted from this bracket, because the earlier brackets do not have it |
| `colour` | Which [matrix](#opt-matrix) was used, and for which light |
| `chromatic aberration` | How far the lens displaces red and blue near the edge of the image, in pixels. This is corrected |
| `result` | The share of pixels that no photo measured (*missing*), that were clipped in every photo (*clipped lower bounds*), where photos were left out because something moved (*motion-rejected*), and where photos or brackets contradict each other (*inconsistent*) |

[Troubleshooting](../help/troubleshooting.md) explains the warnings.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | The files were written, or help or version information was printed |
| 2 | The command failed. The last line on standard error says why |
