"""Pack the CC0 ambientCG GraffitiSet001 colour/opacity artwork.

The official 1K source archive stays outside the repository. Only the small
transparent runtime atlas ships; all artwork and alpha detail are source-derived.
"""
import argparse
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile

from PIL import Image

OUTPUT = Path(__file__).resolve().parents[4] / "plugins/buildings/textures/street-art.png"
SOURCE_SHA256 = "c3fc0260b3e35e87aaa4c063fa731ef36d2e579024df640ddf552a3a45705272"
PREFIX = "GraffitiSet001_1K-JPG"
EDGE, CELLS, GUTTER = 1024, 4, 8


def pack(source):
    payload = source.read_bytes()
    if sha256(payload).hexdigest() != SOURCE_SHA256:
        raise ValueError("Unexpected ambientCG GraffitiSet001 source archive")
    with ZipFile(BytesIO(payload)) as archive:
        color = Image.open(BytesIO(archive.read(PREFIX+"_Color.jpg"))).convert("RGB")
        opacity = Image.open(BytesIO(archive.read(PREFIX+"_Opacity.jpg"))).convert("L")
    assert color.size == opacity.size == (EDGE, EDGE)
    side = EDGE//CELLS
    atlas = Image.new("RGBA", (EDGE, EDGE))
    for row in range(CELLS):
        for col in range(CELLS):
            cell = (col*side,row*side,(col+1)*side,(row+1)*side)
            rgb, alpha = color.crop(cell), opacity.crop(cell)
            # Ignore JPEG ringing at alpha zero, retaining all meaningful
            # brush transparency and actual shapes in the provided mask.
            alpha = alpha.point(lambda a: 0 if a<8 else a)
            bounds = alpha.getbbox()
            if not bounds:
                raise ValueError(f"Empty graffiti cell ({col},{row})")
            rgb.putalpha(alpha)
            tag = rgb.crop(bounds)
            tag.thumbnail((side-2*GUTTER,side-2*GUTTER),Image.Resampling.LANCZOS)
            atlas.alpha_composite(tag, (col*side+(side-tag.width)//2,
                                        row*side+(side-tag.height)//2))
    stream = BytesIO()
    atlas.save(stream,format="PNG",optimize=True)
    return stream.getvalue()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path,help="official GraffitiSet001_1K-JPG.zip (CC0)")
    parser.add_argument("--check",action="store_true",help="verify the existing packed atlas")
    args = parser.parse_args()
    image = pack(args.source)
    if args.check:
        if OUTPUT.read_bytes()!=image: raise ValueError("Stale street-art.png")
    else:
        OUTPUT.write_bytes(image)
    print(f"16 source-derived graffiti decals: {len(image):,} bytes")


if __name__ == "__main__":
    main()
