# Finding out why a pixel looks odd

A dark speck in the sky, a coloured edge, a patch that is too bright: rawfuse can show how any pixel came about.

## 1. Look at its flags

Zoom in with *Inspect* open and click the pixel.

- **A flag is listed.** [The table of flags](../app/inspect.md#app-flags) says what it means. Tick it to see whether the whole odd area has it.
- **From** names the bracket. If the odd area ends where the bracket changes, it is a matter of [masks](../app/masks.md) or of the filter's strength.
- **Photos used** is low: the others were clipped, or something moved.

## 2. Explain it

Press **Explain This Pixel**, or on the command line use the row and column that *Inspect* shows:

```bash
rawfuse 0A1A86*.CR3 -o hedge.exr --force --explain 1500,2560
```

```{figure} ../img/explain.webp
:alt: The explanation in the app
```

The command line prints the same:

```text
Pixel row 1500, col 2560 (on the sensor row 2560, col 3995): a G site of the RGGB mosaic

1. Read each frame: x = (raw - black - dark) / (white - black) / response, rate L = x / exposure
   plain
     frame       raw     black     white  response  exposure s           x        rate   +/- noise   weight  state
        #1       749       512     16383    1.0007  0.00135501   0.0149228     11.0131       0.288    1.66%  usable
        #2       954       512     16383   0.99939  0.00259014   0.0278665     10.7587       0.204    3.23%  usable
        #3      1373       512     16383    1.0003  0.00505248   0.0542361     10.7346       0.145    6.36%  usable
        #4      2234       512     16383   0.99924   0.0100181    0.108583     10.8386       0.103    12.7%  usable
        #5      3968       512     16383    1.0006   0.0199577    0.217632     10.9046      0.0733    25.3%  usable
        #6      7404       512     16383    1.0115   0.0399063    0.429307     10.7579      0.0514    50.7%  usable
        #7     14551       512     16383    1.0325   0.0799993     0.85673     10.7092      0.0362        -  near white
     merged rate 10.8081 +/- 0.0367, flags none
```

**Read the table like this:**

- *raw* is the number in the file, *black* what the sensor reads without light, and *white* its maximum. Photo 7 is close to the maximum, so it is not used.
- *rate* is the light per second. **All photos should agree on it.** Here they lie between 10.7 and 11.0, within about two times their noise. A photo that is far off saw something else: a leaf, a cloud, a flicker.
- *weight* is the photo's share in the result. Longer exposures are more certain and count more.

The later steps follow the number on its way:

```text
4. Demosaic (bilinear): the other two colours come from the neighbours
         G 10.6688      R 3.58843      G 10.5286
         B 10.9955      G 10.8081      B 10.7675
         G 10.7995      R 3.64357      G 10.6194
   camera RGB   R 3.616  G 10.8081  B 10.8815

5. White balance (median)
   multipliers  R 2.07324  G 1  B 1.43262
   balanced     R 7.49685  G 10.8081  B 15.589

6. Matrix to ACES AP0 (spectral, illuminant d55)
   R = 0.8487 x 7.49685 - 0.03421 x 10.8081 + 0.1855 x 15.589 = 8.88459
   G = 0.04029 x 7.49685 + 1.207 x 10.8081 - 0.2469 x 15.589 = 9.49446
   B = 0.05626 x 7.49685 - 0.4098 x 10.8081 + 1.354 x 15.589 = 17.093

7. Output scale x 0.00994413 (--normalize geomean)
   ACES AP0     R 0.0883495  G 0.0944141  B 0.169975
```

A pixel measures only one colour. If the odd colour is one of the other two, explain the neighbours that supplied it.

## What the answer usually is

| You see | Reason | What helps |
|---|---|---|
| One photo's rate differs, the others agree | Something moved | It should be flagged and left out. If not, lower [`--deghost-ev`](#opt-deghost-ev) |
| Rates rise or fall steadily from short to long | The light changed during the bracket, or stray light | [`--exposures exif`](#opt-exposures) for a steady change of light |
| All photos are clipped | Nothing was short enough | [A dark filter](sun-nd.md) |
| Two brackets differ by a constant factor | The filter's strength is wrong | Mark [the filter's area](sun-blocked.md#the-filters-area) |
| Two brackets differ by a constant amount | Glare | *Even out glare* on |
| Colours of the neighbours differ wildly | A steep edge, or a colour fringe | [Leaves against the sky](foliage.md) |
| One pixel far off in every photo | A faulty pixel | [`--bad-pixels`](#opt-bad-pixels) |
