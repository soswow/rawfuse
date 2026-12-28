# Glossary

:::{glossary}
ACES AP0
  A wide, linear colour space for film and 3D work, also called ACES2065-1. What rawfuse writes by default.

Bracket
  A set of photos of the same view at different exposure times. The command line calls it a *group*.

Chromatic aberration
  A lens images the colours at slightly different sizes, which gives edges coloured fringes.

Clipped
  So bright that the sensor was full. The true value is higher, but unknown.

Demosaic
  Finding the two colours that each sensor pixel did not measure from its neighbours.

EV, stop
  A step of twice or half as much light. Ten stops are about a thousand times.

EXR
  OpenEXR, a file format for images with values far above white.

Flags
  Marks on pixels that were clipped, moved, filled or otherwise special.

Frame
  One raw photo.

Glare
  Light scattered in the lens, for example a veil over the picture when the sun is in it.

Ghost
  A doubled image of something that moved between the photos.

HDRI
  An image with the full range of light of a place, often a panorama that lights a 3D scene.

Linear
  Values proportional to light: twice the value is twice the light.

Lower bound
  The least value that a clipped pixel can have.

Mask
  A black and white image that says where a bracket is used.

Mosaic
  The sensor's raw picture, in which each pixel has only one colour.

ND filter
  Neutral density: a dark filter that takes the same share of all colours, or nearly.

Project
  The app's file with photos, masks, settings and the report of one stack.

Reference frame
  The photo that decides where something moved, and to which others are aligned.

Site
  One pixel of the sensor, which measures one colour.

White balance
  Scaling the colours so that something white under the light of the scene comes out neutral.

ΔE00
  A measure of how different two colours look (CIEDE2000). About 1 is barely visible.
:::
