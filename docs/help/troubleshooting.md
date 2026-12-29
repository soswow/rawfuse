# Troubleshooting

## The app

**A photo is displayed. How do I get back to the finished image?**
: Press the **View** button beside the name of the finished image, in the line above the **Fuse** button.

**I clicked single photos. Did that change the fuse?**
: No. Clicking a photo or *View* only changes what you look at. The fuse uses every photo in the list.

**The Fuse button is grey.**
: The line below it says what is missing, such as *“nd” has no photos* or *Two brackets have the same name*.

**The image is almost black, or all white.**
: Usually only the display exposure is wrong, not the file. Press the **Auto** button below the image. If detail is still missing, check for clipping in the shortest photo and for gaps in the masks.

**The disc that covers the sun is still in the picture, and everything else comes from the wrong bracket.**
: The mask is inverted. *Usable area* must be orange where the bracket is *usable*, not where the disc is. Open the mask, press the **Invert** button and then **Save**, and fuse again.

**There is a dark or bright ring around the masked area.**
: The soft edge of the mask touches the thing you want to hide. Where the mask is even slightly orange, the bracket still contributes. Make the masked area larger, or use a smaller feather. If the ring is bright, also check that *Even out glare* is on.

**I cannot choose “Area to replace” or “Area for measuring the filter”.**
: The first bracket has only *Usable area*, because nothing is above it. The two masks for filters need *Dark filter (ND)* turned on.

**What does the app save, and when?**
: Each fuse saves the image and the project. *Save* (⌘S) saves the project and the mask you are painting without fusing. See [Windows, projects and files](../app/projects.md).

**The colour check says that it needs Homebrew's Python.**
: Install Python and the two modules it uses with `brew install python numpy openimageio`.

**Explain This Pixel says that repeating the fuse gave another value.**
: The photos, a mask or the program changed since the image was made. Fuse again.

**The app does not start on another Mac.**
: An app that you built yourself uses the libraries of your Mac. Install the [downloaded app](../start/install.md#download-the-mac-app) on the other Mac.

**macOS says that Rawfuse cannot be opened or that Apple could not check it.**
: The app is not notarised by Apple. [Download the Mac app](../start/install.md#download-the-mac-app) explains how to allow it.

## The image

**The sun or a lamp is a flat patch without detail.**
: It is clipped even in the shortest photo. Add photos with shorter exposure times, or a bracket [through a dark filter](../guides/sun-nd.md).

**The sun is still clipped through the filter.**
: The filter is too weak for that shutter time. [The table of filters](../guides/shooting.md#which-filter) shows what is needed.

**Colours look pale or wrong in another program.**
: The program takes the file for sRGB. Set its colour space to ACES2065-1 (AP0), linear.

**The image is darker than the same photo from rawtoaces.**
: rawtoaces multiplies its values by a headroom factor of 6 by default, so those of rawfuse are 2.6 stops lower. Only the scale differs. `rawtoaces --headroom 1` gives the same scale as rawfuse.

**Edges are doubled or have coloured rims.**
: If this affects all edges, the camera moved: set *Camera* to [*Hand-held*](../guides/hand-held.md). With only two exposures, moving objects can appear twice. Use at least three for motion rejection. If only moving things such as leaves or people are affected, try lowering [`--deghost-ev`](#opt-deghost-ev), for example to 0.5. If only edges near the border of the picture have coloured rims, see [colour fringes](../guides/foliage.md#colour-fringes).

**A smooth sky shows faint steps.**
: Look for `exposure steps measured` in the log. For steps that were not measured, rawfuse uses the exposure times recorded by the camera, which are rounded. Next time, shoot in steps of one stop, so that two consecutive photos have more usable pixels in common.

**The preview in the Finder is black.**
: The Finder of some macOS versions shows 32-bit EXR files black. The file is fine. rawfuse writes 16-bit files whenever the values fit, and those have a preview.

**The file is very large.**
: *Save noise too* (`--variance`) can make it several times larger; turn it off if you do not need the noise. If the image has values above 65,504, for example the sun in cd/m², it is written with 32-bit floats and is about three times larger.

## Errors

The program stops without writing anything, and the last line says why. The app shows it above the Fuse button.

**`insufficient overlap with the calibration reference`**
: The filter's strength could not be measured, because fewer than 2,000 pixels of one colour were recorded well both with and without the filter. The rest of the message says how many stops the two brackets are apart. Choose the bracket in which the sun is visible under *Compare with*, check that the masks do not exclude too much, or [type the strength](../guides/sun-nd.md#typed-strength).

**`scene drift of … EV exceeds 0.20 EV in the unfiltered area`**
: The light changed between the brackets, for example because a cloud came. Shoot again, or go on with [`--allow-scene-drift`](#opt-allow-scene-drift) if you accept the difference.

**`output already exists`**
: There is already a file with this name. Choose another name, or add `--force` to replace it. The app asks before it replaces a file.

**`luminance needs an aperture`**
: You asked for cd/m², but the photos do not record the aperture, as with a manual lens. Add it with [`--f-number`](#opt-f-number), or fill in *f-number* under *Brightness* in the app.

**`expected a 2 × 2 Bayer mosaic`**
: The camera has another kind of sensor, such as X-Trans or Foveon, or the file holds a picture that was already developed. Some cameras write such files in their reduced raw sizes; choose full-size raw.

**Frames of different size, pattern or camera**
: All photos of one fuse must come from the same camera and format.

**`unknown key`**
: A typing mistake in the brackets file. [Its keys](../cli/groups.md) are few.

**`calibration_reference must name an unattenuated group`**
: The bracket to compare with must exist and must not have a filter itself.

## Warnings

The image was written, but you should check something. This table explains the most common warnings.

| Warning | What it means |
|---|---|
| `no f-number; assuming the reference aperture` | The photo does not record its aperture, usually because of a manual lens. This is harmless if you did not change the aperture during the shoot. For output in cd/m², add [`--f-number`](#opt-f-number) |
| `… exposure steps could not be measured; using EXIF ratios for them` | Some consecutive photos have too few usable pixels in common. For them, the exposure times recorded by the camera are used |
| `most sites of … and … disagree about their exposure ratio` | Most pixels changed between these two photos, for example because something large moved, a light flickered or something covered the lens. Their exposure ratio is not measured |
| `… calibration blocks differ from the group's ev by more than 0.25 EV` | Some areas do not agree on the filter's strength. A few are normal with clouds. If most do, [mark the filter's area](../guides/sun-blocked.md#the-filters-area) |
| `measured attenuation differs from the supplied ev by more than 0.2 EV` | The strength you typed does not fit the photos |
| `using a generic profile` | The noise could not be measured, for example because there is only one photo. rawfuse uses typical values instead. The image is still correct, but the weights of the photos and the noise channels are less accurate |
| `shifted by more than 0.5 px` | The camera moved. Consider [`--align apply`](#opt-align) |
| `BaselineExposure is recorded without applying it` | The DNG file contains a brightness correction that is meant for raw converters. rawfuse does not apply it, because it would change the scale of the values. Harmless |
| `AsShotNeutral varies across the first group's frames` | The camera changed its white balance during the bracket. The median is used; set one yourself for images that must match |
| `luminance uses the nominal constant 1.2` | cd/m² may be half a stop or more off until you [measure the constant](../guides/luminance.md) |
