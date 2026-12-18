# San Andreas Viewer

A separate macOS SceneKit viewer for the PC editions of San Andreas and GTA III. It uses
local game data and does not bundle game assets. The viewer shows static map
objects; it does not simulate traffic, people, water, time of day, or missions.
Some RenderWare effects, distant LODs and shared texture dictionaries are not
implemented.

Open `build/SanAndreasViewer.app`. The File menu switches between prepared
caches next to the app. **⌘1** opens `SanAndreasWorld` and **⌘2** opens
`GTAIIIWorld` (Liberty City). The first available cache opens at launch.
If neither is present, select a prepared viewer folder. Drag the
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

## GTA III / Liberty City

Use the same rwfury checkout. In an empty temporary directory, extract only
the InstallShield cabinets and the map inputs from your local PC disc.

```sh
unar -q -D /Volumes/FAT32_128/GTAIII.iso data1.cab data1.hdr data2.cab
unshield -d src x data1.cab '*.ide' '*.IDE' '*.ipl' '*.IPL' '*.dat' '*.DAT' gta3.img gta3.dir generic.txd MISC.TXD
```

From the repository root, prepare the exterior and check the starting view.

```sh
PYTHONPATH=/path/to/rwfury python3 Tools/SanAndreasViewer/prepare.py \
  /path/to/extraction/src/App_Executables build/GTAIIIWorld
build/SanAndreasViewer.app/Contents/MacOS/SanAndreasViewer build/GTAIIIWorld \
  --capture "$PWD/build/GTAIIIWorld/Liberty-City.png"
```

[prepare.py](prepare.py) detects `data/gta3.dat`. It reads the external
`gta3.dir` index, follows the manifests to avoid duplicate maps, picks noon
variants and retains per-instance scale. [Viewer.swift](Viewer.swift) uses
neutral daylight with the vertex colours. Only nearby objects are drawn.
The map uses no distant island proxies or dynamic lighting. Check the
result before removing the temporary extraction.

For façade inspection, the first two fields of each `world.plist` placement
identify `models/<model>.plist` and `textures/<dictionary>/`. The model's
mesh records contain triangle indices, positions, UVs and texture names.
Look in `textures/_shared` for generic images. Missing texture references
use the material colour. All converted data stays local to the viewer.
