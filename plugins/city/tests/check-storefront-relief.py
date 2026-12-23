"""Source validation for bounded, non-overlapping signed-depth storefront regions."""
import itertools
import json
from pathlib import Path

textures = Path(__file__).resolve().parents[3] / "plugins/buildings/textures"
profiles = json.loads((textures / "storefront-relief.json").read_text())
photos = json.loads((textures / "catalog.json").read_text())["bays"]
assert profiles.keys() == {photo["name"] for photo in photos}
for photo in photos:
    name = photo["name"]
    assert profiles[name], name
    for u0, v0, u1, v1, depth in profiles[name]:
        assert 0 < u0 < u1 < 1 and 0 < v0 < v1 < 1, name
        assert .03 <= abs(depth) <= .25, name
    for a, b in itertools.combinations(profiles[name], 2):
        assert min(a[2], b[2]) <= max(a[0], b[0]) or min(a[3], b[3]) <= max(a[1], b[1]), name
    if "glass" in photo and name != "blueplate":
        x0, y0, x1, y1 = photo["glass"]
        w, h = photo["size"]
        expected = [x0/w, 1-y1/h, x1/w, 1-y0/h]
        panes = [r for r in profiles[name] if r[4] == .10]
        envelope = [min(r[0] for r in panes), min(r[1] for r in panes),
                    max(r[2] for r in panes), max(r[3] for r in panes)]
        assert all(abs(a-b) < .000001 for a, b in zip(envelope, expected)), name

assert [r[4] for r in profiles["blueplate"]] == [.12, .12, .12, .17, -.075]
print(f"PASS: {len(profiles)} complete storefront relief profiles.")
