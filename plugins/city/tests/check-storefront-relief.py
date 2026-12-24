"""Validate the versioned render-time storefront relief contract and its measurements."""
import copy
import itertools
import json
import math
import struct
from pathlib import Path

textures = Path(__file__).resolve().parents[3] / "plugins/buildings/textures"


def number(value):
    return type(value) in (float, int) and math.isfinite(value)


def validate(document, names):
    assert isinstance(document, dict) and document.keys() == {
        "version", "coordinates", "depthUnit", "profiles"}, "document keys"
    assert number(document["version"]) and document["version"] == 1, "version"
    assert document["coordinates"] == "photo-uv-bottom-left", "coordinates"
    assert document["depthUnit"] == "metres", "depthUnit"
    profiles = document["profiles"]
    assert isinstance(profiles, dict) and profiles.keys() == names, "coverage"
    for name, regions in profiles.items():
        assert isinstance(regions, list) and regions, name
        for region in regions:
            assert isinstance(region, dict) and region.keys() == {"uv", "depth"}, name
            uv, depth = region["uv"], region["depth"]
            assert isinstance(uv, list) and len(uv) == 4 and all(map(number, uv)), name
            assert number(depth) and .03 <= abs(depth) <= .25, name
            u0, v0, u1, v1 = uv
            assert 0 < u0 < u1 < 1 and 0 < v0 < v1 < 1, name
            u0, v0, u1, v1 = struct.unpack("4f", struct.pack("4f", *uv))
            assert 0 < u0 < u1 < 1 and 0 < v0 < v1 < 1, name
        for a, b in itertools.combinations(regions, 2):
            a, b = a["uv"], b["uv"]
            assert min(a[2], b[2]) <= max(a[0], b[0]) or min(a[3], b[3]) <= max(a[1], b[1]), name
    return profiles


def negative_fixtures(document, names):
    def region(d):
        return d["profiles"]["blueplate"][0]

    mutations = [
        lambda d: d.update(version=2),
        lambda d: d.update(version=True),
        lambda d: d.update(coordinates="pixels"),
        lambda d: d.update(depthUnit="centimetres"),
        lambda d: d.update(unrecognised=True),
        lambda d: d["profiles"].pop("blueplate"),
        lambda d: d["profiles"].update(unknown=[]),
        lambda d: d["profiles"].update(blueplate=[]),
        lambda d: d["profiles"].update(blueplate={}),
        lambda d: d["profiles"]["blueplate"].append(copy.deepcopy(region(d))),
        lambda d: region(d).update(depth=float("nan")),
        lambda d: region(d).update(depth=float("inf")),
        lambda d: region(d).update(depth=0),
        lambda d: region(d).update(depth=.251),
        lambda d: region(d).update(depth=True),
        lambda d: region(d).update(depth="0.12"),
        lambda d: region(d).update(uv=[0, .1, .2, .3]),
        lambda d: region(d).update(uv=[.1, .2, .1, .4]),
        lambda d: region(d).update(uv=[.1, .2, .10000000001, .4]),
        lambda d: region(d).update(uv=[.1, .2, .3, 1]),
        lambda d: region(d).update(uv=[.1, .2, .3]),
        lambda d: region(d).update(uv=[.1, .2, float("inf"), .5]),
        lambda d: region(d).update(uv=[.1, True, .3, .5]),
        lambda d: region(d).update(unknown=12),
    ]
    for i, mutate in enumerate(mutations):
        invalid = copy.deepcopy(document)
        mutate(invalid)
        try:
            validate(invalid, names)
        except AssertionError:
            continue
        raise AssertionError(f"Accepted invalid relief fixture {i}")
    return len(mutations)


def main():
    document = json.loads((textures / "storefront-relief.json").read_text())
    photos = json.loads((textures / "catalog.json").read_text())["bays"]
    names = {photo["name"] for photo in photos}
    profiles = validate(document, names)
    for photo in photos:
        name = photo["name"]
        if "glass" in photo and name != "blueplate":
            x0, y0, x1, y1 = photo["glass"]
            w, h = photo["size"]
            expected = [x0/w, 1-y1/h, x1/w, 1-y0/h]
            panes = [r["uv"] for r in profiles[name] if r["depth"] == .10]
            envelope = [min(r[0] for r in panes), min(r[1] for r in panes),
                        max(r[2] for r in panes), max(r[3] for r in panes)]
            assert all(abs(a-b) < .000001 for a, b in zip(envelope, expected)), name
    assert [r["depth"] for r in profiles["blueplate"]] == [.12, .12, .12, .17, -.075]
    negatives = negative_fixtures(document, names)
    print(f"PASS: {len(profiles)} complete storefront relief profiles, {sum(map(len, profiles.values()))} regions; {negatives} invalid schemas rejected.")


if __name__ == "__main__":
    main()
