# Pier bollard light

The [near Scener prefab](../scener/prefabs/coast/pierLight.blk) uses 56
triangles. The [distant prefab](../scener/prefabs/coast/pierLight-far.blk)
uses 26. A tapered pedestal replaces the foot and stem at distance. Both
versions keep the 22 cm square footprint, four diffuser faces and 62 cm
height.

Run `python3 -B ../../plugins/city/tools/props/pack_pier_light.py` from `games/harbor-district`
to check both Scener prefabs, bake vertex AO, validate bounds and winding
and write `Art/Waterfront/pierLight.hprop`. Add `--check` to reproduce
and compare the resource without writing it.

`StreetPropRenderer.Mesh.pierLight()` uses the street kit's steel, black
and cream slots (6, 7 and 10). Only the diffuser receives a copy of the
cream material with warm emission. The five lenses remain visible at
distance without adding five scene lights. The posts cast geometry shadows.
