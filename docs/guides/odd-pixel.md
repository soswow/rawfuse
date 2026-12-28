# Finding out why a pixel looks odd

If you see a dark speck in the sky, a coloured edge or a patch that is too bright, rawfuse can show how it calculated the value of any pixel there.

## 1. Look at its flags

Zoom in with *Inspect* open and click the pixel.

- **A flag is listed.** [The table of flags](../app/inspect.md#app-flags) says what it means. Tick it to see whether the whole odd area has it.
- **From** names the bracket that supplied the pixel. If the odd area ends exactly where another bracket begins, the cause is a [mask](../app/masks.md) or the filter's strength.
- **Photos used** says how many photos contributed. If the number is lower than in the surroundings, the other photos were clipped there, or something moved.

## 2. Explain it

Press the **Explain This Pixel** button. On the command line, repeat the fuse with the same options, and add `--explain` with the row and column of the pixel, counted from 0 at the top left of the finished image. *Inspect* shows both numbers:

```bash
rawfuse *.CR3 -o explained.exr --explain 1500,2560
```

```{figure} ../img/explain.webp
:alt: The explanation in the app
```

The command line prints the same steps with more detail. This is the first of them, reading the photos:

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

- *raw* is the value in the raw file, *black* is what the sensor reads without light, and *white* is the highest value it can read.
- *x* is the reading as a share of that range, corrected for the response of the sensor. Photo 7 reaches more than 0.88 of the range before that correction, so it counts as *near white* and is not used ([`--high`](#opt-high)).
- *rate* is *x* divided by the exposure: the light per second. **All photos should agree on it.** Here the rates lie between 10.7 and 11.0, and differ by no more than about twice their noise. If the rate of one photo is far from the others, something was different in that photo: a leaf or cloud moved, or a light flickered.
- *+/- noise* is the standard deviation of the rate.
- *weight* is the share of the photo in the result. Longer exposures have less noise relative to their signal and get more weight.

Step 2 combines the brackets, and step 3 applies the flat field and corrects the colour fringes. The remaining steps turn the merged reading into the final colour:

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

The sensor pixel measured only green here (`a G site`). Red and blue come from its neighbours, which are printed in step 4. If the wrong colour is red or blue, use `--explain` on the neighbouring pixels.

## Common causes

| What you see | Cause | What helps |
|---|---|---|
| The rate of one photo differs, the others agree | Something moved | The photo should have the weight `-` and the pixel the flag `MOVING`. Use at least three photos for motion rejection, then try lowering [`--deghost-ev`](#opt-deghost-ev) |
| The rates rise or fall steadily from the shortest to the longest photo | The light changed only in this part of the picture during the bracket, for example under a moving cloud | Shoot the bracket faster. A change of the whole light is corrected with the exposures |
| All photos are clipped | Nothing was short enough | [A dark filter](sun-nd.md) |
| Two brackets differ by a constant factor | The filter's strength is wrong | Mark [the filter's area](sun-blocked.md#the-filters-area) |
| Two brackets differ by a constant amount | Glare | Turn on *Even out glare* ([`match`](../cli/groups.md#match)) |
| Neighbours of the same colour have very different values | A steep edge, or a colour fringe | See [Leaves against the sky](foliage.md) |
| The pixel differs strongly from its neighbours in every photo | A faulty pixel | List it with [`--bad-pixels`](#opt-bad-pixels) |
