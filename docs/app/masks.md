# Masks

A mask is a black and white image the size of the photo. It tells rawfuse where a bracket is usable, or in which area it should replace the others. In this panel you paint a mask over the picture. **The selected area is orange.**

```{figure} ../img/mask-ellipse.webp
:alt: Drawing an ellipse over the disc that covers the sun

Drawing an ellipse over the disc that covers the sun. The soft edge (feather) lies between the outer line and the inner dashed line. Inside the dashed line the selection is complete.
```

You need a mask if something covers part of the scene in one bracket, such as a disc or a hand in front of the sun, or if a filter covers only part of the view. A bracket without a mask is used everywhere.

## Mask

![The Masks panel](../img/p-mask.webp){.panel}

**Bracket**
: The bracket that the mask belongs to. Shown only when there are several brackets. If the bracket you choose already has a mask, that mask opens. The displayed photo does not change; to paint on a photo of another bracket, click it in the *Fuse* panel first.

(used-as)=
**Used as**
: What the mask tells the fuse. *(has a mask)* marks the uses that already have one.

  | Choice | What to paint | Effect |
  |---|---|---|
  | Usable area | the part that this bracket shows without obstruction | The bracket is used only inside the orange area. If you painted the obstruction instead, press the **Invert** button |
  | Area to replace | what this bracket should cover | Inside, this bracket replaces the ones above it. Elsewhere it only fills what they could not record |
  | Area for measuring the filter | an area that is completely behind the filter, without glare or moving things | The strength of the filter is measured only in the orange area |
  | Unfiltered area | an area that the filter does not cover | rawfuse compares this area with the other bracket, and warns if the light changed by more than 0.2 stops in between |

  The first bracket has only *Usable area*, because nothing is above it. The last two need *Dark filter (ND)*.

**New Mask**
: Starts an empty mask.

**Load…**
: Opens a mask from a file. It must have the size of the image.

## Paint

**Brush, Lasso, Ellipse, Rectangle**
: *Brush* paints where you drag. *Lasso* selects the area that you draw a line around. For *Ellipse* and *Rectangle*, drag from one corner of the shape to the opposite one.

**Effect**
: *Select* adds to the orange area and *Erase* takes away from it.

**Brush size**
: The brush's width in pixels of the image. ⌘ and the scroll wheel change it too.

**Feather**
: The width of the soft edge. For the brush it is a percentage of the brush; inside the dashed circle the brush paints at full strength. For the shapes it is a width in pixels, from 0 to 500, measured *inwards* from the outline you draw. You can also change it with ⇧ and the scroll wheel.

**Invert**, **Select All**, **Clear**
: Swap selected and unselected, select everything, or select nothing.

⌘Z takes back the last step. Hold Space, or ⇧, and drag to move the image, even in the middle of a shape.

```{figure} ../img/mask-invert.webp
:alt: The mask after Invert

After *Invert*: the bracket is used everywhere but behind the disc and its stick.
```

### Soft edges

The strength of the orange is the share of this bracket in the result. At full strength only this bracket is used; at half strength it is mixed evenly with the others. A soft edge hides the seam between two brackets. It also lets the rays around the sun fade out instead of ending at a sharp line.

```{important}
Where a mask is even slightly orange, the bracket still contributes to the result. The whole soft edge must therefore lie outside the object that you want to hide, not only its middle.
```

## File

**Selected**
: The share of the image that is orange.

**File**
: The mask's file, with *edited* after changes, or *Not saved yet*.

**Use in Fuse**
: Saves the mask beside the result, assigns it to the bracket and returns to the *Fuse* panel. The file name contains the name of the bracket and the use, such as `0A1A8654-8674-blocked-valid-mask.png`.

**Save**
: Writes the changes back to the mask's own file. ⌘S does this and saves the project too. If several brackets or uses share the file, the panel says so, because the change affects all of them.

**Save As…** (⇧⌘S)
: Writes a copy under another name.

A mask is a PNG image, so you can also make or change one in another program. White is selected, black is not and grey is in between.
