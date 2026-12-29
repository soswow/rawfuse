# rawfuse algorithm and output reference

This document describes what `rawfuse` does to its inputs, what it writes, and where its limits are. See [Install](start/install.md) and [The command line](cli/index.md) to get started.

`rawfuse` reads unprocessed Bayer mosaics and exposure metadata. It merges the frames in camera space at each sensor site, applies the sensor gains once, demosaics the float mosaic once, and optionally converts to linear ACES AP0 with rawtoaces. By default, the same sensor site must view the same scene point in every frame. With `--align apply`, the merge samples the other frames at positions estimated from their motion. With `--demosaic splat`, it merges all three colours at each pixel directly. The pipeline contains no camera-model table, filename pattern or lens profile; the colour fringes of a lens are measured in the image (step 9). Step 7 can match smooth differences in glare between brackets. Lens distortion correction, panorama stitching and tone mapping belong to the caller.

## Inputs

- One bracket of Bayer RAWs on the command line, or ordered `--groups` brackets (see below), for example a plain bracket and one taken through a neutral density (ND) filter. Positional frames form a single unattenuated group named `plain`; everything below applies to it as a one-group manifest.
- All frames come from the same camera and match in size, CFA pattern, make and model. Black and white levels may differ per frame.
- Optional caller files: group masks, a flat-field image, a per-site dark model CSV and a bad-pixel list. All cover the active area. The CSV and the list count the sensor's rows and columns; for images see [Orientation](#orientation).

### Orientation

Every step below works in the sensor's rows and columns. The finished image is then turned upright by the orientation the first frame records (EXIF's eight values, as LibRaw reads them), without resampling. `--orientation sensor` leaves it as it is.

A caller's image may be upright or in sensor order. Its `rawfuse:orientation` attribute tells which, when it has one of the right size, as an image fused by `rawfuse` does. Otherwise its size decides. When both fit (a camera held upside down), a mask is taken as upright and a flat field as in sensor order: people paint a mask on the picture they see, but a flat field belongs to the sensor.

### DNG metadata

`rawfuse` reads BlackLevel, WhiteLevel, CFAPattern, CFAPlaneColor, exact Exif exposure time, ISO, f-number, AsShotNeutral, NoiseProfile, ImageDescription, XMP, BaselineExposure and DNG opcodes with its own TIFF/DNG tag walker, because LibRaw does not expose all of them reliably. ImageDescription and XMP are preserved in the JSON report. Opcode headers and parameters are big-endian regardless of TIFF byte order. OpcodeList1 `FixBadPixelsList` supplies defective points and rectangles, and OpcodeList2 `GainMap` supplies phase- and region-specific gains in normalized whole-image coordinates. Other opcodes produce a warning and are not applied. `BaselineExposure` is reported, not applied.

For DNG the exact `ActiveArea` (or the whole raw image when absent) defines the output grid, even when LibRaw rounds odd margins. `CFAPattern` entries are TIFF/EP colour codes (0 red, 1 green, 2 blue), not plane indices. `CFAPlaneColor` assigns those codes to planes and reorders per-plane tags. White balance, noise and matrix columns are converted between native plane order and RGB at the rawtoaces seam. For RGB plane order the pattern is cross-checked against LibRaw. LibRaw assumes green on plane 1. For non-RGB plane orders, rawfuse rejects `--matrix adobe`. Use `auto`, `metadata` or a custom RGB-to-AP0 matrix. `DefaultCrop` does not change the output grid.

### Dark model CSV

Columns are zero-based active-area `row,col` and `offset_dn,rate_dn_per_s` in stored DN above black. The nominal dark signal of a frame is `offset_dn + rate_dn_per_s × t`, with `t` the exposure in seconds.

## Notation

- Site `s` is one Bayer sample (row, col). Its colour `c(s)` is R, G or B (both greens are G).
- Frame `k` has raw sample `raw_k(s)`, its own black `b_k`, white `w_k` and full scale `F_k = w_k − b_k`.
- The net fraction is `x_k(s) = (raw_k(s) − b_k − d_k(s)) / F_k`, with `d_k` the dark signal (0 unless a dark model lists `s`). Negative values are kept because they are unbiased noise.
- The EXIF exposure is `t_k · (ISO_k / 100) · (N_ref / N_k)²`, with `t` the exposure time, `N` the f-number and `N_ref` the first group's f-number. The effective exposure `E_k` is the measured version of it (step 3). A group's attenuation `τ_c = 2^−ev_c` multiplies `E_k` for its frames.
- The rate is `L_k(s) = x_k(s) / E_k`: what a 1 s, ISO 100 exposure would have recorded, as a fraction of full scale. The merge estimates `L(s)`.
- Noise follows `var(x) = S·x + O` (step 4), so `var(L_k) = (S·x + O + extra_k(s)) / E_k²`.

## Processing

### 1. Read and validate

LibRaw opens each frame and supplies the unprocessed mosaic. LibRaw's own processing (`dcraw_process`) is not used. Black comes from the DNG `BlackLevel` (per CFA position if present) or LibRaw, and white from the DNG `WhiteLevel` or LibRaw. For DNGs the tags are preferred. All frames must agree on size, CFA, make and model. Levels may differ: LibRaw measures some cameras' black level from each frame's masked pixels (Canon CR3 varies by 1 DN), so every sample uses its own frame's levels, and differences above 0.1% of the signal range produce a warning. Each group's frames are sorted by exposure. Where LibRaw reports masked (optical-black) areas outside the active grid, their spread is measured per frame: a MAD start, then a 4σ-clipped standard deviation around each Bayer phase's median, which stays accurate for integer data. Grid-dependent caller files are loaded after the first frame is decoded and before the others, so a bad sidecar fails early.

### 2. Clipped, usable and defective sites

- Some sensors saturate below the white level their files state, and clipped sites would then pass for measurements. `--saturation auto` (the default) looks, per ISO and colour, for sites piled up at the top of the raw values, at least 1% of the range below white. A pile counts only if the bracket proves it: frames at least 1.5× apart in exposure stop at the same value, or a shorter frame shows that the piled sites were at least 1.25× brighter. The level `t` found replaces `w` for clipping and scales `high`, with a warning; the scale `F` stays. The report gives it as `saturation_level`. A single frame cannot prove it; `--saturation DN` sets the level by hand, and `--saturation metadata` trusts the file. Below, `t = w` unless found lower.
- A site is **clipped** if `raw ≥ t − clip_margin·F`, then dilated by `--clip-dilate` sites in every direction to cover blooming.
- A site is **usable** if it is clear of direct or dilated clipping and `x ≤ high`. If only near-white unsaturated readings exist, the shortest is a fallback. If nearby clipping excludes every usable sample, the shortest non-saturated reading is retained and flagged `ADJACENT_CLIP_FALLBACK`.
- **Defective sites** from the bad-pixel list, embedded DNG defects and the dark model start as missing. Dated bad-pixel entries apply to frames captured at or after that time. Frames without a capture time receive every entry, with a warning.
- **Dark model fit.** The CSV is fitted against the median black-subtracted DN of neighbouring same-phase sites, separately for each group, after steps 3 and 4. The fit needs at least eight informative sites. Offset and rate scales are fitted independently when the data constrain both, or as one shared scale when their effects are indistinguishable. Robust weights account for scene texture, sensor noise and model outliers. At an accepted site `d_k = a·offset_dn + b·rate_dn_per_s·t_k` and `extra_k = S·max(0, d_k/F) + (σ_m·d_k/F)²`. The scatter `σ_m` is estimated from the residuals, with `--dark-model-error` as its lower limit. Sites with strong local or repeated disagreement stay missing and are repaired from same-colour neighbours.
- Rectangles in `FixBadPixelsList` stay missing.

### 3. Measured exposures

Shutter times in EXIF are rounded labels, often by 0.05–0.1 EV per frame, and the error repeats at each setting. For each pair of neighbouring frames in a group, sites usable in both, without a dark-model correction and at least `max(0.03, low)` in the shorter frame give `x_long / x_short`. The median of at least 2,000 such ratios replaces the EXIF ratio of that step, unless it differs by more than 0.25 EV (plus what a delay of 0.1 ms does to the shorter time) or most comparable sites disagree with it (both reported as warnings).

Which sites enter must not depend on which frame happened to see them brighter. Once anything moves, a site bright in the long frame clips and drops out while one dark in it stays, and a plain median reads low (0.12–0.19 EV for a two-site shift). So with `d = ln(x_long / x_short)` and `q = ln(x_long · x_short) / 2`, the range limits allow `d` only up to `D = 2·min(q − ln low, ln high − q)`; sites are kept where `|d − ratio| ≤ D − ratio`, which cuts both sides at the same distance, and dropped where the short frame's own neighbourhood would clip in the long one. The ratio is found by iterating from the EXIF value.

Large frames are sampled on an odd-stride grid, retried at full resolution, then with sites down to 0.004, when that leaves too few ratios. A step without a usable measurement takes the correction (measured / EXIF ratio) of a measured step with the same two exposure times and EXIF ratio in another group, typically the plain bracket for an ND bracket whose short frames are nearly black; otherwise it keeps the EXIF ratio. The chained ratios are scaled so the group's geometric-mean exposure equals the EXIF one, so absolute levels still follow the metadata. `--exposures exif` skips this step and the next. The report lists each step's EXIF, measured and used ratio and each frame's correction.

**Rows of one frame need not have equal exposures.** With an electronic first curtain the sensor starts row by row and a mechanical curtain ends the exposure. The two do not travel alike, and the lens sees the mechanical one at an angle, so one edge of the image is exposed longer than the other. The error is a time, the same at every shutter speed: nothing at 1/20 s, most of the light at 1/5000 s. It is measured as one curve per group,

`t(y) = t + c₁y + c₂y² + c₃y³`, with `y` from −1 (first row) to 1 (last),

from the ratios of neighbouring frames in 24 bands of rows, down to a signal of 0.004. A robust least-squares fit takes the curve and each step's own ratio together. The scene changes a ratio by the same factor at any speed, whereas this error grows as the time shrinks; that tells them apart. The curve is used only if it explains the bands clearly better than equal rows, was seen over at least 60% of the height, stays under 2 ms and changes the shortest frame by more than about 0.01 EV. A group that cannot show it (a nearly black ND bracket) borrows another's. Every later step then uses each row's own exposure, never less than a tenth of the frame's. The report has it per group as `shutter`.

On a Canon EOS R6 with an electronic first curtain, four brackets of different scenes gave −0.19 ms for the first row and +0.35 ms for the last, that is −2.7 and +1.3 EV at 1/5000 s. Two fast frames fused alone then differed from the slow ones by 0.02 EV or less in every band of rows, against up to 0.5 EV before. With the mechanical shutter the curve is about ±0.05 ms.

**Readings need not be proportional to light.** Two frames see every site at the same ratio of light, so if the ratio of their readings changes with the level, the sensor is not linear. With `h` the error in ln,

`ln(x_long / x_short) = ln r + h(x_long) − h(x_short)`.

The medians of this ratio per step, colour and level (bins of 0.15 in `q`, at least 200 sites, down to a signal of 0.012) give one curve per colour over nodes half a stop apart, fitted by robust least squares with each step's ratio. Levels are taken from `q`, the mean of both readings, because a level that shares the noise of the ratio it explains biases the fit. Steps whose rows are exposed unevenly are left out, and the shutter curve is measured again afterwards, since a bright sky on one side looks like either.

- *What cannot be known.* A power law, `h = k ln x`, changes the ratio by a constant and cannot be told from the exposures. Green is therefore taken as linear on average below 26% of the range. Red and blue share green's exposure ratio, which fixes theirs. Their level is a matter of white balance and stays as it is.
- *When it is used.* Something that moves or changes in the scene bends the ratios too, but not alike in every step. So the fit is repeated with each step left out, and the curves are used only if that moves them by less than 0.8% in all (jackknife), at least three steps show them, and they explain the ratios clearly better than none. Otherwise the sensor is taken as linear. A colour that never gets bright takes green's curve.
- *Reuse.* `--response REPORT.json` (or a project) takes the curves another bracket of the same camera and ISO measured, for a scene that cannot show them. `--response linear` turns this off. The report has the curves as `response`, and `--explain` shows the factor of each reading.

A Canon EOS R6 at ISO 100 reads about 2.2% (G), 3.4% (R) and 4.3% (B) high at 10,100 DN. Eleven brackets of different scenes and days agree on this within a few tenths of a percent and pass the check at 0.15–0.45%; three do not (water and wind, an amber lamp, a dark room) at 2% or more. With a response measured in another scene, the odd and the even frames of a bracket fused alone differ by 0.3–0.5% over the brightness range instead of 0.7–0.9%.

### 4. Noise model

A DNG `NoiseProfile` (or `--noise S,O`) is used as given. Otherwise the model is measured from the bracket. For neighbouring frames at one ISO with `r = E_b / E_a`, the temporal difference `x_b − r·x_a` cancels the scene and has variance `S·x_b·(1 + r) + O_b + r²·O_a`. The difference is evaluated in 8 × 8 tiles of the sampling grid, each giving a 4σ-clipped variance and mean level. Motion, misregistration and texture only add variance, so estimates use the 10th percentile of the tile values, divided by its expected bias for Gaussian noise (the Wilson–Hilferty chi-squared quantile).

- With optical black in every frame, `O` per frame is the masked-pixel variance in normalized units, and `S` is the corrected 10th percentile of per-tile `(V − O_b − r²·O_a) / (x_b·(1 + r))` over tiles where shot noise is at least twice the read term.
- Otherwise the corrected 10th-percentile variance of each pair's tiles in 24 logarithmic level bins (at least 20 tiles each) feeds a relative-weight least-squares fit of `S` and `O`.
- A frame at an ISO without a fit scales the nearest ISO's fit in proportion. With no fit at all, a generic `S = 3·10⁻⁵ · ISO/100`, `O = 2·10⁻⁸ · ISO/100` (or the optical-black `O`) is used with a warning.

The noise model sets the merge weights, the variance output and which samples are reliable enough for attenuation calibration.

**Motion (off by default).** With `--align report` or `apply` and more than one frame, every frame's motion against the first group's reference frame is estimated from log-rate quad images: per tile of 128 × 128 sites a translation by robust Gauss–Newton, and per frame a rigid camera model (translation and roll) fitted to the tiles. Frames are chained through the pairs that share the most valid quads, inside a bracket where possible. The report's `alignment` block holds each frame's shift, roll, log-gain and tile field. `report` changes nothing else and names frames shifted by more than 0.5 sites in a warning. `apply` reads each aligned frame at the reference site's position in it, bilinear over the four nearest sites of the same colour (σ² scaled by Σw²), each site scaled by its own flat-field gain relative to the reference site's; a missing site makes the sample missing and a clipped one makes it a lower bound. Every later step that reads frames (merge, deghosting, attenuation calibration, exposure ratios, measured again after the estimate) then sees aligned frames; the noise fit keeps unaligned pairs. In the merge an interpolated sample also carries an interpolation error that shifts weight toward frames whose sites land on the pixel (step 5). `--demosaic splat` goes further and merges every colour at every pixel (step 10). [ALIGNMENT.md](ALIGNMENT.md) has the method and its accuracy.

### 5. Merge each group

1. **Seed.** Triangular weights inside `[low, high]`: `w1 = max(0, min(x − low, high − x))`, and `seed = Σ w1·L_k / Σ w1`. If no frame lies inside the interval, take the longest usable frame's `L`.
2. **Inverse-variance merge.** The expected fraction is `x̂_k = max(seed, 0)·E_k`, the weight is `w_k = E_k² / (S·x̂_k + O + extra_k)` for usable frames, and `L = Σ w_k L_k / Σ w_k` with `var(L) = 1 / Σ w_k`. The weight uses the predicted signal rather than the noisy sample, which avoids bias. A sample interpolated over several sites (a moved frame, or a colour the pixel did not measure under `--demosaic splat`) has an interpolation error `(1 − Σw²)·D`, where `D` is the scene detail measured from the least noisy such frame: the spread of its sites beyond ten times what their noise explains. Its weight is multiplied by `1 / (1 + (1 − Σw²)·D / var_m)`, with `var_m` the noise of the merge, so a frame that measured the pixel dominates where detail is far above the noise, and frames whose sites land alike keep the noise weights relative to each other. `var(L)` then propagates the weights. Without interpolated samples the merge is unchanged.
3. **Motion rejection on 2 × 2 quads**, so all four sites of a quad come from the same frames and motion does not turn into colour fringes. The quad value `Q_k` is the mean of its four sites' `L_k`, defined where all four are usable and at least `low`. The reference is `--reference` (first group only), or the frame with the most quads defined. A quad is moving if any frame has `|ln Q_k − ln Q_ref| > ln 2 · deghost_ev`. The moving mask is dilated by one quad, and moving quads take the reference frame alone where it is usable. This needs at least three frames in the group. Alignment can register different brackets against each other, but motion rejection works only within a bracket.
   **Consistency where the reference clips** (`--consistency`, `auto` by default: on with `--align apply`, off otherwise, so unaligned output is unchanged). Quad deghosting cannot look where the reference clips, and there a flickering light (a PWM-dimmed LED sampled by a short exposure at some phase of its cycle) or motion makes the remaining frames disagree; their mean then steps wherever the usable set changes, as rings around each light. A longer exposure averages more of the flicker, so at sites where the reference is not usable the frames no longer than it are consulted from the longest down. If a clipped frame's bound is more than `deghost_ev` above the next usable reading, the short frames caught other phases of the light, dim or at a flash's peak, and the site keeps the bound, flagged `LOWER_BOUND` and `INCONSISTENT`. Otherwise that longest usable reading stands in for the reference: with deghosting on, readings that depart from it by more than `deghost_ev` and 4 σ of their combined noise are dropped, flagged `MOVING`. Frames longer than the reference do not count: hand-held, they are the most blurred and their clipped areas spread along the shake. The report's `consistency` block says whether the rules applied.
4. **Nothing usable at a site.** Use the shortest near-white fallback if one exists. Otherwise keep the shortest unsaturated reading from the clip dilation zone, flagged `ADJACENT_CLIP_FALLBACK`. For direct saturation the reading is known only to have reached the clipping threshold, so each directly saturated frame bounds the site at `L ≥ (1 − clip_margin − d) / E`, with `d` the frame's modelled dark signal there; the strongest of these bounds is kept, flagged `LOWER_BOUND`. Mark `MISSING` when the site has neither a measurement nor a bound.
5. **Statistics** go into the report: the fractions of unsupported, shadow-only, lower-bound, missing and moving sites.

### 6. Attenuation calibration

A group with `ev: "auto"`, a `calibration_mask`, a `drift_mask` or a `calibration_reference` is compared with its unattenuated reference group (the first group by default), merged on the overlap.

**Measuring the strength.** Per colour, samples are sites inside both groups' validity and the calibration mask where the reference merge is a real measurement (not a bound, fallback, missing or moving) with SNR of at least 10, and where an attenuated frame reads the site unclipped. Each sample gives `ev = log2(E_k · L_ref / x_k)`. Selecting samples by their own noisy reading would favour those that happened to read high, so selection runs twice: a first estimate from samples whose reading has SNR of at least 5, then the final one from samples whose *predicted* reading `E_k · L_ref · 2^−ev` lies in `[low, 0.8·high]` with SNR of at least 5. A strong filter can leave only low-signal overlap (a 14 EV filter's longest frame may be darker than the reference's shortest), and thousands of such samples still give the median to about 0.01 EV. The estimate is the median, with samples further than `max(4 MAD, 0.1 EV)` from it dropped and the median taken again. At least 2,000 distinct sites per colour must remain after that rejection; several attenuated frames observing one site against the same reference estimate count once, because they add no scene coverage. The report gives both counts, `sites` and `samples` (frame observations). Otherwise the run fails, giving the counts and, when one colour was measured, how far the longest attenuated frame (at that strength) is from the shortest reference frame. Large images are sampled on an odd-stride grid across all Bayer phases, with sparsely represented colours retried at full resolution.

- **Spatial check.** In 64 × 64 blocks with at least 50 samples, blocks whose median differs from the group's ev by more than 0.25 EV (filter edge, glare, a moved cloud) are listed as `blocks_flagged` with a warning. When most blocks differ, the warning says that the filter does not have one strength there, as when it covers only part of the view. They are diagnostic and do not change the composition.
- **Scene drift.** On `drift_mask` sites, which the group's frames record without attenuation, unclipped readings with SNR of at least 5 are compared with the reference merge. The median change is reported when at least 100 samples support it. Drift above 0.2 EV warns with automatic `ev` and fails with a manual `ev` unless `--allow-scene-drift` is given.
- **Given strength.** A manual `ev` is used as given. Measurement still runs when a calibration setting asks for it, and values differing by more than 0.2 EV warn.

### 7. Composition

The [brackets file reference](cli/groups.md) describes the manifest format. Validity masks apply before clipping dilation, exposure and noise measurement, dark-model fitting, motion rejection and calibration. Each group is merged in camera space over its validity mask and multiplied by its per-colour attenuation correction `2^ev`; attenuated contributions are flagged `FROM_ND`. At each site a clean sample is preferred over an adjacent-clipping fallback, which is preferred over a lower bound, and between two lower bounds the higher (more informative) bound is kept. A later group replaces an equal-quality sample only inside its `contribution_mask`; everywhere else it fills only what earlier groups measured worse, so a site stays missing only when no group is valid there. A measurement more than 10% below an earlier lower bound contradicts it and is flagged `INCONSISTENT`; a contribution mask takes the measurement anyway. For a filling group the clipped sites within the clip dilation (at least 3 × 3 sites) decide together, so that the colours of a spot come from one group: if the group confirms any of their bounds, it supplies all of them and the adjacent-clipping fallbacks between them; if it only contradicts, the bounds and the fallbacks stay. Decided site by site, a cloud that clips green alone and then moves on turns green, and the sun's surroundings, where bloom clips more than the light would, turn pink. The mosaics of groups no later calibration needs are released after each merge. Missing eligible defects may be repaired, but sites with no eligible contribution stay uncovered.

**Soft edges.** A group has the weight `w` that its validity mask gives, from 0 for black to 1 for white. Each site records how far it is covered, `k`, which starts as the first group's `w`. A later group with a sample of equal quality takes the part `max(0, w − k)`, which raises `k` to the larger of the two; so two blocked brackets that end at the same edge fade like one. Inside a contribution mask it first replaces the share `r`, the smaller of `w` and the value of that mask, and `k` becomes `r + (1 − r)k` before the rest is filled. The parts are divided by their sum, so a site that nothing else covers keeps its value. Signals blend linearly after the attenuation correction and offset match, variances with the squared shares; flags are united, and the site's source is 65535. Samples of unequal quality never blend: a clipping bound has no value to average. Sites with `k < 1` stay out of the offset measurement below, since what fades out there, such as the sun's rays, is not glare.

**Offset matching.** Groups after the first are matched to the composite of earlier groups with an additive offset per colour, unless the manifest sets `"match": "none"`. The typical cause is the sun's veiling glare: an open bracket sees the scene plus a smooth veil that a blocked bracket does not, and pasting its samples in place of the blocker leaves a bright patch. The offset `D = L_group·2^ev − L_composite` is measured on sites where both are precise (clean, SNR of at least 10), outside the group's contribution mask, as the median in 32 × 32-site cells with at least 16 samples. Four things then keep an error in one place from spoiling another:

- *Weights.* A scene that changed between the brackets (a setting sun, a moved cloud, an exposure slightly off) disturbs a cell in proportion to its brightness, so a cell counts with weight `1/(0.03·L)²`. Neighbouring cells are tied with `1/(0.3·D)²`, since glare varies from cell to cell in proportion to itself. The offset `D` minimises the sum of both, and only the ratio of the two constants matters. A 5% change of a bright sky thus no longer counts as glare on the dark ground beside it.
- *Ceiling.* The offset is part of what the group measured, so in a cell without a measurement it cannot exceed the 5th percentile of the group's own signal there.
- *Scene change.* What the offset leaves over at the known cells is taken as a change of the scene and interpolated harmonically into the replaced area, so that no step shows at its edge. It is applied as a share of the signal, but never by more than the change seen in absolute terms, so that it does not rescale the sun.
- *Uncertain colour.* The offset is only known to a relative error `ε`: how far strong-glare cells lie from the mean of the cells on either side (68th percentile, measured in each group; 5% where there is too little glare to tell), times the distance in cells to the nearest measurement. With `ρ = signal/offset − 1` per colour (3 × 3 mean in the mosaic) and `β` its mean over the colours, the remainder keeps its own colour with weight `β²/(β² + ε²)` and otherwise takes that of the offset, which is that of the light that caused the glare: a grey object stays grey. The level is `(ρ + √(ρ² + ε²))/2`, which is `ρ` where that is well above `ε`, and stays positive.

On two real scenes (Gear 360 and Canon R6, sun in view), parts of the blocked bracket that were measured were hidden and refilled from the open bracket. Compared with plain interpolation of `D`, pixels with a visibly wrong colour (chromaticity off by more than 0.1) fell from 15% to 10% and from 6% to 1.7%, the 99th percentile of the colour error from 0.51 to 0.21 and from 0.26 to 0.12, and pixels left at zero from 3% and 0.5% to none.

Measured gain between real glare-affected brackets stays within a few percent of 1 inside a cell, so the additive model holds; it cannot recover structure that exists only inside the replaced area, such as a diffraction spike running along a blocker that points at the sun. The field needs a measured cell in every colour; otherwise nothing is corrected. The report gives a `status` (`no_sites`: the group inserted nothing; `no_overlap`: some colour has no measured cell, listed in `anchored`; `corrected`), the overlap samples, measured cells, corrected sites, how many of them have an uncertain colour (weight below one half), unresolved sites (every inserted site left uncorrected, also when no field could be built), and the median offset (camera RGB at output scale) and its median share of the group's signal.

### 8. Flat field

`--vignette dng` (default) applies every `GainMap` in OpcodeList2 to the merged sites it covers. The Bayer sample uses the pixel centre, `v = (row + 0.5) / image_height` and `u = (col + 0.5) / image_width`, matching [Adobe's GainMap reference implementation](https://android.googlesource.com/platform/external/dng_sdk/+/refs/heads/android14-prebuilt-test/source/dng_gain_map.cpp). Gains are interpolated bilinearly with edge clamping, and `L`, lower bounds and variance are scaled by the gain and its square. A DNG without OpcodeList2 gets no flat field, and the report says so. `--vignette FILE` takes an EXR of the full frame with three channels (a site takes its colour's channel) or one channel per site. `none` skips it. The gains are the reference frame's, computed per site before the merge: interpolated reads (`--align apply`, `--demosaic splat`) scale each site they use by its gain relative to the gain of the pixel and colour being read, so a moved frame is corrected for the vignetting of the sites that saw the scene point. A full-colour site carries its colour's gains interpolated at the pixel with the bilinear demosaic's taps.

### 9. Highlights and missing sites

These run after the flat field so colour comparisons use flat-fielded values.

- **Lower-bound sites** (`--highlights reconstruct`, the default) are estimated from the channels that did not clip, in white-balanced camera space, before the colour matrix mixes channels:
  - Quads with a lower-bound site form 8-connected regions. The unclipped quads within two quads of a region give its colour as ratios of channel sums, so bright rim quads outweigh dim, aliased edge quads. A region needs at least four rim quads.
  - Each clipped site is the mean of its 3 × 3 neighbourhood's unclipped other-colour sites, each multiplied by the region's ratio to the clipped colour. It never drops below its own bound, nor below a neighbouring bound carried through the ratio. Where all channels clip, the bounds set the level and the rim sets the colour.
  - Without a usable rim the colour is unknown and the estimate is neutral: the brightest carried value wins.
  - Raised sites keep `LOWER_BOUND`, gain `RECONSTRUCTED`, and inherit the flags and sources of what set their value: the neighbours whose measurement was used, or the neighbouring bound carried through the ratio, and, when the rim gave the colour, every rim quad. A value from a measurement carries that measurement's variance through the ratio; a value from a bound has zero variance.

  The estimate assumes the clipped area has the colour of its rim, which suits small sources such as the sun's disc and a lamp. A clipped area that differs in colour from everything around it cannot be recovered. `neutral`, the previous default, raises each lower-bound site to the quad's brightest white-balanced value: fully clipped areas come out neutral instead of magenta, but a site raised past its own bound (green to red's level, say) makes a partly clipped source yellow. `bound` leaves the raw bounds.
- **Missing sites** are filled with the variance-weighted mean of the nearest same-colour sites with data (R and B: the four sites two away horizontally and vertically, then the four diagonals. G: the four diagonal G neighbours) and flagged `FILLED`.

Repairs keep `MISSING` as a record of absent measurements and inherit quality flags and group source IDs from the donors actually used. Sites excluded by every contribution mask remain `MISSING | UNCOVERED` and provide no interpolation taps to their neighbours.

#### Colour fringes of the lens (`--ca`)

A lens images red and blue at slightly another size than green (lateral chromatic aberration), so an edge between leaves and sky turns magenta on one side and green on the other, more so towards the border. This is a displacement, and it is undone on the mosaic before the demosaic, because the demosaic takes one colour's detail from another. The merged mosaic suits this best: hardly anything in it is clipped, and its shadows are clean.

*Measurement* (`auto`, the default). In each tile of 128 × 128 sites, every colour is blurred alike (Gaussian, σ 1.2 sites) and its logarithm taken. Robust least squares then finds the shift, gain and level that map green onto red, and onto blue. A tile counts if it has detail well above the noise: an error of the shift below 0.12 sites and a correlation above 0.9. One curve per colour is fitted to the tiles, robustly. Nothing in it is specific to a camera or lens:

`d(q) = (k₀ + k₁r² + k₂r⁴)·q + t`

`q` is the position from the centre of the lens's image in half diagonals, `r` its length, and `t` a constant shift, the share of a slightly decentred lens element. Beyond the farthest radius measured the radial part keeps its size. The curve is used only if

- at least 60 tiles stand behind it,
- the median displacement is above 0.04 sites,
- the curves of two halves of the tiles agree within 0.06 sites, and
- it leaves less than 70% of the tiles' displacement unexplained.

*Two lenses.* An image at least 1.8 times as long as it is wide can hold two lenses side by side, as from a dual-fisheye camera. It is then also measured as two halves, each with its own centre, curves and tests, and the halves are used if they leave less of the displacement than one lens does. A half without a usable curve keeps its colours. Two lenses that do not each fill one half are not recognised.

*Smear.* A colour channel sees a range of wavelengths, each displaced a little differently, so its image is also smeared along the radius. Blue's is the most, and it leaves a purple halo beside bright edges even when the displacement is right. The smear is measured as the weighted mean of green's light around a point that gives the colour's: at 11 places along the radius, up to 4.5 sites one way and 9 the other, and on two rings, with weights that change with the radius. It comes from up to 80 000 sites at least three times darker than their surroundings, where stray light shows, by robust least squares without negative weights. The colour's ratio to green comes from sums over cells of 96 sites, which bright parts decide. The smear is used only if it lowers the median misfit by a tenth or more in the half of the image it was not fitted to.

*Correction.* The red or blue of the point that green sees at `p` lies at `p + d`, between sites two apart. Straight interpolation there would lose the detail that green has kept, and gain nothing: the edges would trade one false colour for another. What is interpolated instead is the logarithm of the colour's ratio to the green that saw the same point, which is smooth where the hue is, however steep the edge. The ratio times the green at `p` is the new value, limited to 1.5× beyond the sites it came from. With a smear, the ratio is taken to green smeared alike and multiplied by the sharp green, which takes the halo away. A colour need not follow green, so both steps are checked in each 3 × 3 sites of the colour: the smear counts only as far as it makes the ratio smoother, and green guides only as far as the ratio is smoother than the colour itself. Where a site or its greens are less than 8σ above the noise, the straight interpolation is used, because logarithms of noisy values are biased. Flags, frame counts and source IDs come from the sites read, the variance from their weights; green's own noise is left out.

`--ca REPORT.json` takes the curves from another image's report or project, for a scene without enough detail through the same camera, lens, focus and aperture. `off` changes nothing. The report's `chromatic_aberration` block has, for each lens, its part of the image, both curves, the tiles behind them, the median displacement before and after, and the smear.

Measured on a Canon EOS R6 with a manual 8 mm fisheye: at 2000 px from the centre red lies 0.5–0.9 and blue 0.3–1.1 sites too far out over nine scenes; it differs between shots, which is why each image is measured. In foliage against the sky, displacements left in the result are 0.04 (red) and 0.08 sites (blue), from 0.45 and 0.68, and pixels with twice as much red and blue as green fell from 11.8% to 3.0% by undoing the displacement and to 0.6% with the smear, or 0.1% with `--demosaic mhc`. In a Gear 360 image the displacement fell from 0.78 and 0.72 (red, two lenses) to 0.14 and 0.12 sites, and from 0.43 to 0.21 and 0.16 (blue). The colour chart results below change by at most 0.03 ΔE00.

What stays: a smear is only undone where green shows the edge, so a halo wider than about 9 sites, or beside light that green did not measure, remains, and green's own blur is untouched.

### 10. Demosaic, once

Demosaicing runs on the float mosaic, which can span more than 20 EV and is never converted to integers. `bilinear` (default) takes each missing colour as the mean of its nearest same-colour neighbours. It is linear, so it commutes with exposure scaling. `mhc` uses Malvar–He–Cutler 5 × 5 gradient-corrected filters. These add detail of one colour to another, which assumes balanced channels, so each tap is weighted by `wb_tap / wb_target`: the result equals MHC on the white-balanced mosaic. It falls back to bilinear where the correction exceeds half the bilinear value or any site in the window is a lower bound, uncovered or an unfilled hole. Uncovered and unfilled taps are omitted. Image borders are mirrored.

`splat` replaces merge-then-demosaic with a merge of every colour at every pixel. Each frame is read for each colour at the pixel's position in it (through its motion with `--align apply`), bilinear over the four nearest sites of that colour, and the frames are merged there as in step 5, interpolation error included. Without motion this is the bilinear demosaic of the merged mosaic, up to float rounding. With motion a frame that measured a colour at the pixel outweighs the interpolated ones, so frames one site apart give every colour at every pixel. The rest of the pipeline then works on three sites per pixel: composition and offset matching per colour (a cell needs as many samples per site of its colour as in the mosaic), repair from the same colour of neighbouring pixels, highlight reconstruction from the pixel's own unclipped colours times the rim ratios, and the colour matrix without a demosaic. Masks apply per pixel: a pixel's own site decides whether a group covers all three of its colours, and a pixel beside a validity edge has no reading of the colours whose sites lie beyond it. `--edges` does not apply; the report's `edges.method` is `none`, and the steep-edge fringes it corrects (the sun's rim) return. `--write-cfa` writes each site's own colour. Counts in the report (`measured_sites`, offset-match sites) are per colour sample, three per pixel. The merge holds three sites per pixel, roughly doubling peak memory.

`--edges ratio` (default) replaces the straight average on steep edges. Beside a source far brighter than its surroundings, such as the sun's disc, brightness can change tenfold per site. A mean of neighbours that differ 15–75× is dominated by the bright side, so the colours a site did not measure come out several times too high for the one it did. At a blue site the result is B/G far below the true ratio, which the AP0 matrix turns negative. There the missing colours are estimated in log space, which is exact for constant hue:

- Green at a red or blue site is taken along the direction with the smaller log gradient, Hamilton–Adams style. The site's own colour corrects the curvature (`½(g₋₁ + g₊₁) + ⅛(2c₀ − c₋₂ − c₊₂)`, exact to second order in log), and the result is limited to the range of the green neighbours.
- Red and blue are that green times the geometric mean of the neighbours' colour-to-green ratios, each neighbour using its own green estimate.

The log estimate blends in linearly in log contrast, from 2× to 4× between the largest and smallest taps a straight average would use. Every site in the 7 × 7 window must be measured or filled, positive and at least 8 σ above its noise, since logs of noisy values are biased; otherwise the site keeps the straight average. A lower bound passes that test (its variance is zero) and is used at its value, as the straight average uses it. The kernel weights are rescaled to the new value, so variance keeps its relative size; flags and sources come from those taps and from every other site the estimate read, up to three sites away. Both estimates scale with exposure. Pixels interpolated this way get `EDGE_RATIO`, and the report gives their count under `edges`. `--edges linear` keeps the straight average everywhere.

### 11. Colour

With `--space aces`, `out = M · diag(wb) · camera`: camera RGB is white-balanced, then taken to AP0 by one 3 × 3 matrix. `rawfuse` configures an `rta::util::ImageConverter` from the reference frame to obtain the multipliers and the matrix, then applies them itself, so variance propagates through the combined demosaic and colour weights.

**White balance** decides which camera colour is neutral. The multipliers are normalized so green is 1; only their ratios matter, and the green level never depends on the white balance.

| `--wb` | Neutral is |
|---|---|
| `median` (default) | the median of the first bracket's as-shot values |
| `reference`, `frame:N` | one frame's as-shot value |
| `custom:R,G,B` | whatever these multipliers make equal |
| `illuminant:NAME` | a white object under that light, whatever the camera chose |

`NAME` is a CIE daylight (`D55`, `D5500`), a blackbody (`3200K`) or an illuminant file in the rawtoaces database. With spectral data for the camera the multipliers come from its sensitivities. Otherwise they come from the camera's colour matrices, interpolated between two calibration illuminants in reciprocal temperature as DNG specifies; `white_balance.illuminant_source` in the report says which (`spectral` or `color_matrix`).

**Matrix.** `--matrix` is passed to rawtoaces' `matrix_method`.

- `spectral` fits the matrix to 190 training reflectances seen by the camera's measured sensitivities and by the CIE 1931 observer under one illuminant. That illuminant is the one named by `--wb illuminant:`; otherwise rawtoaces picks the one whose white balance is closest to the multipliers, from a list in 500 K steps. The report (`matrix.illuminant`) and the EXR record it.
- `metadata` uses the DNG's colour matrices, or for other formats LibRaw's D65 matrix for the camera, which is also `adobe`.
- `auto` (default) is `spectral` when the database has the camera and `metadata` otherwise. For a white balance other than the reference frame's, rawtoaces is configured with `WBMethod::Custom`, because it derives the illuminant, and so the matrix, from the white balance.
- `custom:FILE` holds nine numbers, camera RGB to AP0, used exactly as given.

The report keeps the requested `method` and adds the `resolved` solver, the `fallback_reason` and the `spectral_database` search path. rawtoaces' warnings join the report's; `-q` silences its other messages. Forced `--matrix adobe` rejects DNGs with a non-RGB plane order, because LibRaw may supply an identity fallback matrix for them. With `--space camera`, camera RGB is written without white balance or matrix, and both are recorded in the report and EXR header. rawtoaces' lens correction is not used.

**A neutral stays neutral at its own level.** For every method except `custom:`, a white-balanced neutral `(v, v, v)` maps to AP0 `(v, v, v)`, because the rows of the matrix sum to 1. The spectral solver guarantees that. For the metadata methods `rawfuse` ensures it:

- rawtoaces leaves the DNG matrix's scale at the luminance of `1 / wb`, which follows both the white balance and the arbitrary scale of the multipliers. The matrix is divided by its green row's sum.
- For other formats the camera values go to XYZ through LibRaw's matrix (camera white to D65), and the Bradford adaptation from D65 to the ACES white (x 0.32168, y 0.33767) is computed here. rawtoaces 2.2's constant for that step is 0.45% off in X, a cast of about 1 ΔE00 on greys.

### 12. Scale and write

The merge produces a rate `L`: the sensor signal, as a fraction of saturation, per second at ISO 100 and f/`N_ref`. A green rate of 1 would just saturate a one-second exposure. `--normalize` picks what the output's 1.0 stands for:

| `--normalize` | Output | 1.0 in a neutral is |
|---|---|---|
| `geomean` (default) | `L · E_ref` | just saturating in a frame of the first group's geometric mean exposure `E_ref` (equal to its EXIF geometric mean, see step 3) |
| `none` | `L` | just saturating in 1 s at ISO 100 and f/`N_ref` |
| `luminance` | `L · C · N_ref²` | 1 cd/m² |
| `custom:K` | `L · K · N_ref²` | a perfect diffuser in the light where `K` was measured |

**Compared with rawtoaces.** rawtoaces multiplies its output by a headroom of 6 by default, so a neutral that saturates the camera becomes 6.0. `rawfuse` applies no such factor. A single frame fused with `geomean` is therefore 6 times (2.6 stops) darker than the same frame from rawtoaces with default settings; `rawtoaces --headroom 1` is the comparable setting. Neither places 18% grey at 0.18: that is a grading decision, or a measurement (`custom:K`).

**Brightness from a chart.** `tools/colorchecker.py` fits a line `value = slope · reflectance + offset` through the grey patches in the camera's green, which no white balance changes, and prints `K = exposure_reference / (slope · N_ref²)`. The offset is the glare on the chart, so glare does not make other images darker. Without a dark grey the line cannot be fitted, and the mean ratio of the greys takes the place of the slope. `K` holds for other exposure times and apertures, as `C` does. Brackets with other exposure times still differ by the error of their EXIF geometric mean (step 3): five of the seven frames instead of all of them moved it by 1 to 3% in three brackets of a Canon EOS R6.

**Luminance.** The scene luminance behind a rate is `C · N² · L` cd/m². From ISO 12232's saturation-based speed (`S = 78 / H`) and the usual sensor exposure `H = 0.65 · Lv · t / N²`, the nominal constant is `C = 78 / (100 · 0.65) = 1.2`. Cameras rate their ISO differently and lenses lose light, so the nominal value can be half a stop or more off. `tools/colorchecker.py --lux` measures `C` for a camera and lens; pass it with `--luminance-constant`. With either option the report's `white_luminance` and the EXR's standard `whiteLuminance` give the cd/m² of a neutral 1.0 under any `--normalize`, so a `geomean` file can be converted later. An ND or manual lens that records no aperture needs `--f-number`. Vignetting without a flat field, and light loss the f-number does not describe, stay in the values.

- Signed linear output is preserved. `--floor F` applies a positive minimum to every channel after the flat field, colour and normalization, and counts affected pixels.
- R, G and B are half floats when every value is within ±65504, the largest half, and float32 otherwise: a bright light source can overflow half, mostly with `--normalize none` or `luminance`. A `--floor` below 6.1e-5, where half loses precision, also keeps float32. Normal half values round by at most 1 part in 2048. Subnormal values have a fixed spacing of 2⁻²⁴. The report's `pixel_type` is `half` or `float`. Variances are always float32, since most are too small for half.
- The EXR is ZIP-compressed (`--compression none`: not compressed), with channels R, G, B at the full active-area size and `chromaticities` set to AP0 for `--space aces`.
- Non-finite merged CFA signal or variance, and non-finite output RGB or variance, abort before any output is published. Outputs are staged and published individually using hard links or renames. Publication of the set is not atomic.

## Outputs

### EXR attributes

| Attribute | Content |
|---|---|
| `rawfuse:version` | program version; its presence marks a fused file |
| `rawfuse:space` | `aces-ap0` or `camera` |
| `rawfuse:orientation` | the EXIF orientation the image was already turned by; 1 for sensor order. Viewers need not turn it again |
| `rawfuse:exposureReference` | `E_ref` (seconds at ISO 100, f/`N_ref`); 1 with `--normalize none` |
| `rawfuse:whiteBalance` | normalized multipliers applied (R G B) |
| `rawfuse:matrix` | the 3 × 3 matrix applied (or to apply) |
| `rawfuse:matrixMethod` | the matrix method that was used |
| `rawfuse:illuminant` | the spectral solver's illuminant, when it was used |
| `whiteLuminance` | cd/m² of a neutral 1.0, with `--normalize luminance` or `--luminance-constant` |
| `rawfuse:report` | the report's file name |
| `rawfuse:referenceFNumber` | aperture used to normalize effective exposure |
| `capDate` | capture date of the reference frame |
| `expTime`, `isoSpeed`, `aperture` | geometric-mean equivalent exposure time, ISO 100, and normalization aperture; only with `--normalize geomean` |

A non-DNG capture date is LibRaw's local wall-clock timestamp, formatted as local time. For dated bad-pixel entries that wall-clock time becomes UTC through the DNG's `OffsetTimeOriginal` (or `OffsetTime`), else `--camera-timezone`; with neither, the capture time counts as unknown and every dated entry applies. The report gives `capture_utc` and `capture_time_source` per input.

### Auxiliary channels (`--flags`, `--variance`)

`--variance` adds the first, `--flags` the others and `--aux` all of them.

- `var.R`, `var.G`, `var.B`: variance of the output values (float32).
- `frames` stores the maximum frame count among contributing sites as a half float. Counts above 2,048 may round and counts above 65,504 are capped.
- `flags` (UINT bit field): bit 0 `LOWER_BOUND`, 1 `FROM_ND`, 2 `MOVING`, 3 `FILLED`, 4 `MISSING`, 5 `INCONSISTENT`, 6 `FLOORED`, 7 `ADJACENT_CLIP_FALLBACK`, 8 `UNCOVERED`, 9 `RECONSTRUCTED`, 10 `EDGE_RATIO`. `FROM_ND` marks any attenuated group's contribution. Repair, highlight and demosaic donors are included, and for `EDGE_RATIO` pixels every site the log-space estimate read.
- `source` (UINT): 1-based group ID in manifest order (1 for positional frames), 0 for no source, 65535 for mixed sources. RGB source IDs include repair, highlight and demosaic dependencies, including the rim behind a reconstructed highlight and the wider window of a steep-edge estimate.

`--write-cfa PATH` writes the merged mosaic after the flat field and before repair and highlight handling, always in sensor order. `Y` is the unscaled rate, `var` its variance, and `flags` and `source` describe the site before repair. The `rawfuse:cfa` attribute records the Bayer pattern. With `splat`, each site contributes just its own sensor colour.

OpenImageIO normalizes integer channels to [0, 1] when asked for floats, so read `flags` and `source` in their native UINT type.

### JSON report

The report (`OUT.json` by default; the Mac app keeps it as `result` in the project) records, among other things: the version, each input's path, group, role, exposure, ISO, f-number, EXIF and measured effective exposure, AsShotNeutral, ImageDescription, XMP, levels, optical-black spread, noise model and its source (`dng`, `custom`, `measured` or `generic`), and defect counts; the noise fits; the curves of the lens's colour fringes; the reference frame; the output's size and, in `orientation`, how it was turned and the sensor's size (the places of lenses, calibration blocks, shutter bands and motion are the sensor's); the white balance and matrix used; the exposure reference; the flat field; per group its masks, ev, calibration, exposure steps, offset match, dark model fit and selected-site counts; merge statistics; and warnings. `command` and `working_directory` record how the program was called, so that a result can be repeated. In a project, paths in the report below the working directory start there, and `working_directory` itself starts at the project's folder (`.` when they are the same), so that the folder can be moved.

### One pixel's path (`--explain ROW,COL`)

Prints, for a zero-based pixel of the output, every number between the files and the output: each frame's raw value, black and white level, exposure, rate, noise, share of the merge and state; the group merges and which group was kept; flat field; the correction of colour fringes; a 3 × 3 mosaic neighbourhood for bilinear and MHC, which may also use sites outside this window; white balance; the matrix rows written out; and the output scale. Repeat the option for more pixels. The report stores the same data in `explain`. The frame table describes the colour measured at the sensor site. With `splat` the merge supplies three colours directly and the trace omits the mosaic neighbourhood.

### Colour accuracy (`tools/colorchecker.py`)

Compares a fused photograph of a built-in or custom chart with the chart's reference and prints ΔE00 per patch. It fits one exposure factor on the greys, then reports three figures: as rendered, with the remaining grey cast removed, and with glare removed too. A large first and small second figure means the white balance is off, and the tool prints the `--wb custom:` that corrects it. It also prints a `--normalize custom:` for the light (step 12). A large second and small third means the chart mirrors a bright surface: glare adds the same light to every patch, so it is the offset of a line through the greys. For the SpyderCheckr 24 and for charts you measured yourself, the black patch is left out of this line if there are three other greys and one of them reflects less than 10%. Their references come from a spectrophotometer. Patches have some sheen, so how dark black looks depends on the angles of the light and the camera, and a spectrophotometer measures at angles of its own. The glare can come out slightly negative when the photographed greys look darker than the measured ones. A large third figure means the matrix or the light is.

- `--chart classic` uses the published D50 colours of the ColorChecker Classic. Under any other light these are only adapted, which adds an error of its own.
- `--chart spydercheckr24` uses the D50 colours of one SpyderCheckr 24, measured with an X-Rite ColorMunki; every patch is the mean of 6 to 26 readings. They fit photographs better than Datacolor's data sheet. When another built-in chart, or another order of the corners, fits much better than what was asked for, the tool says so.
- `--chart FILE.csv --light FILE.csv` uses the chart's measured reflectances and the light's measured spectrum. This is the reference to trust. The reference XYZ is adapted to the ACES white with CAT02, as rawtoaces' spectral solver does. [`charts/spydercheckr24-measured.csv`](../charts/spydercheckr24-measured.csv) holds the reflectances behind the built-in SpyderCheckr 24. Use it with `--light` when the light is far from D50. The ColorMunki does not measure below about 400 nm, so the values there repeat the first measured one.
- `--lux` with the illuminance measured at the chart prints the `--luminance-constant`. It assumes matte patches lit evenly.

Measured on a SpyderCheckr 24 with a Canon EOS R6 and a fisheye lens, mean ΔE00 with the greys balanced and glare removed (the light was not measured, so the reference is only adapted from D50):

| Light | Glare on the chart | `--matrix spectral` | `metadata` |
|---|---|---|---|
| Direct sun | −0.4% | 1.4 | 1.9 |
| Open shade | 0.0% | 1.3 | 2.0 |
| Room, window light | 0.2% | 1.2 | 2.1 |
| Covered veranda | 0.5% | 1.8 | 2.9 |
| Amber lamp, about 1700 K | 1.3% | 5.7 | 6.2 |

These photos show the card that was measured, so another card can score slightly worse. Over eight sets of photos in different light, the mean is 2.4 with the measured colours and 2.9 with Datacolor's. The measured card differs from Datacolor's sheet by 1.8. The black, blue and white patches differ most, and the greys in the sheet are slightly pink and yellow where the measured ones are nearly neutral. The card differs by 0.9 from the values that come with ArgyllCMS, which were measured on one 48-patch SpyderCheckr in 2011. A 3 × 3 matrix fitted to 23 of the patches and tested on the one left out improves the mean by only 0.05 or less over `spectral` in sun and shade. `spectral` was the better of the two in every light. Three single photos without clipped patches, developed with rawtoaces, agree with `rawfuse` within 0.04 ΔE00 on every patch.

## Errors and warnings

Exit code 2 with a one-line reason: frames of different size, CFA pattern or camera; a non-Bayer or linear raw; a frame without an exposure time; the same file given twice, including through a hard link; an existing output without `--force`; automatic `ev` without enough overlap; a manual `ev` with measured drift over 0.2 EV unless `--allow-scene-drift` is given.

Progress and outcome lines go to stderr as each stage finishes: the frames read, each bracket's exposure range and how its steps were measured, the noise model, each group's attenuation, the sites it supplies and its offset match, the merge result and the files written. `-q` keeps only warnings and errors; `-v` also lists each frame as it is read.

Warnings go to stderr and the report: exposure steps that could not be measured or were not trusted, differing ISO between frames, a generic noise profile, flagged calibration blocks, scene drift, an unimplemented opcode, AsShotNeutral spread across frames, nonzero BaselineExposure and differing embedded GainMaps (the reference frame's maps are used). Warnings collected before a failure are printed with the error.

## Program structure

`rawfuse_pipeline` is a static library with a thin command-line front end in [`src/main.cpp`](../src/main.cpp).

| Module | Job |
|---|---|
| [`options`](../src/options.cpp) | command-line parsing and validation |
| [`metadata`](../src/metadata.cpp) | TIFF/DNG tag walker and opcode parsing |
| [`raw_frame`](../src/raw_frame.cpp) | LibRaw reading: mosaic, geometry, levels, CFA, exposure |
| [`saturation`](../src/saturation.cpp) | where the sensor clips, when below the stated white level |
| [`dark_model`](../src/dark_model.cpp) | dark-model CSV, fitting, per-site dark signal and extra variance |
| [`bracket`](../src/bracket.cpp) | measured exposure ratios, shutter variation and noise model |
| [`response`](../src/response.cpp) | sensor response measurement and reuse of fitted curves |
| [`merge`](../src/merge.cpp) | exposure merge, motion handling and the full-colour merge |
| [`align`](../src/align.cpp) | motion estimation between frames; `raw_frame` reads frames through it |
| [`nd`](../src/nd.cpp) | attenuation calibration and scene drift |
| [`groups`](../src/groups.cpp) | manifest, group masks and composition |
| [`chromatic`](../src/chromatic.cpp) | colour fringes of the lens: measurement and correction |
| [`finish`](../src/finish.cpp) | flat field, highlights, repair and demosaic, on mosaic or full-colour sites |
| [`colour`](../src/colour.cpp) | white balance and matrix through rawtoaces |
| [`writer`](../src/writer.cpp) | EXR output, orientation, mask and flat-field image input |
| [`explain`](../src/explain.cpp) | text and JSON of `--explain` |
| [`pipeline`](../src/pipeline.cpp) | orchestration, JSON report, staging and publication of files |
| `mac/` | the Mac app; it runs the program and is not part of the library |

## Known limits

- Variance covers the sensor noise model and interpolation weights. It excludes uncertainty in measured exposures, attenuation, colour transforms and flat-field fits. Repaired sites share donors, so their covariance is not fully modelled. The steep-edge estimate is nonlinear: its variance is the linear kernel's, rescaled to the estimate, not propagated through the sites beyond that kernel. Lower bounds count as values in the edge window, as they do in the linear kernels, and their flag reaches the output. Interpret lower bounds and repairs through the flags.
- Measured exposure ratios include any change of the light between neighbouring frames. A steady change during a bracket is absorbed into the exposures; a large one is rejected by the 0.25 EV limit.
- The sensor's response is measured only from a bracket that shows it clearly, and a power law common to all colours stays unknown. A single frame is taken as linear unless `--response` gives a report.
- A measured noise model assumes a mostly static bracket at one ISO; at least a tenth of the shot-noise tiles must be free of motion and texture.
- One flat field, the reference frame's, is applied to every frame (relative to the pixel read when frames are interpolated, then to the merged result). Captures whose physical vignetting changes between frames need a deliberate per-frame calibration, not an average of maps.
- Colour fringes are corrected only where a smooth curve about the centre of the image, or of each half for two lenses, describes them. Red and blue sites of a corrected image are interpolated; `--write-cfa` writes them as measured.
- `blocks_flagged` are diagnostic and do not change the composition.
- Offset matching assumes earlier groups see the same scene; it only corrects smooth additive differences and reaches into a replaced area from its border. Its own error is not part of the variance.
- Automatic attenuation needs enough overlap between the reference and attenuated exposures. Without it, supply a measured `ev`.
- Without `--align apply`, motion between frames is not compensated. With it and the default demosaic, moved frames are interpolated per colour plane, which softens detail where they dominate; `--demosaic splat` avoids the second interpolation but has no steep-edge estimate. Groups whose motion cannot be measured (sparse ND frames) are read unshifted, and there is no deghosting between independent sweeps.
- The CLI is the supported interface. `rawfuse_pipeline` is a build target, but there is no installed, versioned C++ package or stable ABI. Its low-level stages assume validated input, and `run()` sets process-wide OpenEXR/OIIO thread limits (restored on return).
- All groups are decoded before merging. Memory grows with total frame count and image size. The full-colour merge stores three sites per output pixel.
- The tests use synthetic Bayer DNGs. CI builds and tests on macOS and Linux; Windows is untested, and native raw formats such as CR3 are only checked by hand.
- One 3 × 3 matrix cannot reproduce every colour, because camera sensitivities are not a linear combination of the eye's. Saturated colours and narrow-band lights (LEDs, lasers, sodium lamps) have the largest errors. The whole image shares one illuminant.
