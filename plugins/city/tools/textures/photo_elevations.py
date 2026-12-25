"""Reproduce the surveyed photographs; raw source images stay outside Git."""
import argparse, hashlib, json
from pathlib import Path
from PIL import Image

KIT = Path(__file__).resolve().parents[3] / 'buildings'
MANIFEST = KIT / 'art/elevation-sources.json'

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def elevation_records():
    """Runtime dimensions and projected window boxes, in bottom-left UV."""
    for art in json.loads(MANIFEST.read_text())['images']:
        left, top, right, bottom = art['refCrop']
        # The source recipes use pixel-edge coordinates scaled to a reference
        # width of 480. Exact original-pixel crop edges are recorded separately.
        features = []
        for band in art['bands']:
            for t, b in band['y']:
                for l, r in band['x']:
                    if not (left <= l < r <= right and top <= t < b <= bottom):
                        raise ValueError(f'Window outside the source crop: {art["file"]}')
                    features.append(dict(u0=round((l-left)/(right-left),6),v0=round((bottom-b)/(bottom-top),6),
                        u1=round((r-left)/(right-left),6),v1=round((bottom-t)/(bottom-top),6),
                        kind='window',depth=art['windowDepth']))
        # A few photographed frames vary by 1–3 pixels from the repeated
        # row grid. These are individually surveyed on the shipping JPEG.
        w,h=art['loadedSize']
        for index,(l,t,r,b) in art.get('openingCorrections',{}).items():
            if not (0<=l<r<=w and 0<=t<b<=h):raise ValueError('Bad opening calibration')
            features[int(index)].update(u0=round(l/w,6),u1=round(r/w,6),v0=round(1-b/h,6),v1=round(1-t/h,6))
        yield dict(name=Path(art['file']).stem,role=art['role'],rows=1,tileMeters=0,
                   size=art['loadedSize'],features=features)

def rebuild(directory, output):
    # These are canonical calibrated photo masters, not runtime raster art.
    # Re-derive the ≤512 package through the shared photo-budget recipe.
    if output.resolve()==(KIT/'textures').resolve():
        raise ValueError('Write original calibrated photos to a separate master directory, not the runtime texture folder')
    output.mkdir(parents=True,exist_ok=True)
    for art in json.loads(MANIFEST.read_text())['images']:
        path=directory/art['source']
        if sha(path)!=art['sourceSHA256']:
            raise ValueError(f'Not the verified CC0 donor: {path.name}')
        with Image.open(path) as src:
            if list(src.size)!=art['sourceSize']: raise ValueError('Wrong source dimensions')
            image=src.convert('RGB').crop(tuple(art['crop']))
            image.thumbnail((max(art['loadedSize']),)*2,Image.Resampling.LANCZOS)
            if list(image.size)!=art['loadedSize']: raise ValueError('Wrong packed dimensions')
            image.save(output/art['file'],quality=86,optimize=True,subsampling=0)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path,help='Extracted CC0 PNG directory')
    parser.add_argument('output',type=Path,help='Destination of runtime derivative JPEGs')
    args=parser.parse_args(); rebuild(args.source,args.output)
