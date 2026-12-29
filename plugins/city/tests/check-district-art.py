#!/usr/bin/env python3
"""Verify district art placement metadata without changing any physical VBP6 record.

The native parser/render is still authoritative. This small packet oracle only
normalizes the art byte to compare independent complete city cooks or to
prepare an identical-geometry unprofiled native comparison.
"""
import argparse
from collections import Counter
from pathlib import Path
import hashlib
import json
import shutil
import struct
import sys
import zlib
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.buildings.art_direction import profiles,district_styles
from city.buildings.architecture import Style

BUILDING_STYLES = frozenset(style.value for style in Style)


def records(raw,*,landmark_geometry=False):
    p=0
    def take(fmt):
        nonlocal p
        values=struct.unpack_from(fmt,raw,p);p+=struct.calcsize(fmt);return values
    def skip(n):
        nonlocal p
        p+=n
        if p>len(raw):raise ValueError('Truncated building record')
    def shops(n):
        for _ in range(n):
            _,size,_=take('<BBf');skip(size)
    while p<len(raw):
        start=p
        bottom,top,street,seed,style,floors,wear,code,contours,sides=take('<fffIBBBBHH')
        use=code&31;art=take('<B')[0] if code&128 else 0
        assert not code&128 or art
        assert style in BUILDING_STYLES and floors and wear<=3 and use!=5 and use<=12 and contours
        if code&32:
            _,triangles,reserved=take('<BHB');assert not reserved;skip(triangles*36)
        if code&64:
            _,_,size,tenants=take('<B3sBB');skip(size);shops(tenants)
        rings=[]
        for _ in range(contours):
            n,=take('<H');assert n>=3;ring=take(f'<{2*n}f');rings.append(list(zip(ring[::2],ring[1::2])))
        if use==3:skip(1)
        if use in (2,3):
            n,=take('<H');skip(n*28)
        fronts=[];shade_offsets=[]
        for _ in range(sides):
            ax,az,bx,bz,lo,hi,flags=take('<6fB');kind=flags&127;assert kind<=9
            if landmark_geometry:shade_offsets.append(p-start)
            skip(4)
            if kind in (1,3):fronts.append(((ax,az),(bx,bz),lo,hi))
            if flags&128:skip(4)
            if use>=9:skip(8)
            if kind==3:skip(3)
            if kind==9:shops(take('<B')[0])
            if kind in (1,3,8,9):
                *_,canopy,_,openings=take('<fffBBfH');skip(openings*16)
                if canopy==255:
                    *_,posts=take('<6fB');skip(posts*8)
            if kind in (1,2,3,8,9):
                _,_,n=take('<ffH');skip(n*(2 if kind==2 else 1))
        # The extension owns only bit 7 and the next byte. Compare all other
        # bytes, even roof/wall lighting and every opening/contour/tenant.
        record=bytearray(raw[start:p])
        if landmark_geometry:
            # Roof crowns affect the four skyline-light samples of existing walls.
            # Keep every other byte, including district art, openings and leases.
            for offset in shade_offsets:record[offset:offset+4]=bytes(4)
        else:
            record[19]&=127
            if art:del record[24]
        yield (seed,use,floors,art,dict(rings=rings,fronts=fronts,street=street,top=top,style=style),bytes(record))
    assert p==len(raw)


def read_plan(path,*,landmark_geometry=False):
    raw=Path(path).read_bytes();magic,x,z=struct.unpack_from('<4sii',raw)
    assert magic==b'VBP6' and x==z and x<0 and x%50==0
    count=(-x//50)**2;sizes=struct.unpack_from(f'<{count}I',raw,12);p=12+4*count
    cells=[];allrows=[]
    for cell,size in enumerate(sizes):
        packet=raw[p:p+size];p+=size
        unpacked=zlib.decompress(packet,-15) if packet else b''
        rr=list(records(unpacked,landmark_geometry=landmark_geometry));cells.append(b''.join(r[-1] for r in rr));allrows.extend(rr)
    assert p==len(raw)
    return (x,z),cells,allrows


def digest(cells):
    h=hashlib.sha256()
    for cell in cells:h.update(struct.pack('<I',len(cell)));h.update(cell)
    return h.hexdigest()


def legacy_projection(candidate,dest):
    candidate,dest=Path(candidate),Path(dest)
    key,cells,rows=read_plan(candidate/'buildings.plan')
    dest.mkdir(parents=True,exist_ok=False)
    # Copy only the actual small runtime map; leave texture/actor assets in
    # their usual shared game directory. No generated map is uploaded.
    for path in candidate.iterdir():
        if path.is_file() and path.name!='buildings.plan':shutil.copyfile(path,dest/path.name)
    packed=[zlib.compress(cell,6)[2:-4] if cell else b'' for cell in cells]
    (dest/'buildings.plan').write_bytes(struct.pack(f'<4sii{len(cells)}I',b'VBP6',*key,*map(len,packed))+b''.join(packed))
    print('Exact legacy projection raw SHA256:',digest(cells))


def verify(before,after,recipe):
    expected=district_styles(json.loads(Path(recipe).read_text()));assert len(expected)==25 and len(set(expected.values()))==25
    a,aa,ra=read_plan(Path(before)/'buildings.plan');b,bb,rb=read_plan(Path(after)/'buildings.plan')
    assert a==b and aa==bb and len(ra)==len(rb)
    assert all(r[3]==0 for r in ra)
    counts=Counter(r[3] for r in rb);assert set(counts)==set(expected.values())|{0}
    # Only open roofs without a facade need not pick a portfolio.
    assert all(r[3] or r[1] in (2,3) for r in rb)
    profile_ids=set(profiles().values());assert set(counts)-{0}<=profile_ids
    assert set(p.name for p in Path(before).iterdir() if p.is_file())==set(p.name for p in Path(after).iterdir() if p.is_file())
    files=[]
    for path in Path(before).iterdir():
        if path.is_file() and path.name!='buildings.plan':
            right=Path(after)/path.name
            assert path.read_bytes()==right.read_bytes(),path.name
            files.append(path.name)
    print('PASS: identical physical VBP6 records (incl all doors, floors, roof, wall, shading, lease data):',len(rb),digest(bb))
    print('PASS: byte-identical actual non-facade map files:',', '.join(sorted(files)))
    print('PASS: all',len(expected),'distinct district profiles present:',{k:counts[v] for k,v in expected.items()},'neutral shelters:',counts[0])
    print('Packed facade plan bytes:',(Path(before)/'buildings.plan').stat().st_size,'->',(Path(after)/'buildings.plan').stat().st_size)


def verify_landmark(before,after,added):
    old_key,_,old=read_plan(before/'buildings.plan',landmark_geometry=True)
    new_key,_,new=read_plan(after/'buildings.plan',landmark_geometry=True)
    assert old_key==new_key
    old_records=Counter(r[-1] for r in old);new_records=Counter(r[-1] for r in new)
    changed=old_records-new_records
    assert not changed, f'{sum(changed.values())} original VBP6 geometry, style or window/entrance records changed'
    assert sum((new_records-old_records).values())==added, 'Unexpected new VBP6 records'
    print(f'PASS: all {len(old)} original VBP6 records retain geometry, art, window hits and frontage; {added} new roof record')


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('candidate',type=Path);parser.add_argument('before',type=Path)
    parser.add_argument('--make-legacy-projection',action='store_true')
    parser.add_argument('--added-landmark-parts',type=int)
    parser.add_argument('--recipe',type=Path,default=Path('games/harbor-district/maps/Smena.json'))
    args=parser.parse_args()
    if args.make_legacy_projection:legacy_projection(args.candidate,args.before)
    if args.added_landmark_parts is not None:
        verify_landmark(args.before,args.candidate,args.added_landmark_parts)
    else:
        verify(args.before,args.candidate,args.recipe)
