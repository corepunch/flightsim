# Harbor vehicle art

All six spawns (two parked cars and four traffic cars) use one shared
geometry-first sedan. A style selects paint, never a mesh filename. Entering
a car keeps that same instance. Require both cooked LODs, the material strip
and the reflection probe; do not silently substitute another model. The wheel
pivots also determine wheelbase and steering. Shadowing comes from the actual
vehicle geometry under the scene light, not projected tire or underbody blobs.
No Gran Turismo or Grand Theft Auto assets are used.

## Geometry-first workflow (current)

Start from dimensions and reference photos, not four full-vehicle texture
projections. Model the silhouette, arch openings, roof crown, roof pillars,
and separate hood/trunk/door/fascia panels. Reuse shared model-space edges at
the roof and glass. Pane borders are part of the cabin structure; each actual
window is an independent inset, translucent surface. The cabin behind it
contains modeled seats, headrests, dashboard, wheel, floor and door cards.

Verify the silhouette with a neutral inspection material first. No exterior
panel uses an albedo texture or texture UVs. The paint is a tintable solid
color with material highlights, and short-range contact AO is ray-baked
into vertex colors against the near shell for both LODs. Glass, lenses,
chrome and trim have distinct untextured materials. The remaining small
photo atlas is for wheels and upholstery only.

### What to look for

- Make the silhouette, wheelbase, roof arc and body shoulders read in
  clay before splitting anything. Use broad surfaces with smooth shared
  normals; preserve hard normals only at genuine creases and returns.
- Add panel splits only between real panels. At driving distance a door
  gap should all but disappear, not turn into a black belt around the car.
  This sedan uses a shallow 7 mm-wide recessed shut line with the same paint;
  note that this is a Harbor art choice, not a production tolerance spec.
- Keep AO local and subtle near physical contacts. It must not replace
  headlights, reflectors, color variation, or light direction. Inspect
  broad moving highlights at front and rear three-quarter angles and in
  the chase camera, then repeat across the LOD switch.
- [Autodesk’s continuity guide](https://help.autodesk.com/cloudhelp/2026/ENU/Alias-Getting-Started/files/theory-builders/GUID-2FCE06EB-8EF7-4507-92F7-82A73A0DF378.html)
  and [zebra reflection diagnostic](https://help.autodesk.com/cloudhelp/2022/ENU/Alias-Reference/files/Menus/Object-Display-menu/ObjectDisplay-Diagnostic-Shading/GUID-10E80531-E391-4A1F-BF55-946E441204FF.html)
  explain how to catch surface breaks. Ali Ismail’s
  [Modeling Cars in Polygons](https://www.carbodydesign.com/article/59531-modeling-cars-in-polygons/)
  applies the same principle to polygonal mesh flow. These are guidelines,
  not claims about the proprietary San Andreas or GT4 modeling workflow.

### Build and repaint

```sh
python3 Games/HarborDistrict/Tools/cook-panel-sedan.py Games/HarborDistrict/Data/Vehicles
python3 Games/HarborDistrict/Tools/cook-panel-car-atlas.py \
  Games/HarborDistrict/Tools/VehicleSource/PanelMaterials \
  Games/HarborDistrict/Data/Vehicles/harbor-panel-sedan.png
python3 Games/HarborDistrict/Tests/check-panel-sedan.py
```

The texture strip has four 256-pixel tiles: tire, upholstery, dark wheel
interior, and alloy. Source crops use Poly Haven’s CC0
[Blue Metal Plate](https://polyhaven.com/a/blue_metal_plate) and
[Denim Fabric 05](https://polyhaven.com/a/denim_fabric_05). A separate shared 6×64 environment probe controls material reflections and
is never sampled as body color. It comes from Andreas Mischok’s CC0
[Urban Street 01](https://polyhaven.com/a/urban_street_01). Rebuild it with
`cook-panel-car-reflection.py urban_street_01.jpg Data/Vehicles/harbor-car-reflection.png`
using Poly Haven’s tonemapped 8K JPG. It is a static probe, not a live mirror
of Harbor’s buildings.

Use `art.mount(on: root, paint: 0x407786)` to choose a color and
`art.repaint(mounted, to: 0x8B303A)` to repaint it at runtime. Both LODs share
the shape, contact shading and glass; repainting one instance changes only
its paint and does not affect other cars, their interior, or wheel textures.
Paint variants share geometry buffers with a bounded material cache.

### Verification

From the repository root, run `bash Games/HarborDistrict/Tests/check-vehicles.sh`.
Pass built `Data/Vehicles` directories as additional arguments to check exact
inventory and bytes. The headless test moves the camera to 5 m and 50 m from
each spawn and checks the visible geometry, tint, transparent glass, interior,
vertex shading, wheel pivots and absence of legacy blob shadows. The shell switches to far
beyond 30 m and back at 26 m; wheels switch at 28 m. Apple TV performance
is not measured on hardware.

## Technique references

- [GT4 reverse-engineered model notes](https://nenkai.github.io/gt-modding-hub/ps2/models/)
  and [GT4 folder map](https://nenkai.github.io/gt-modding-hub/ps2/gt4/file_structure/)
  distinguish race and showroom meshes, and separate wheels, tires and
  reflection passes. Useful design reference, not evidence that Polyphony
  created its cars with orthographic photography.
- [Projective texture mapping from sparse views](https://www.pauldebevec.com/Research/VDTM/)
  is a precedent for projecting images onto known geometry. Harbor uses
  offline UVs rather than a view-dependent runtime shader.
- [GTA III model viewer by X-Seti](https://github.com/X-Seti/Model-Viewer)
  documents the independent wheel model and shared vehicle texture dictionary
  handling in its loader. The game is a visual floor, not a polygon-count spec.
