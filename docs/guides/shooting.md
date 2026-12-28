# Shooting for rawfuse

## Camera settings

| Setting | Choose | Why |
|---|---|---|
| File format | raw, full size | rawfuse needs the sensor's own readings. JPEG, HEIF and reduced raw sizes do not have them |
| Exposure | manual; change only the shutter time | Another aperture changes the [depth of field](https://en.wikipedia.org/wiki/Depth_of_field) and the [vignetting](https://en.wikipedia.org/wiki/Vignetting), so the photos no longer match |
| ISO | The camera's lowest standard ISO, usually 100, and the same for all photos. Avoid the extended "Low" settings | The sensor can record the brightest light before it clips |
| Focus | manual | Refocusing changes the magnification slightly ([focus breathing](https://en.wikipedia.org/wiki/Breathing_(lens))), so the photos no longer line up |
| Shutter | mechanical | With an electronic first curtain, one edge of the picture gets more light than the other at short exposure times. A fully electronic shutter distorts moving objects. rawfuse measures and corrects the uneven exposure, but it is better to avoid it |
| Stabilisation | off on a tripod | It can shift the picture between photos |
| White balance | a fixed preset, not automatic | Every photo then records the same white balance. You can still change it when you fuse |
| Long-exposure noise reduction | off | After each long exposure the camera takes a second, dark one of the same length. The bracket takes longer, and the light may change meanwhile |

Use a tripod and a remote release or the self-timer. A bracket is best shot quickly, because clouds, leaves and the light move.

## How many photos

Steps of **one stop** work well, and two stops are the most you should use. rawfuse measures the real exposure ratio of each two consecutive photos. For that it needs areas that are neither clipped nor too noisy in both of them, and there are fewer such areas the larger the step is.

- **The shortest** photo should have no clipped area except the sun and lamps.
- **The longest** should show the darkest parts you care about well above the noise. Its bright parts may be clipped.

Seven photos in steps of one stop cover most outdoor scenes, apart from the sun itself. Most examples in this documentation use such brackets.

```{figure} ../img/single-fused.webp
:alt: Three photos of a bracket and the result

The longest exposure (1/13 s), the middle one (1/100 s) and the shortest one (1/800 s) of a seven-photo bracket, and the fused image.
```

(which-filter)=
## Which filter for the sun

The midday sun is about 1.6 billion cd/m², more than 15 stops brighter than a white wall in its light. At ISO 100, a sensor with the nominal sensitivity clips at a luminance of about 1.2 · N² / t cd/m², where N is the f-number and t the exposure time in seconds ([ISO 12232](https://en.wikipedia.org/wiki/Film_speed)). These filter strengths therefore bring the sun down to just that limit:

| Shortest time | f/4 | f/8 | f/11 | f/16 |
|---|---|---|---|---|
| 1/800 s | 16.7 stops | 14.7 | 13.7 | 12.7 |
| 1/4000 s | 14.3 | 12.3 | 11.4 | 10.3 |
| 1/8000 s | 13.3 | 11.3 | 10.4 | 9.3 |

Real cameras and lenses can differ from this by up to a stop, so choose a filter at least one stop stronger than the table says. In short:

- An **ND1000** filter (10 stops) is enough for a sun near the horizon, or for a small aperture at 1/8000 s. At 1/800 s the midday sun still clips through it.
- **A filter of 13 to 14 stops** suits the midday sun at f/8 with 1/4000 s, or at f/16 with 1/800 s. At f/4 it needs 1/8000 s, and even that is close to the limit.
- **Use a filter with one fixed strength.** A variable ND filter consists of two polarisers. It darkens the picture unevenly, especially with a wide lens, so no single number describes it.

```{warning}
Never look at the sun through an optical viewfinder, not even with a photographic ND filter on the lens: it does not protect your eyes. Use the camera's screen.
```

## The filtered bracket

- Do not change the tripod position, the focus or the aperture. Only the filter and the shutter times may change.
- **Extend it with longer exposures.** To measure the filter, rawfuse needs bright parts of the scene that both brackets recorded. The longest photo through the filter should come within about four stops of the shortest one without. Example: the shortest photo without the filter is 1/800 s. Through a 10-stop filter, the same brightness takes ten stops longer, 1.3 s. Four stops less than that is about 1/13 s, so the longest photo through the filter should be at least 1/13 s. Longer is better.
- A filter held in front of a wide lens covers only part of the view. That is fine if it covers the sun: [mark that part](sun-blocked.md#the-filters-area) as usable.

## Covering the sun

When the sun is in the frame, its light scatters in the lens. This adds a veil of [glare](https://en.wikipedia.org/wiki/Lens_flare) over the whole picture, a star around the sun ([diffraction spikes](https://en.wikipedia.org/wiki/Diffraction_spike)) and coloured spots (ghosts). For an HDRI in full sun, take one bracket with the sun covered:

- Hold a small dark disc on a thin stick between the sun and the lens, or use your hand at arm's length. The shadow must cover the whole front element of the lens.
- **Better still, take two such brackets, with the stick coming from a different side in each.** Each bracket then shows what the stick hides in the other.
- Keep the disc still during the bracket. If you cannot, use a slightly larger disc, so that it covers the sun in every photo.

[The full sun, blocked and filtered](sun-blocked.md) shows how to fuse such a set.

## A colour chart

If accurate colour matters, also shoot a bracket of a [colour chart](https://en.wikipedia.org/wiki/ColorChecker) in the same light. Hold the chart where it does not reflect the sky or the sun towards the camera. [Colour that matches a chart](colour-chart.md) has the details.
