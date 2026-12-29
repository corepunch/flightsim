"""Pack the CC0 ambientCG GraffitiSet001 plus original Harbor graphic artwork.

The official source archive and original complete master stay outside Git.
Only eight small transparent runtime pages ship; all artwork and alpha detail
are exact source pixels, including the filtering gutters.
The optional authored source is an original generated decal graphic, not a wall texture.
"""
import argparse
import json
from hashlib import sha256
from io import BytesIO
from pathlib import Path
from zipfile import ZipFile

from PIL import Image

OUTPUT = Path(__file__).resolve().parents[4] / "plugins/buildings/textures"
PACKED_MASTER_SHA256 = "2b8e4c6036b9aa9de02e6399a770c2410bd8e3ad2306cf5f1490c7e0839f9e7b"
PACKED_MASTER_PIXEL_SHA256 = "2f41fca803c9d8a7c867db30182ef43030ea8f1cce7b5e8ff4d78d3bbab51f0b"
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


LEGACY_SHA256 = "3de66e007257ea89fdb2cbd3b378107076036d8b48376ec71f44be29dd03aa7e"
# One of each genuinely different motif from the original Harbor letter set:
# WAKE (arrow), MOTH (crown), YARD (lightning), BOLT (eye).
LETTER_PIECES = (0, 1, 2, 7)


def add_letters(base, historical):
    """Append exact 512×256 cells; old art/ghost-sign indices and pixels stay fixed."""
    if sha256(historical).hexdigest() != LEGACY_SHA256:
        raise ValueError("Unexpected original Harbor letter atlas")
    old = Image.open(BytesIO(base)).convert("RGBA")
    source = Image.open(BytesIO(historical)).convert("RGBA")
    if old.size != (1024,1536) or source.size != (1024,1024):
        raise ValueError("Unexpected Harbor atlas dimensions")
    atlas = Image.new("RGBA",(1024,2048))
    atlas.paste(old,(0,0))
    for j, i in enumerate(LETTER_PIECES):
        x,y = (i%2)*512,(i//2)*256
        atlas.paste(source.crop((x,y,x+512,y+256)),((j%2)*512,1536+(j//2)*256))
    out = BytesIO()
    atlas.save(out,format="PNG",optimize=True)
    return out.getvalue()


def graffiti_bounds(image):
    """Absolute exclusive ink bounds in atlas pixels, including wide letter cells."""
    im = Image.open(BytesIO(image)).getchannel("A")
    bounds = []
    for i in range(28):
        x,y,w = ((i%4)*256,(i//4)*256,256) if i<24 else (((i-24)%2)*512,1536+((i-24)//2)*256,512)
        l,t,r,b = im.crop((x,y,x+w,y+256)).getbbox()
        bounds.append((x+l,y+t,x+r,y+b))
    return "// Generated by pack-street-art.py from the shipped alpha channel.\n" + "".join(
        "{" + ",".join(map(str, box)) + "},\n" for box in bounds)


def street_art_pages(image):
    """Partition exact source texels into ordinary 512-square runtime pages."""
    atlas=Image.open(BytesIO(image)).convert("RGBA")
    if atlas.size!=(1024,2048):raise ValueError("Wrong original graffiti chart")
    pages=[];files={}
    for i in range(8):
        x,y=(i%2)*512,(i//2)*512
        tile=atlas.crop((x,y,x+512,y+512));encoded=BytesIO();tile.save(encoded,format="PNG",optimize=False)
        data=encoded.getvalue();name=f"street-art-{i}.png";files[name]=data
        pages.append(dict(page=i,sourceOrigin=[x,y],size=[512,512],name=name,sha256=sha256(data).hexdigest(),encodedBytes=len(data)))
    manifest=dict(version=1,originalSHA256=sha256(image).hexdigest(),originalSize=[1024,2048],pageSize=512,pages=pages,originalPixelSHA256=sha256(atlas.tobytes()).hexdigest())
    files["street-art-pages.json"]=(json.dumps(manifest,indent=2)+"\n").encode()
    return files

def load_pages(directory):
    """Reconstruct only for offline source certification, never in the game."""
    manifest=json.loads((directory/"street-art-pages.json").read_text())
    if manifest["version"]!=1 or manifest["originalSize"]!=[1024,2048] or manifest["pageSize"]!=512 or len(manifest["pages"])!=8:raise ValueError("Invalid graffiti page manifest")
    if manifest["originalSHA256"]!=PACKED_MASTER_SHA256 or manifest["originalPixelSHA256"]!=PACKED_MASTER_PIXEL_SHA256:raise ValueError("Unverified original graffiti master identity")
    if (directory/"street-art.png").exists():raise ValueError("Oversize runtime graffiti atlas still present")
    atlas=Image.new("RGBA",(1024,2048))
    for i,row in enumerate(manifest["pages"]):
        x,y=(i%2)*512,(i//2)*512;name=f"street-art-{i}.png"
        if row["page"]!=i or row["name"]!=name or row["sourceOrigin"]!=[x,y] or row["size"]!=[512,512]:raise ValueError("Page/source chart identity drift")
        data=(directory/name).read_bytes()
        if len(data)!=row["encodedBytes"] or sha256(data).hexdigest()!=row["sha256"]:raise ValueError(f"Stale decal page {name}")
        tile=Image.open(BytesIO(data))
        if tile.mode!="RGBA" or tile.size!=(512,512):raise ValueError(f"Wrong decal page format {name}")
        atlas.paste(tile,(x,y))
    if sha256(atlas.tobytes()).hexdigest()!=manifest["originalPixelSHA256"]:raise ValueError("Source decal pixels changed")
    # The source artwork and one-pixel filtering gutters never span pages.
    raw=BytesIO();atlas.save(raw,format="PNG")
    import re
    bounds=[tuple(map(int,m)) for m in re.findall(r"\{(\d+),(\d+),(\d+),(\d+)\}",graffiti_bounds(raw.getvalue()))]
    if len(bounds)!=28 or any((x-1)//512!=(r+1)//512 or (y-1)//512!=(b+1)//512 for x,y,r,b in bounds):raise ValueError("Decal filtering gutter crosses its owning page")
    return atlas

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source",type=Path,nargs="?",help="official GraffitiSet001_1K-JPG.zip (CC0)")
    parser.add_argument("--authored",type=Path,help="original 2x2 Harbor RGBA source")
    parser.add_argument("--industrial",type=Path,help="original 2x2 transparent industrial ghost signs")
    parser.add_argument("--letters",type=Path,help="original Dec 19 Harbor letter atlas (see FACADES.md)")
    parser.add_argument("--packed-master",type=Path,help="verified complete original chart from the private master archive")
    parser.add_argument("--check",action="store_true",help="verify the existing packed atlas")
    args = parser.parse_args()
    inputs=(args.source,args.authored,args.industrial,args.letters)
    if args.packed_master:
        if any(inputs):parser.error("Choose the archived master or the four original authoring inputs")
        image=args.packed_master.read_bytes()
        if sha256(image).hexdigest()!=PACKED_MASTER_SHA256:raise ValueError("Wrong verified complete graffiti master")
    else:
        if not all(inputs):parser.error("Supply --packed-master or all four original authoring inputs")
        image = add_industrial(add_authored(pack(args.source),args.authored),args.industrial)
        image = add_letters(image,args.letters.read_bytes())
    bounds = OUTPUT.parent / "src/LCGraffitiBounds.inc"
    if args.check:
        if bounds.read_text() != graffiti_bounds(image): raise ValueError("Stale graffiti ink bounds")
        # PNG filtering/compression bytes can vary between platform libpngs.
        # The shipped page hashes and exact decoded source pixels cannot.
        if load_pages(OUTPUT).tobytes()!=Image.open(BytesIO(image)).convert("RGBA").tobytes():
            raise ValueError("Shipped page pixels differ from the actual original master")
    else:
        files=street_art_pages(image)
        for name,data in files.items():(OUTPUT/name).write_bytes(data)
        bounds.write_text(graffiti_bounds(image))
        load_pages(OUTPUT)
    manifest=json.loads((OUTPUT/"street-art-pages.json").read_text())
    print(f"24 graffiti and four industrial ghost-sign decals in eight source-exact 512² pages: {sum(r['encodedBytes'] for r in manifest['pages']):,} bytes")


if __name__ == "__main__":
    main()
