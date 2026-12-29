#!/usr/bin/env python3
"""Reproduce the compact, pinned CC0 roof albedo and normal material bytes."""
import argparse,hashlib,io,json
from pathlib import Path
from PIL import Image

def main():
    root=Path(__file__).resolve().parents[4]/'plugins/buildings'
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path,help='Local 1K source cache: <asset>_<diff|nor_gl>.jpg')
    parser.add_argument('--output',type=Path,default=root/'textures')
    parser.add_argument('--verify-only',action='store_true')
    args=parser.parse_args()
    records=json.loads((root/'art/roof-sources.json').read_text())['roofs']
    digest=lambda b:hashlib.sha256(b).hexdigest()
    outputs={}
    for roof in records.values():
        for channel,f in roof['source']['files'].items():
            src=args.source/(roof['source']['asset']+'_'+channel+'.jpg')
            data=src.read_bytes()
            if digest(data)!=f['sourceSha256']:
                raise ValueError(f'Unpinned roof donor {src}')
            with Image.open(io.BytesIO(data)) as original:
                assert original.size==(1024,1024),src
                image=original.convert('RGB').resize((f['size'],)*2,Image.Resampling.LANCZOS)
                dst=io.BytesIO()
                image.save(dst,'JPEG',quality=96 if channel=='diff' else 88,subsampling=0,optimize=True)
            data=dst.getvalue()
            if digest(data)!=f['sha256']:
                raise ValueError(f'Roof material encoder mismatch: {f["file"]}')
            outputs[f['file']]=data
    # Only write after all source and runtime receipts agree. Never touch
    # facade photos or source files, including old material cache variants.
    for name,data in outputs.items():
        p=args.output/name
        if args.verify_only:
            assert p.read_bytes()==data,p
        else:
            args.output.mkdir(parents=True,exist_ok=True)
            p.write_bytes(data)
    print(f'PASS: exact {len(outputs)} pinned roof maps, {sum(map(len,outputs.values()))} bytes')

if __name__=='__main__':main()
