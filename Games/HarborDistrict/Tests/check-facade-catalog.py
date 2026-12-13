#!/usr/bin/env python3
"""Check that the runtime façade catalog points only at usable cooked faces."""
import json
import math
from pathlib import Path
from PIL import Image

root = Path(__file__).resolve().parents[1]/"Data/Facades"
entries = json.loads((root/"facades.json").read_text())
district = json.loads((root.parent/"district.json").read_text())
assert entries, "missing catalog"
placements = {p["placementID"]:p["definitionID"] for p in district["placements"]}
used = set()
named_photos = set()
for entry in entries:
    path = Path(entry["file"])
    assert path.name == str(path) and path.suffix in (".jpg",".png"), entry
    assert (root/path).is_file(), path
    side = entry["side"]
    placement = entry["placementID"]
    key = (placement,side)
    assert 0 <= side < 4 and key not in used, key
    assert placement in placements, ("unknown facade placement", placement)
    used.add(key)
    assert entry["span"] in ("upper","ground","full"), entry
    windows = [d for d in entry["details"] if d["depth"] < 0 and not d.get("door")]
    assert windows, ("Missing window apertures",path)
    if "upperProfile" in entry or path.name.startswith("mercer-photo-"):
        assert len(windows) == 10, ("Both five-bay courses must be open",path)
    for i, detail in enumerate(entry["details"]):
        l,t,r,b = detail["rect"]
        if detail.get("door"):
            assert b == 1 and detail["depth"] < 0, (path,detail)
        for other in entry["details"][i+1:]:
            a,c,d,e = other["rect"]
            assert r<=a or d<=l or b<=c or e<=t, ("Overlapping panels",path,detail,other)
    for d in entry["details"]:
        a,b,c,e=d["rect"]
        assert 0<=a<c<=1 and 0<=b<e<=1, (path,d)
        assert 0<abs(d["depth"])<=1 and 0<=(d.get("sill") or 0)<=.5, (path,d)
    if path not in named_photos:
        with Image.open(root/path) as image:
            assert image.mode in ("RGB","RGBA"), path
            assert max(image.size)<=2048 and min(image.size)>31, (path,image.size)
            image.verify()
        named_photos.add(path)
print(f"PASS: {len(used)} unique façade faces; {len(named_photos)} bounded, readable baked images.")

# A perimeter sweep must be valid as one group. If a single side falls back to
# a flat wall, the projecting edge would be open at both corners of that face.
for entry in entries:
    if "upperProfile" not in entry:
        continue
    faces = [f for f in entries if f["placementID"] == entry["placementID"]]
    assert sum("upperProfile" in f for f in faces)==1, "duplicate profile owners"
    assert {f["side"] for f in faces}==set(range(4))
    assert all(f["span"]=="upper" and not f.get("metalwork") for f in faces)
    profile = entry["upperProfile"]
    a,b = profile["returnV"]
    assert 0<=a<b<=1 and 0<=profile["overhang"]<=.8
    assert len(profile["courses"])<=16
    last = 0
    for course in profile["courses"]:
        t,u = course["top"],course["bottom"]
        assert last<=t<u<=1 and 0<course["projection"]<=.6
        for f in faces:
            for d in f["details"]:
                assert d["rect"][3]<=t or d["rect"][1]>=u, (f["file"],course,d)
        last = u
    print(f"PASS: {entry['file']} has a closed four-sided profile, {len(profile['courses'])} courses.")
