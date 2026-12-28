# Shooting for rawfuse

## Camera settings

| Setting | Choose | Why |
|---|---|---|
| File format | raw, full size | rawfuse needs the sensor's own readings. JPEG, HEIF and reduced raw sizes do not have them |
| Exposure | manual; change only the shutter time | Another aperture changes the blur and the darkening at the edges |
| ISO | 100, or the lowest real one, the same for all | It leaves the most room for bright light |
| Focus | manual | The size of the picture changes with the focus |
| Shutter | mechanical | An electronic first curtain exposes one edge longer in fast photos, and a fully electronic shutter distorts moving things. rawfuse corrects unevenness, but it is better not to have any |
| Stabilisation | off on a tripod | It can shift the picture between photos |
| White balance | a fixed one | The camera's choice is then the same in every photo. It can still be changed later |
| Long-exposure noise reduction | off | It doubles the time and the light changes meanwhile |

Use a tripod and a remote release or the self-timer. A bracket is best shot quickly, because clouds, leaves and the light move.

## How many photos

Steps of **one stop** work well, and two stops are the most you should use. rawfuse compares neighbouring photos to find their real exposures, and needs parts of the picture that both recorded well.

- **The shortest** photo should have no clipped area except the sun and lamps.
- **The longest** should show the darkest parts you care about well above the noise. Its bright parts may be completely white.

Seven photos in steps of one stop cover most scenes outside, apart from the sun itself. Most examples here are such brackets.

```{figure} ../img/single-fused.webp
:alt: Three photos of a bracket and the result

The first, middle and last photo of a seven-photo bracket, and the result.
```

(which-filter)=
## Which filter for the sun

The midday sun is about 1.6 billion cd/m², more than 15 stops brighter than a white wall in its light. By the nominal rating of ISO 100, these are the filter strengths that keep it just below clipping:

| Shortest time | f/4 | f/8 | f/11 | f/16 |
|---|---|---|---|---|
| 1/800 s | 16.7 stops | 14.7 | 13.7 | 12.7 |
| 1/4000 s | 14.3 | 12.3 | 11.4 | 10.3 |
| 1/8000 s | 13.3 | 11.3 | 10.4 | 9.3 |

Real cameras and lenses differ by up to a stop, so leave some room. In short:

- An **ND1000** filter (10 stops) is enough for a sun near the horizon, or for a small aperture at 1/8000 s. At 1/800 s the midday sun still clips through it.
- **13 to 14 stops** suit the midday sun, with a shortest time of 1/4000 s or less at wide apertures.
- **Use a filter with one fixed strength.** A variable one darkens unevenly over the picture, so no single number describes it.

```{warning}
Never look at the sun through an optical viewfinder or through a filter made for photography. Use the camera's screen.
```

## The filtered bracket

- Do not touch the tripod, the focus or the aperture. Only the filter and the shutter times change.
- **Extend it with longer exposures.** To measure the filter, rawfuse needs bright parts of the scene that both brackets recorded. The longest photo through the filter should come within about four stops of the shortest one without. With a 10-stop filter and a shortest open photo of 1/800 s, that means at least 1/13 s through the filter; longer is better.
- A filter held in front of a wide lens covers only part of the view. That is fine if it covers the sun: [mark that part](sun-blocked.md#the-filters-area) as usable.

## Covering the sun

The sun in the frame lays a veil of glare over the whole picture and draws stars and spots. For an HDRI in full sun, take one bracket with the sun covered:

- Use a small dark disc on a thin stick, or a hand far from the lens. Its shadow should fall on the whole front of the lens.
- **Better, take two such brackets with the disc held from different sides.** Then each shows what the other's stick hides.
- Keep the disc still during the bracket, or cover a little more than needed.

[The full sun, blocked and filtered](sun-blocked.md) puts such a set together.

## A colour chart

If colour matters, photograph a chart once in the same light, with the same settings. Hold it so that it does not mirror the sky or the sun. [Colour that matches a chart](colour-chart.md) has the details.
