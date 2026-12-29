# Fuse

In the Fuse panel you prepare and start a fuse. From top to bottom it contains the photos, the name and folder of the result, the settings, and the **Fuse** button.

## 1. Photos

![The list of photos](../img/p-photos.webp){.panel}

Drop photos or folders on the window or on this list. Each row shows a photo with its exposure time, and its aperture and ISO when the file has them.

- **Click a photo** to display it. Short exposures show detail in the brightest areas, long ones in the shadows. All photos of a bracket are displayed at the same display exposure, so a short exposure looks dark. Displaying a photo does not select it for the fuse: every photo in the list is always used. While nothing is being fused, the app prepares the other photos of the bracket in the background, so that a click shows them quickly. This takes up to 3 GB of temporary disk space per window, less when the disk is nearly full.
- **✕** takes a photo out of the list. The file stays on the disk.
- **Right-click** a photo for *View This Photo* and *Show in Finder*.

The **View** button displays the photo with the bracket's middle exposure. The button is labelled *Viewing* while any photo of the bracket is displayed.

The **Add More…** button adds photos or a folder to this bracket. Photos that are already in the list are skipped.

The **Clear** button removes all photos from the list. The files stay on the disk.

(app-camera)=
### Camera

| Choice | What it does |
|---|---|
| On a tripod | Merges the photos without aligning them. The best choice when the camera did not move, because no pixel has to be interpolated |
| Hand-held, align the photos | Measures how the photos are shifted and rotated against each other, and aligns them while merging. See [Hand-held brackets](../guides/hand-held.md) |
| Only measure the movement | Merges without aligning, but warns when a photo is shifted by more than half a pixel |

### When the list holds several brackets

![The offer to split the photos](../img/p-split.webp){.panel}

If the series of exposure times repeats, for example from 1/800 to 1/13 s and then again from 1/800 s, the photos are probably several brackets. The app then offers two buttons:

- **Split into … Brackets** is for the *same view* taken again through a dark filter or with the sun covered. The brackets are fused into one image.
- **Open as … Tabs** is for *different views*, such as the directions of a panorama. Each gets its own tab and its own image.

**Add Another Bracket** adds an empty bracket with its own place to drop photos.

(app-brackets)=
## Several brackets

![The box of a filtered bracket](../img/p-bracket.webp){.panel}

If there is more than one bracket, each has its own box. **The first one is the main bracket.** It supplies every pixel that it recorded properly, and the others fill the rest. The box of the bracket whose photo is displayed has a blue frame.

**Name** (the text field)
: The name of the bracket in *Inspect*, in the messages and in the file names of its masks. Each bracket needs a different name.

**↑**
: Moves the bracket up. Moved to the top, it becomes the main one. If that bracket has **Dark filter** turned on, put an unfiltered bracket first before saving or fusing.

**Bin**
: Removes the bracket. Its photos stay on the disk.

**Thumbnails and … photos, from …**
: Click a thumbnail to see that photo. Open the line below for the full list with exposures.

The other fields appear on every bracket but the first:

(app-nd)=
**Dark filter (ND)**
: Turn it on if these photos were taken through a [neutral density filter](https://en.wikipedia.org/wiki/Neutral-density_filter) that the main bracket did not have. Their values are multiplied by the factor that the filter took away, so that they match the other brackets.

**Measure its strength**
: When this is on, which is the default, rawfuse measures the strength of the filter by comparing these photos with another bracket. Turn it off to type the strength yourself.

**Strength in stops**
: For a manual strength, enter a number from 0 to 64, such as `9.8`, or three as `R,G,B`, because dark filters are rarely equally dark for all three colours. Complete the field before saving or fusing.

**Compare with**
: The bracket without a filter that this one is compared with to measure the filter. It is shown when there is more than one to choose from. By default it is the nearest one above. If the sun is in the picture, choose a bracket in which the sun is visible too, because both then contain the same proportion of glare.

**Even out glare**
: Photos with the sun in the picture have a smooth veil of [glare](https://en.wikipedia.org/wiki/Lens_flare) that a bracket with the sun covered does not have. If such photos fill an area, that area looks like a bright patch. This setting measures the difference around the area and subtracts it. It is on by default. Turn it off only if you want the values exactly as they were recorded.

### Masks of a bracket

![The Masks lines of a bracket](../img/p-masks.webp){.panel}

*Masks* lists what can be marked for this bracket. **Choose…** takes an image file (PNG, TIFF or EXR), **Edit** opens the mask over the image in [Masks](masks.md) and **Clear** stops using it; the file stays. The number in parentheses, as in *Masks (1)*, is the number of masks in use.

| Mask | Which brackets have it |
|---|---|
| Usable area | all |
| Area to replace | all but the first |
| Area for measuring the filter | those with a dark filter |
| Unfiltered area | those with a dark filter |

[What each mask does](masks.md#used-as) is explained with the Masks panel.

## 2. Save as

![Where the result and the project are saved](../img/p-saveas.webp){.panel}

**The image.** By default the result is saved in the folder of the first photo and named after the first and last photo, such as `0A1A8675-8681.exr`. If a file with that name exists, a number is added, as in `0A1A8675-8681-2.exr`, so that a new fuse does not replace an earlier result. The **Change…** button selects another name or folder.

**The project.** `….project.json` keeps the photos, masks, chart, settings and the finished image together. Every fuse saves the project. The **Save** button (⌘S) saves it without fusing. The line below its name shows its state: *Project, not saved yet*, *Project, edited* or *Project, saved*. More under [Windows, projects and files](projects.md).

When you fuse an open project again, the app asks before it replaces its image.

(app-settings)=
## Settings

The defaults suit most brackets. Click the heading *Settings* to show or hide them.

![The settings](../img/p-settings.webp){.panel}

**Colours** ([`--space`](#opt-space))
: The colour space of the result. *ACES AP0* is a standard linear colour space that other programs can read. *Camera RGB* writes the camera's own colours without white balance and matrix, for calibration work.

**White** ([`--wb`](#opt-wb))
: The [white balance](https://en.wikipedia.org/wiki/Color_balance): which colour comes out as a neutral white.

  | Choice | The white balance is |
  |---|---|
  | As shot (median) | the median of the white balances that the camera recorded in the photos of the first bracket |
  | As shot (reference frame) | the one that the camera recorded in the [reference photo](#opt-reference) |
  | As shot (one frame) | the one recorded in the photo whose number you type in *Frame number* |
  | Under a named light | calculated for the light you type in *Light*: daylight such as `D55`, or a [colour temperature](https://en.wikipedia.org/wiki/Color_temperature) such as `3200K` |
  | My multipliers | the three factors for red, green and blue that you type in *R,G,B*, such as `2.02,1,1.47`. *Colour check* can measure them |

  ![White set to My multipliers](../img/p-white.webp){.panel}

  For images that must match, such as the views of one panorama, use the same *My multipliers* or named light for all.

**Matrix** ([`--matrix`](#opt-matrix))
: The 3 × 3 matrix that converts the camera's colours to ACES. *Best available* computes it from the measured [spectral sensitivities](https://en.wikipedia.org/wiki/Spectral_sensitivity) of your camera model if [the database](../start/install.md#camera-data) contains them, and otherwise uses the matrices in the raw file. *From measured sensitivities*, *From the file* and *LibRaw's* always use that one source.

**Brightness** ([`--normalize`](#opt-normalize))
: What the value 1 stands for in the file. The choices differ only by a factor.

  | Choice | The value 1 stands for |
  |---|---|
  | Like a middle photo | a white object that just reaches the clipping level at the first bracket's middle exposure (the [geometric mean](https://en.wikipedia.org/wiki/Geometric_mean) of its exposures) |
  | cd/m² | a [luminance](../guides/luminance.md) of one candela per square metre. Two more fields appear: *Constant*, which *Colour check* can measure, and *f-number*, for lenses that do not report their aperture |
  | Rate per second | a white object that just reaches the clipping level in one second at ISO 100 and the first bracket's aperture |
  | My number | a white object that reflects all the light it gets. *Colour check* measures the number on a [colour chart](../guides/colour-chart.md#use-the-brightness), and you can copy it into every tab with the same light |

**Demosaic** ([`--demosaic`](#opt-demosaic))
: How the two missing colours of each pixel are calculated ([demosaicing](https://en.wikipedia.org/wiki/Demosaicing)). *Bilinear* averages the nearest neighbours of each colour. It is slightly softer, but reliable. *Sharper (mhc)* shows finer detail and leaves fewer false colours in foliage. *Merge each colour (splat)* measures all three colours at every pixel from all photos together, and is made for hand-held brackets.

**Remove the lens's colour fringes** ([`--ca`](#opt-ca))
: Corrects the lens's [chromatic aberration](https://en.wikipedia.org/wiki/Chromatic_aberration): magenta and green edges that get wider towards the border of the picture, and the purple halo around bright edges. rawfuse measures it in the image. If the measurement does not fit the behaviour of a lens, nothing is corrected.

**Save flags and sources too** ([`--flags`](#opt-flags))
: Records where the image is clipped, moving or filled, which bracket each pixel came from and how many photos measured it. [Inspect](inspect.md) shows them. They take little space.

**Save noise too** ([`--variance`](#opt-variance))
: Records the noise [variance](https://en.wikipedia.org/wiki/Variance) of each pixel and colour. *Inspect* shows the noise, and denoising programs can use it. It can make the file several times larger and does not change the image.

**Other options**
: Enter additional [processing options](../cli/options.md), such as `--highlights neutral`. Quote paths containing spaces. Relative paths start in the output folder. The app manages the input brackets, output files and replacement prompts. Use Terminal for `--groups`, `-o`, `--output`, `--report`, `--write-cfa` or `--force`.

## The same on the command line

![The command that the app runs](../img/p-command.webp){.panel}

Click this heading to see the equivalent command for the current settings. In Terminal, change the output name so that the existing image is not replaced. The command line writes its report to a separate JSON file. If there are several brackets or a mask, the command reads them from the project file with [`--groups`](#opt-groups), so save the project before you run it.

(app-bar)=
## The Fuse button

The **Fuse … Photos & Save** button (⌘R) makes the image and saves it together with the project. If the button is grey, the line below it says what is missing.

![While fusing](../img/p-fusing.webp){.panel}

During the fuse, the line above the button shows the latest message. The **Stop** button (⌘.) requests cancellation. The project is already saved. The program checks for cancellation between stages and once more before putting the finished files in place. After that point the fuse can still finish. A fuse uses all processor cores, so only one runs at a time. Other windows show *Waiting for another fuse to finish…* until it is their turn.

![After a fuse](../img/p-saved.webp){.panel}

When the fuse is done, the finished image opens. The **Log** button shows all messages, with the warnings at the end. The folder button shows the file in the Finder. The **View** button returns to the finished image after you have looked at a photo.

![The log](../img/p-log.webp){.panel}

If something in the panel changed since the image was made, the line says so:

![Changed since the last fuse](../img/p-changed.webp){.panel}

If a mask that the fuse uses has unsaved changes, the app asks what to do. *Save and Fuse* saves the changes first. *Fuse Without Them* uses the mask as it was last saved. *Cancel* does nothing.
