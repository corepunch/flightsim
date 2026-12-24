"""Pack the CC0 ambientCG GraffitiSet001 plus original Harbor graphic artwork.

The official 1K source archive stays outside the repository. Only the small
transparent runtime atlas ships; all artwork and alpha detail are source-derived.
The optional authored source is an original generated decal graphic, not a wall texture.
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
AUTHORED_SHA256 = "8bed4ce0a8f71685285f2bb7b1bcd64c5894e6005b9d86b4924c4b848e18d115"
INDUSTRIAL_SHA256 = "f326b046629da505d84992a0bf75ac154e78f7014483ff674f8f48c1c66dd05e"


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


def append_row(base, source, digest, rows):
    """Preserve every verified old cell bit-for-bit; append a 2x2 source row."""
    if sha256(source.read_bytes()).hexdigest() != digest:
        raise ValueError("Unexpected original Harbor street-art source")
    original = Image.open(source).convert("RGBA")
    if original.width % 2 or original.height % 2:
        raise ValueError("Expected 2x2 original decal source")
    old = Image.open(BytesIO(base)).convert("RGBA")
    side=EDGE//CELLS
    if old.size != (EDGE, rows*side):
        raise ValueError("Unexpected verified atlas base dimensions")
    atlas=Image.new("RGBA",(EDGE,(rows+1)*side))
    atlas.paste(old,(0,0))
    w,h=original.width//2,original.height//2
    for i in range(4):
        col,row=i%2,i//2
        tag=original.crop((col*w,row*h,(col+1)*w,(row+1)*h))
        alpha=tag.getchannel("A").point(lambda a:0 if a<8 else a)
        bounds=alpha.getbbox()
        if not bounds:
            raise ValueError(f"Empty original decal {i}")
        tag.putalpha(alpha)
        tag=tag.crop(bounds)
        tag.thumbnail((side-2*GUTTER,side-2*GUTTER),Image.Resampling.LANCZOS)
        atlas.alpha_composite(tag,(i*side+(side-tag.width)//2,rows*side+(side-tag.height)//2))
    stream=BytesIO()
    atlas.save(stream,format="PNG",optimize=True)
    return stream.getvalue()


def add_authored(base, source):
    return append_row(base, source, AUTHORED_SHA256, 4)


def add_industrial(base, source):
    return append_row(base, source, INDUSTRIAL_SHA256, 5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path,help="official GraffitiSet001_1K-JPG.zip (CC0)")
    parser.add_argument("--authored",type=Path,required=True,help="original 2x2 Harbor RGBA source")
    parser.add_argument("--industrial",type=Path,required=True,help="original 2x2 transparent industrial ghost signs")
    parser.add_argument("--check",action="store_true",help="verify the existing packed atlas")
    args = parser.parse_args()
    image = add_industrial(add_authored(pack(args.source),args.authored),args.industrial)
    if args.check:
        if OUTPUT.read_bytes()!=image: raise ValueError("Stale street-art.png")
    else:
        OUTPUT.write_bytes(image)
    print(f"24 source-derived graffiti and ghost-sign decals: {len(image):,} bytes")


if __name__ == "__main__":
    main()
