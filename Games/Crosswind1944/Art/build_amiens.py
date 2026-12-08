#!/usr/bin/env python3
"""Pair the shared Amiens height grid with current IGN orthophotography."""

import json
from pathlib import Path
from shutil import copyfile
from urllib.parse import urlencode
from urllib.request import urlopen


GAME = Path(__file__).resolve().parents[1]
SOURCE = GAME.parent / "DawnPatrol" / "Terrain" / "Amiens"
OUTPUT = GAME / "Terrain" / "Amiens"


def download(bounds, crs):
    request = urlencode({
        "service": "WMS", "version": "1.3.0", "request": "GetMap",
        "layers": "ORTHOIMAGERY.ORTHOPHOTOS", "styles": "", "format": "image/jpeg",
        "crs": crs, "bbox": ",".join(map(str, bounds)), "width": 2048, "height": 2048,
    })
    url = f"https://data.geopf.fr/wms-r?{request}"
    with urlopen(url, timeout=90) as response:
        image = response.read()
        if response.headers.get_content_type() != "image/jpeg" or not image.startswith(b"\xff\xd8"):
            raise ValueError(f"IGN did not return JPEG imagery for {bounds}")
    return image, url


def main():
    data = json.loads((SOURCE / "map.json").read_text())
    west, south, east, north = data["bounds"]
    pad = (data["surroundWidthMetres"] - data["sideMetres"]) / 2
    central = download(data["bounds"], data["crs"])
    surround = download((west - pad, south - pad, east + pad, north + pad), data["crs"])
    OUTPUT.mkdir(parents=True, exist_ok=True)
    (OUTPUT / "ground.jpg").write_bytes(central[0])
    (OUTPUT / "ground-surround.jpg").write_bytes(surround[0])
    for name in (data["heightmap"], data["surroundHeightmap"], "trees.png", "trees-surround.png"):
        copyfile(SOURCE / name, OUTPUT / name)
    data["treeSprite"] = "../../../DawnPatrol/Textures/Terrain/dordogne-trees.png"
    data["rasterBase"] = "../../../DawnPatrol/Terrain/Amiens"
    data["imageryCredit"] = "IGN — BD ORTHO® — Licence Ouverte Etalab 2.0"
    data["imagerySources"] = [central[1], surround[1]]
    (OUTPUT / "map.json").write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    main()
