# The command line

```text
rawfuse [options] FRAME... -o OUT.exr
rawfuse [options] --groups FILE -o OUT.exr
```

The first form fuses one bracket: name its raw photos, in any order. The second takes several brackets, with masks and filters, from a [brackets file](groups.md).

```bash
rawfuse shot-*.CR3 -o fused.exr
```

```bash
rawfuse --groups brackets.json -o fused.exr
```

- [Options](options.md) explains every option.
- [The brackets file](groups.md) explains every key.
- [What it writes](outputs.md) describes the EXR and the report.
- [The colour chart tool](colorchecker.md) measures how accurate the colours are.

## Rules

- All photos must come from the same camera, with the same size and Bayer pattern.
- `-o` is required. `FRAME...` and `--groups` cannot be used together.
- Existing files are not replaced unless you give [`--force`](#opt-force).
- If an option is given twice, the last one counts. `--explain` is the exception: it can be repeated.
- After `--` everything is a file name, for names that start with a hyphen.
- The files appear complete or not at all. If you stop the program, nothing is left behind.

(cli-messages)=
## Reading the output

The program reports to the standard error stream while it works. This is a sunset with a second bracket through a dark filter:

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
| `exposure steps measured` | How far the real exposures are from the camera's labels. Steps without enough common readings borrow the correction from another bracket |
| `the shutter exposes the image unevenly` | One edge was exposed longer than the other, common with an electronic first curtain. It is corrected |
| `the sensor is not quite linear` | Bright readings are a few percent too high or low. It is corrected |
| `noise` | Where the noise figures came from. *Generic* means a guess |
| `supplies … sites` | How many sensor pixels this bracket gave. *Lower bounds* are clipped ones: the true value is higher |
| `ev R … G … B …` | The measured strength of the filter in stops, and how many pixels showed it. 2,000 per colour are needed |
| `offset matched` | The haze of glare that this bracket has and the earlier ones do not. It was subtracted |
| `colour` | Which matrix was used, and for which light |
| `chromatic aberration` | How far the lens spreads red and blue. It is corrected |
| `result` | The whole image: missing, clipped, moved and contradicting readings |

[Troubleshooting](../help/troubleshooting.md) explains the warnings.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | The files were written |
| 2 | Nothing was written. The last line says why |
