# Glossary

:::{glossary}
ACES AP0
  A linear colour space of the [Academy Color Encoding System](https://en.wikipedia.org/wiki/Academy_Color_Encoding_System) that covers all visible colours, also called ACES2065-1. rawfuse writes it by default.

Blooming
  Charge that spills over from a full sensor pixel to its neighbours. See `--clip-dilate`.

Bracket
  A set of photos of the same view, taken one after another with different exposure times. The command line calls it a *group*.

Chromatic aberration
  An error of the lens. *Lateral* [chromatic aberration](https://en.wikipedia.org/wiki/Chromatic_aberration), the kind that rawfuse corrects, images red, green and blue at slightly different sizes, so that edges get coloured fringes.

Clipped
  Too bright to be recorded: the sensor pixel was full. The true value is at least as high as the recorded one, but unknown.

Demosaicing
  Calculating, from the neighbouring pixels, the two colours that each sensor pixel did not measure.

EV, stop
  A factor of two in the amount of light. *n* stops are a factor of 2ⁿ, so ten stops are a factor of 1,024.

EXR
  OpenEXR, a file format for images with values far above white.

Flags
  Marks that rawfuse stores for each pixel, for example that it was clipped, affected by movement or filled in from its neighbours.

Frame
  One raw photo. The command line uses this word.

Geometric mean
  The *n*-th root of the product of *n* values. For exposures in equal steps, it is the middle one. The value 1 refers to it by default.

Glare
  Light that is scattered or reflected inside the lens, for example as a veil over the whole picture when the sun is in it. Also called [lens flare](https://en.wikipedia.org/wiki/Lens_flare).

Ghost
  A second, faint image of something that moved between the photos. Avoiding such ghosts is called *deghosting*. In a photo with the sun, *ghost* can also mean a coloured spot of lens flare.

HDRI
  An image with the full range of light of a place, often a panorama that lights a 3D scene.

Linear
  Values proportional to light: twice the value is twice the light.

Lower bound
  The lowest value that a clipped pixel can really have. The program reports pixels that were clipped in every photo as *clipped lower bounds*.

Mask
  A black and white image that says where a bracket is used.

Mosaic
  The sensor's raw picture, in which each pixel has only one colour.

ND filter
  A [neutral density filter](https://en.wikipedia.org/wiki/Neutral-density_filter): a dark filter that reduces all colours by nearly the same factor. An ND1000 filter lets 1/1000 of the light through, which is ten stops.

Project
  The app's file with photos, masks, settings and the report of one stack.

Reference frame
  The photo with which the others are compared to find movement, and to which they are aligned. By default the photo with the most usable pixels.

Site
  One pixel of the sensor, which measures one colour. The messages use this word to distinguish it from a pixel of the finished image, which has three.

Stack
  All brackets of one view and the image fused from them. In the app, each window holds one stack.

Vignetting
  The darkening of a picture towards its edges, caused by the lens. A *flat field* contains the factors that correct it. See `--vignette`.

White balance
  Scaling the colours so that something white under the light of the scene comes out neutral.

ΔE00
  A measure of how different two colours look, also written dE00. The formula is [CIEDE2000](https://en.wikipedia.org/wiki/Color_difference). A difference of about 1 is barely visible.
:::
