# The ideas in five minutes

You can use rawfuse without this page, but the rest of the documentation uses these words.

## Why several photos

A camera records only part of the range of light in a real scene. Where there is too much light the sensor is full and every pixel reads the same maximum: it is **clipped**. Where there is too little, the picture drowns in noise.

```{figure} ../img/single-fused.webp
:alt: The same sunset at three exposures, and the fused image

Three photos of a seven-photo bracket, as dark and as bright as they were shot, and the fused image. The long exposure sees the rock but loses the sky. The short one sees the sky but the rock is dark and noisy. The fused image has both.
```

A **bracket** is a set of photos of the same view at different exposure times. The photo that measured a spot best counts most there: rawfuse weighs every reading by how certain it is.

## Linear light

The numbers in the result are proportional to light. A spot with the value 2 sent twice as much light to the camera as a spot with the value 1. Nothing has been brightened, curved or squeezed to look nice on a screen. That is what makes the file useful for lighting a scene or measuring, and it is why it can look flat, dark or too contrasty in a program that shows it without a display transform.

Differences are counted in **stops**, also written **EV**. One stop is twice as much light, two stops four times, ten stops about a thousand times.

## Merging the raw readings

Behind each pixel of the sensor sits a red, green or blue filter, so each pixel measures one colour only. This chequered image is the **mosaic**, and guessing the two missing colours of each pixel from its neighbours is the **demosaic**.

rawfuse works in this order:

1. Read the mosaic of every photo, without any developing.
2. Find the real exposure of each photo by comparing neighbouring ones, and the noise of the sensor.
3. Merge all readings of each sensor pixel, and leave out photos in which something moved.
4. Do this for each bracket, then put the brackets together.
5. Remove the lens's colour fringes, estimate clipped spots and fill faulty ones.
6. Demosaic once, then apply white balance and the colour matrix.
7. Write the OpenEXR file and a report.

The [algorithm reference](../ALGORITHM.md) has the full description with formulas.

## Colour: camera RGB, white balance, ACES

What a camera calls red, green and blue is its own affair. Two steps turn it into colours that other programs understand:

- **White balance** scales the three colours so that something white under the light of the scene comes out neutral.
- A **matrix** converts the camera's colours to a standard colour space. rawfuse writes **ACES AP0** (ACES2065-1), a wide linear space that film and 3D programs know. Tell your program that the file is *ACES2065-1* or *AP0*; as plain sRGB its colours look pale.

## Several brackets

A bright sun can be ten or more stops brighter than what the shortest exposure can hold. So shoot a second bracket through a dark filter (**ND**, neutral density), and rawfuse measures how dark it is and fills in what the first could not record. A third with the sun covered keeps its glare out of the rest of the image.

The first bracket supplies most of the image. Later ones fill what it could not record. **Masks**, black and white images painted over the view, say where a bracket is usable. [Sun and sky with a dark filter](../guides/sun-nd.md) shows the simple case, [The full sun, blocked and filtered](../guides/sun-blocked.md) the complete one.
