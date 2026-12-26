"""Report authored logical bytes from the installed wardrobe without importing SceneKit."""
import ast
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
from zipfile import ZipFile

data = Path(__file__).resolve().parents[1] / "data/people"
cast = {row["key"] for row in json.loads((data / "motions.json").read_text())["cast"]}
sources = {}
totals = {"modelArchiveBytes": 0, "clipArchiveBytes": 0, "vertices": 0, "triangles": 0,
          "influenceSlots": 0, "activeInfluences": 0, "clipSamples": 0, "jointSamples": 0}
for archive in sorted(data.glob("*.usdz")):
    with ZipFile(archive) as package:
        members = {name: {"bytes": len(payload), "sha256": sha256(payload).hexdigest()}
                   for name in package.namelist() for payload in [package.read(name)]}
    scene = subprocess.check_output(["usdcat", str(archive)], text=True)

    def field(name):
        return scene.split(" " + name + " = ", 1)[1].split("]", 1)[0] + "]"

    row = {"archiveBytes": archive.stat().st_size, "members": members,
           "joints": len(ast.literal_eval(field("joints")))}
    if archive.stem in cast:
        row["vertices"] = len(ast.literal_eval(field("points")))
        row["triangles"] = len(ast.literal_eval(field("faceVertexCounts")))
        weights = ast.literal_eval(field("primvars:skel:jointWeights"))
        row["influenceSlots"] = len(weights)
        row["activeInfluences"] = sum(weight > 0 for weight in weights)
        row["materialCount"] = scene.count("def Material ")
        totals["modelArchiveBytes"] += row["archiveBytes"]
        for key in ("vertices", "triangles", "influenceSlots", "activeInfluences"):
            totals[key] += row[key]
    else:
        samples = {}
        for channel in ("rotations", "translations", "scales"):
            # USDA arrays are one row per authored time sample.
            match = re.search(rf" {channel}\.timeSamples = \{{([^}}]*)\}}", scene)
            if match:
                samples[channel] = len(re.findall(r"^\s*\d+(?:\.\d+)?:", match[1], re.M))
        row["channelSamples"] = samples
        assert samples and samples["rotations"] == samples["translations"]
        totals["clipArchiveBytes"] += row["archiveBytes"]
        totals["clipSamples"] += samples["rotations"]
        totals["jointSamples"] += samples["rotations"] * row["joints"]
    sources[archive.stem] = row

palette = data / "wardrobe-colors"
masks = {mask.name: {"bytes": mask.stat().st_size, "sha256": sha256(mask.read_bytes()).hexdigest()}
         for mask in sorted(palette.glob("*.png"))}
print(json.dumps({"sources": sources, "dyeMasks": masks, "totals": totals}, indent=2))
