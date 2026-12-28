# Masks

A mask is a black and white image the size of the photo. It tells the fuse where a bracket can be trusted, or which area it should replace. In this panel you paint one over the picture. **Orange is selected.**

```{figure} ../img/mask-ellipse.webp
:alt: Drawing an ellipse over the disc that covers the sun

Drawing an ellipse over the disc that covers the sun. The inner dashed line shows where the feather ends.
```

You need masks when something is in the way in one bracket, such as a hand or a disc in front of the sun, or when a filter covers only part of the view. A bracket without masks is usable everywhere.

## Mask

![The Masks panel](../img/p-mask.webp){.panel}

**Bracket**
: The bracket the mask belongs to. Only shown when there are several. Choosing one also opens the mask it already has.

(used-as)=
**Used as**
: What the mask tells the fuse. *(has a mask)* marks the uses that already have one.

  | Choice | Paint | Effect |
  |---|---|---|
  | Usable area | where the bracket is good | The bracket is used only inside the orange area. If you painted what is in the way, press *Invert* |
  | Area to replace | what this bracket should cover | Inside, this bracket replaces the ones above it. Elsewhere it only fills what they could not record |
  | Area for measuring the filter | where filter and scene are clean | The filter's strength is measured only here |
  | Unfiltered area | what the filter does not cover | Shows how much the light changed between the brackets |

  The first bracket has only *Usable area*, because nothing is above it. The last two need *Dark filter (ND)*.

**New Mask**
: Starts an empty mask.

**Load…**
: Opens a mask from a file. It must have the size of the image.

## Paint

**Brush, Lasso, Ellipse, Rectangle**
: Brush paints where you drag. Lasso selects what you draw around. Ellipse and Rectangle go from corner to corner.

**Effect**
: *Select* adds to the orange area and *Erase* takes away from it.

**Brush size**
: The brush's width in pixels of the image. ⌘ and the scroll wheel change it too.

**Feather**
: How softly the edge fades. For the brush it is the part of the brush that fades out, in percent; inside the dashed circle it paints fully. For the shapes it is a width in pixels, *inside* the outline you draw. ⇧ and the scroll wheel change it too.

**Invert**, **Select All**, **Clear**
: Swap selected and unselected, select everything, or select nothing.

⌘Z takes back the last step. Hold Space, or ⇧, and drag to move the image, even in the middle of a shape.

```{figure} ../img/mask-invert.webp
:alt: The mask after Invert

After *Invert*: the bracket is used everywhere but behind the disc and its stick.
```

### Soft edges

Where the orange is weaker, the bracket is mixed with the others: fully orange uses the bracket alone, half orange mixes it evenly. A soft edge hides the seam between brackets, and lets the rays around the sun fade out instead of ending at a line.

```{important}
Even the weakest orange counts as usable. Keep the whole soft edge clear of the thing you want to hide, not just its middle.
```

## File

**Selected**
: The share of the image that is orange.

**File**
: The mask's file, with *edited* after changes, or *Not saved yet*.

**Use in Fuse**
: Saves a new mask beside the result and gives it to the bracket. Its name says what it is, such as `0A1A8654-8674-blocked-valid-mask.png`.

**Save**
: Writes the changes back to the mask's own file. ⌘S does this and saves the project too. If the file is used in more than one place, the panel says so, because all of them change.

**Save As…** (⇧⌘S)
: Writes a copy under another name.

A mask is a PNG image, so you can also make or change one in another program. White is selected, black is not and grey is in between.
