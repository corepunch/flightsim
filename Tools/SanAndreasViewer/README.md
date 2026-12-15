# San Andreas Viewer

A separate macOS SceneKit viewer for the PC edition's exterior map. It uses
local game data and does not bundle game assets. The viewer shows static map
objects; it does not simulate traffic, people, water, time of day, or missions.
Some RenderWare effects, distant LODs and shared texture dictionaries are not
implemented.

Open `build/SanAndreasViewer.app`. If `build/SanAndreasWorld` exists, the app
opens it automatically; otherwise select a prepared viewer folder. Drag the
mouse to look, use **W A S D** to move, **E** or **Space** to rise, **Q** to
descend, and hold **Shift** to move faster. Press **Tab** to toggle wireframe.
Choose **File → Save Screenshot**
or press **Command-S** to save a PNG at the view's current pixel dimensions.
The window subtitle shows the current game coordinates.

## Build and prepare

```sh
make -C Tools/SanAndreasViewer
```

The converter uses [rwfury](https://github.com/Hancapo/rwfury), an MIT-licensed
RenderWare reader. Clone it outside this repository (the version used to test
this viewer is commit `24d7460bf3ff1f8171d45e086774aba596fd3bed`) and point
`PYTHONPATH` at the clone. The input is an extracted PC installation with
lowercase `data/` and `models/gta3.img`; file names inside `data/` can retain
their original case. Choose an empty output directory: the converter never
overwrites an existing cache.

```sh
PYTHONPATH=/path/to/rwfury python3 Tools/SanAndreasViewer/prepare.py \
  /path/to/san-andreas /path/to/empty-viewer-cache
```

The complete map takes several minutes and disk space to convert. For a smaller
cache while experimenting, append `--center 2495 -1685 --radius 450` (coordinates
and radius are in game metres). Conversion problems, if any, are recorded in
`conversion-errors.txt` in the output folder. The output contains converted
copies of the game assets, so keep it local and outside version control.

For the PC EU disc image, the IDE, IPL and IMG files can be extracted with
`unar` and `unshield` as described in
[Waterfront reference](../../Games/HarborDistrict/Tools/WATERFRONT-MAPS.md).
Preserve the extracted game data until conversion completes, then remove the
extraction if it is no longer needed.
