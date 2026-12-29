# Windows, projects and files

## Several stacks at once

A **stack** is all brackets of one view together with their fused image. Each window holds one stack. Windows can be combined as tabs, as in Safari or the Finder.

```{figure} ../img/tabs-fusing.webp
:alt: Three tabs, one fusing and two waiting

Three views as tabs. One is being fused and the others wait for their turn.
```

- **File › New Window** (⌘N) opens an empty window, and **File › New Tab** (⌘T) an empty tab.
- **Drop several folders on the app's icon in the Dock**: each opens as a tab of its own.
- **Open as … Tabs** in the Fuse panel divides one folder that holds several views.
- Drag a tab out of the row to give it its own window.

**Fuse › Fuse All Windows** (⌥⌘R) fuses every stack that has not been fused yet or was changed since its last fuse. The stacks are fused one after another, because one fuse uses all processor cores and about 2 GB of memory. Every open image takes about 1 GB, so close the windows you no longer need.

## The project file

A project keeps everything about one stack in `….project.json`, beside the result:

- the brackets with their photos, filters and masks
- the settings
- the marks on the colour chart
- the name of the finished image, the full report about it and the brackets it was made from

The app saves the project before the fuse starts and adds the result after it succeeds. *Save* (⌘S) saves it without fusing. The project does not contain the photos and masks themselves, only their paths.

A queued fuse keeps the bracket order, file paths and settings you chose when you started it. You can save changes to the project while it waits. The fuse reads the photos and masks from disk when its turn comes, so changes to those files can affect the result.

**File › Open Project…** restores the brackets, the settings and the finished image. The image counts as changed if you saved other settings since, if a photo or mask is missing, or if a mask is newer than the image. The app checks this when it opens the project. If you replace a photo with another one of the same name, fuse again yourself.

![The project's image is up to date](../img/p-uptodate.webp){.panel}

The project is also a [brackets file](../cli/groups.md): `rawfuse --groups NAME.project.json -o again.exr` reads the brackets and masks from it. It does not read the settings, so give those as options. The app shows them under *The same on the command line*.

Projects of earlier versions, called `….groups.json`, open too and are saved under the new name.

### Moving a project

Keep the photos, the masks, the image and the project in one folder. You can then move or rename the folder, or copy it to another drive, and the project still opens. The photos and masks may also be in subfolders.

- **Files outside the project's folder** are saved with their full path. If you move them, the project no longer finds them.
- **Files named under *Other options*** are saved as you typed them. If you move them, correct the path there.
- **Projects of earlier versions** contain only full paths. Open and save them once *before* you move their folder.

## What is saved, and when

| File | Made by |
|---|---|
| `NAME.exr` | *Fuse & Save* |
| `NAME.project.json` | *Fuse & Save*, or *Save* |
| `NAME-BRACKET-valid-mask.png` and similar | *Use in Fuse* in the Masks panel |

Your raw photos are never changed.

## Closing

If you close a window while a fuse is running, or with unsaved changes to a mask or the project, the app asks first and says what would be lost.

```{figure} ../img/close-dialog.webp
:alt: The question before closing a window with unsaved changes
```

*Save and Close* saves the masks and the project. *Close Without Saving* drops the changes.
