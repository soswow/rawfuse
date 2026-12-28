# Fuse

The Fuse panel makes the image. From top to bottom: the photos, where the result goes, the settings, and the button.

## 1. Photos

![The list of photos](../img/p-photos.webp){.panel}

Drop photos or folders on the window or on this list. Each row shows a photo with its exposure time, and its aperture and ISO when the file has them.

- **Click a photo** to look at it. The dark ones show the brightest areas, the bright ones the shadows. All photos of a bracket are shown at one display exposure, so dark photos look dark. Looking never changes the fuse: it uses every photo in the list.
- **✕** takes a photo out of the list. The file stays on the disk.
- **Right-click** a photo for *View This Photo* and *Show in Finder*.

**View** shows the bracket's middle photo. It reads *Viewing* while one of the bracket's photos is open.

**Add More…** adds photos or a folder to this bracket. A photo that is already there is not added twice.

**Clear** empties the list.

(app-camera)=
### Camera

| Choice | What it does |
|---|---|
| On a tripod | Every pixel is expected to see the same spot in every photo. The best choice when nothing moved |
| Hand-held, align the photos | Measures how the camera moved and follows it while merging. See [Hand-held brackets](../guides/hand-held.md) |
| Only measure the movement | Fuses as from a tripod, and warns when a photo moved by more than half a pixel |

### When the list holds several brackets

![The offer to split the photos](../img/p-split.webp){.panel}

When the exposures start over, the photos look like more than one bracket, and the app offers two ways to go on:

- **Split into … Brackets** is for the *same view* taken again through a dark filter or with the sun covered. The brackets are fused into one image.
- **Open as … Tabs** is for *different views*, such as the directions of a panorama. Each gets its own tab and its own image.

**Add Another Bracket** adds an empty bracket with its own place to drop photos.

(app-brackets)=
## Several brackets

![The box of a filtered bracket](../img/p-bracket.webp){.panel}

With more than one bracket each has a box of its own. **The first one is the main bracket.** It supplies most of the image, and the others fill what it could not record. The one you are looking at has a blue frame.

**Name** (the text field)
: How the bracket is called in *Inspect*, in the masks' file names and in the messages. Two brackets cannot share a name.

**↑**
: Moves the bracket up. Moved to the top, it becomes the main one.

**Bin**
: Removes the bracket. Its photos stay on the disk.

**Thumbnails and … photos, from …**
: Click a thumbnail to see that photo. Open the line below for the full list with exposures.

The other fields appear on every bracket but the first:

(app-nd)=
**Dark filter (ND)**
: Turn it on if these photos were taken through a dark filter that the main bracket did not have. They are brightened to match.

**Measure its strength**
: On, the filter's strength is measured by comparing the photos with another bracket. Turn it off to type the strength.

**Strength in stops**
: Shown when it is not measured. One number for all colours, such as `9.8`, or three as `R,G,B`, because dark filters are rarely equally dark for all three.

**Compare with**
: The bracket the filter is measured against, when there is more than one without a filter. With the sun in view choose the one that also sees the sun, because then both have the same glare.

**Even out glare**
: Subtracts the smooth haze that this bracket has and the ones above it do not. A photo with the sun in it has such a veil over the whole picture, and without this the filled area would look like a bright patch. Leave it on; turn it off only to keep the values exactly as they were recorded.

### Masks of a bracket

![The Masks lines of a bracket](../img/p-masks.webp){.panel}

*Masks* lists what can be marked for this bracket. **Choose…** takes an image file (PNG, TIFF or EXR), **Edit** opens the mask over the image in [Masks](masks.md) and **Clear** stops using it; the file stays. The number in brackets counts the masks in use.

| Mask | Which brackets have it |
|---|---|
| Usable area | all |
| Area to replace | all but the first |
| Area for measuring the filter | those with a dark filter |
| Unfiltered area | those with a dark filter |

[What each mask does](masks.md#used-as) is explained with the Masks panel.

## 2. Save as

![Where the result and the project are saved](../img/p-saveas.webp){.panel}

**The image.** By default the result is saved in the folder of the first photo and named after the first and last one, such as `0A1A8675-8681.exr`. If that name is taken, a number is added, so a new fuse never replaces an earlier result by itself. **Change…** picks another name or folder.

**The project.** `….project.json` keeps the photos, masks, chart, settings and the finished image together. Every fuse saves it. **Save** (⌘S) saves it without fusing. The line below its name reads *Project, not saved yet*, *Project, edited* or *Project, saved*. More under [Windows, projects and files](projects.md).

When you fuse an open project again, the app asks before it replaces its image.

(app-settings)=
## Settings

The defaults suit most brackets.

![The settings](../img/p-settings.webp){.panel}

**Colours** ([`--space`](#opt-space))
: *ACES AP0* is the standard result. *Camera RGB* leaves out white balance and matrix, for calibration work.

**White** ([`--wb`](#opt-wb))
: What counts as white.

  | Choice | White is |
  |---|---|
  | As shot (median) | the middle of what the camera chose for the photos of the first bracket |
  | As shot (reference frame) | what the camera chose for the reference photo |
  | As shot (one frame) | what it chose for the photo whose number you type in *Frame number* |
  | Under a named light | a white object in the light you name in *Light*, such as `D55` or `3200K` |
  | My multipliers | whatever the three numbers in *R,G,B* make equal, such as `2.02,1,1.47`. *Colour check* fills them in |

  ![White set to My multipliers](../img/p-white.webp){.panel}

  For images that must match, such as the views of one panorama, use the same *My multipliers* or named light for all.

**Matrix** ([`--matrix`](#opt-matrix))
: How camera colours become ACES. *Best available* uses measured sensitivities of your camera model when the database has them, otherwise the file's own matrices. *From measured sensitivities*, *From the file* and *LibRaw's* ask for one kind.

**Brightness** ([`--normalize`](#opt-normalize))
: What the value 1 means in the file.

  | Choice | 1 is |
  |---|---|
  | Like a middle photo | white at the limit of a photo with the bracket's middle exposure |
  | cd/m² | one candela per square metre. Two fields appear: *Constant*, which *Colour check* can measure, and *f-number* for lenses that do not report one |
  | Rate per second | white at the limit of a one-second exposure at ISO 100 |

**Demosaic** ([`--demosaic`](#opt-demosaic))
: How the two missing colours of each pixel are found. *Bilinear* is plain and dependable. *Sharper (mhc)* shows finer detail and leaves fewer false colours in leaves. *Merge each colour (splat)* reads every colour at every pixel from all photos and is made for hand-held brackets.

**Remove the lens's colour fringes** ([`--ca`](#opt-ca))
: Takes away magenta and green edges that grow towards the border, and the purple glow around bright ones. It is measured in the image and left alone where no lens curve fits.

**Save flags and sources too** ([`--flags`](#opt-flags))
: Records where the image is clipped, moving or filled, which bracket each pixel came from and how many photos measured it. [Inspect](inspect.md) shows them. They take little space.

**Save noise too** ([`--variance`](#opt-variance))
: Records how uncertain each pixel is, for Inspect and for denoising. It can make the file several times larger and does not change the image.

**Other options**
: Any further [command-line options](../cli/options.md), written as on the command line, such as `--highlights neutral`.

## The same on the command line

![The command that the app runs](../img/p-command.webp){.panel}

The exact command for what the panel shows. Select and copy it to repeat the fuse in Terminal or in a script. With several brackets or a mask it uses [`--groups`](#opt-groups) with the project file, so save the project first.

(app-bar)=
## The Fuse button

**Fuse … Photos & Save** (⌘R) makes the image and saves it with the project. If it is grey, the line below it says what is missing.

![While fusing](../img/p-fusing.webp){.panel}

While it works, the latest message is shown and **Stop** (⌘.) ends it. Nothing is written when you stop. Fuses in several windows take turns, because one alone uses the whole processor; the others say *Waiting for another fuse to finish…*

![After a fuse](../img/p-saved.webp){.panel}

Afterwards the finished image opens. **Log** shows all messages with the warnings at the end. The folder button shows the file in the Finder. **View** brings the finished image back after you looked at a photo.

![The log](../img/p-log.webp){.panel}

If something in the panel changed since the image was made, the line says so:

![Changed since the last fuse](../img/p-changed.webp){.panel}

If you are painting a mask that the fuse uses and have not saved it, the app asks whether to *Save and Fuse*, *Fuse Without Them* (with the mask as it is in the file) or *Cancel*.
