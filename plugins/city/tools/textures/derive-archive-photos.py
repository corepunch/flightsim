#!/usr/bin/env python3
"""Derive authored facade runtime rasters from the verified owner master archive.

The archive is private working material, not a shipping/CI dependency. This
explicit authoring command stages only the affected JPEGs and catalog. It
never overwrites the source archive or the project's live files. The ordinary
catalog generator and this archive replay use the same calibration policy.
"""
import argparse,hashlib,io,json,zipfile
from pathlib import Path
from PIL import Image
from photo_budget import save_runtime_photo

FOLDER='plugins/buildings/textures/'
def sha(data):return hashlib.sha256(data).hexdigest()

def verified_sources(archive):
    manifest=json.loads(archive.read('MANIFEST.json'))
    if manifest.get('schema')!=1 or manifest.get('repository')!='corepunch/flightsim':raise ValueError('Wrong original art archive')
    entries={}
    for row in [*manifest['originals'],*manifest['recipes']]:
        path=row['path'];data=archive.read(row['archiveMember'])
        if path in entries or len(data)!=row['size'] or sha(data)!=row['sha256']:raise ValueError(f'Original archive checksum mismatch: {path}')
        entries[path]=(row,data)
    return manifest,entries

def facade_records(raw):
    # The catalog has stable renderer slots and aliases. Replace only selected
    # object spans, keeping every other original record and ordering byte exact.
    start=raw.index('[',raw.index('"facades"'))+1;i=start;decoder=json.JSONDecoder();records={}
    while True:
        while raw[i] in (' ','\t','\r','\n',','):i+=1
        if raw[i]==']':return records
        row,end=decoder.raw_decode(raw,i)
        if not isinstance(row,dict):raise ValueError('Malformed facade catalog')
        if not row.get('family'):
            name=row.get('file',row['name']+'.jpg')
            if name in records:raise ValueError(f'Duplicate photo catalog record {name}')
            records[name]=(i,end,row)
        i=end

def derive(archive_path,out):
    # Treat fingerprints and physical source measurements as a contract. The
    # clean-build consumer can then verify the exact derived JPEG without
    # requiring (or accidentally shipping) the private master archive.
    kit=Path(__file__).resolve().parents[3]/'buildings'
    lock=json.loads((kit/'art/runtime-photo-lock.json').read_text())
    out.mkdir(parents=True,exist_ok=False)
    with zipfile.ZipFile(archive_path)as archive:
        manifest,src=verified_sources(archive);raw=src[FOLDER+'catalog.json'][1].decode();records=facade_records(raw);changes=[];photos=[]
        for path,(row,data) in sorted(src.items()):
            if row.get('role')!='building-photo':continue
            if not path.startswith(FOLDER)or Path(path).suffix.lower()!='.jpg':raise ValueError(path)
            name=Path(path).name;start,end,entry=records[name]
            image=Image.open(io.BytesIO(data));image.load();old=list(image.size)
            if old!=row['sourceRaster']or old!=entry['size']or 'calibrationSize'in entry:raise ValueError(f'Source calibration drift: {path}')
            target=out/path;target.parent.mkdir(parents=True,exist_ok=True)
            new=save_runtime_photo(image,entry,target)
            assert new['features']==entry['features'] and new['calibrationSize']==old
            for a,b in zip(entry.get('floorStrips',[]),new.get('floorStrips',[])):
                assert {k:v for k,v in b.items()if k!='masonryRasterPx'}==a
            if list(Image.open(target).size)!=new['size']:raise ValueError(f'Derived JPEG size drift: {path}')
            measured=lock[name]
            colours={str(i):m['edgeRGB'] for i,m in enumerate(entry['features']) if m['kind']=='marquee'}
            if (measured['size']!=old or measured['sha256']!=sha(data) or
                    measured['runtimeSHA256']!=sha(target.read_bytes()) or measured.get('marqueeEdgeRGB',{})!=colours):
                raise ValueError(f'Original measurement or approved runtime JPEG drift: {path}')
            changes.append((start,end,json.dumps(new,ensure_ascii=False,separators=(',',':'))))
            photos.append(dict(file=path,calibration=old,raster=new['size'],features=len(entry['features']),strips=len(entry.get('floorStrips',[])),originalSHA256=row['sha256'],derivedSHA256=sha(target.read_bytes()),originalEncodedBytes=len(data),derivedEncodedBytes=target.stat().st_size))
        if {Path(p['file']).name for p in photos}!=set(lock):raise ValueError('Incomplete original facade photo set')
        for start,end,replacement in sorted(changes,reverse=True):raw=raw[:start]+replacement+raw[end:]
        (out/FOLDER/'catalog.json').write_text(raw)
        receipt={'photos':photos,'sourceRevision':manifest['sourceRevision'],'archiveSHA256':sha(archive_path.read_bytes())}
        (out/'photo-budget-receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
        print(f"Derived {len(photos)} calibrated ≤512 rasters, nominal RGBA {sum(4*p['calibration'][0]*p['calibration'][1]for p in photos)} → {sum(4*p['raster'][0]*p['raster'][1]for p in photos)} bytes")
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('archive',type=Path);p.add_argument('output',type=Path);a=p.parse_args();derive(a.archive,a.output)
