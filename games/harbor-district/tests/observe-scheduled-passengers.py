"""Observe genuine scheduled transit from every original boardable stop.
The observer moves; the original pedestrians, coaches and schedules do not.
A wait without a native transfer is an explicit result, not a passenger.
"""
import argparse,base64,concurrent.futures,heapq,json,math,os,re,struct,subprocess,zlib
from pathlib import Path
from review_workers import review_worker_count
from PIL import Image,ImageDraw
def main(game,exe,geometry,out,origin=None,expect=None):
    game=Path(game).resolve();out=Path(out).resolve();out.mkdir(parents=True,exist_ok=True)
    rows=Path(geometry).read_text().splitlines();origins={}
    for l in rows:
        hit=re.match(r"LEGAL service (\S+) stop (\d+) -> (\d+)/(\d+), anchors (\d+) -> (\d+), chord ",l)
        if hit: origins.setdefault(int(hit[5]),[]).append(hit[1])
    assert 49925 in origins
    assert len(origins)==9
    # Focused verification is only for a named real legal origin and an
    # explicit successful native outcome; a no-ride is never a passing
    # selected witness. The normal census still requires all nine origins.
    if (origin is None)!=(expect is None) or (origin is not None and (origin not in origins or expect not in (0,3,5))):
        raise ValueError('selected review requires a legal origin and expected actual native result 0, 3 or 5')
    selected=sorted(origins) if origin is None else [origin]
    d=json.loads((game/'routes.json').read_text());raw=zlib.decompress(base64.b64decode(d['pedestrians']['packed']),-15)
    magic,n,e,places=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
    xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]));off=16+8*n;walk=set();zebra=set()
    for a,b,w,flags in struct.iter_unpack('<IIiB',raw[off:off+13*e]):(walk if w<0 else zebra).update((a,b))
    ordinary=walk-zebra
    def run(node):
        region=out/str(node);region.mkdir();g=xy[node]
        choices=heapq.nsmallest(32,((abs(math.dist(xy[j],g)-23.),xy[j],j)for j in ordinary if 16<math.dist(xy[j],g)<34))
        assert choices
        env=dict(os.environ,HARBOR_DISPLAY='1' if node==49925 else '0',HARBOR_BOARD_CANDIDATES=json.dumps([pt for _,pt,j in choices]))
        with (region/'run.log').open('w') as stream:
            q=subprocess.run([exe,str(game),str(region)],env=env,stdout=stream,stderr=subprocess.STDOUT)
        ls=(region/'run.log').read_text(errors='replace').splitlines()
        for l in ls:
            if l.startswith(('NATIVE SESSION','ACTUAL stage=','ACTUAL complete','NO NATURAL TRANSFER','ACTUAL street witness','No known clear')) or 'failed' in l.lower() or 'exception' in l.lower(): print('BOARD',node,l,flush=True)
        if q.returncode not in (0,2,3,5): print('FAULT',node,q.returncode,*ls[-12:],sep='\n',flush=True)
        return node,q.returncode
    with concurrent.futures.ThreadPoolExecutor(max_workers=review_worker_count(min(3,len(selected)))) as pool:outcomes=dict(pool.map(run,selected))
    if origin is None:
        print('All authored physically boardable origins:',len(origins),'native result codes (0=complete planned,2=no ride,3=spontaneous completed,4=unfinished actual ride (failure),5=physical exit with verified cold continuation and stable home/work/goal; no visible onward steps credited):',outcomes,flush=True)
    else:
        print('Selected actual origin (not a city census):',origin,'expected native result code:',expect,'observed:',outcomes[origin],flush=True)
    # A compact review artifact, not full raw render dumps. All completed and
    # partial physical stage photographs are labelled by actor/coach & anchor.
    dest=out/'compact';dest.mkdir(exist_ok=True)
    for k in selected:
        imgs=sorted((out/str(k)).glob('*.jpg'),key=lambda p:(p.name.startswith('resumed'),p.name));cols=2
        if not imgs:continue
        tile=Image.new('RGB',(800,249*((len(imgs)+1)//2)),(19,23,29));draw=ImageDraw.Draw(tile)
        for i,file in enumerate(imgs):
            with Image.open(file) as im: p=im.convert('RGB');p.thumbnail((398,224));x=(i%2)*400;y=(i//2)*249;tile.paste(p,(x,y));draw.text((x+3,y+226),file.stem,fill='white')
        tile.save(dest/(str(k)+'-real-steps.jpg'),quality=80,optimize=True)
    assert sum(i.stat().st_size for i in dest.glob('*.jpg'))<4*1024*1024
    if any(c not in (0,2,3,5) for c in outcomes.values()):return 1
    if origin is not None:return 0 if outcomes[origin]==expect else 1
    # An out-of-range logical continuation can never replace an observed street walk.
    return 0 if 0 in outcomes.values() else 2
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    for key in ('game','exe','geometry','out'):parser.add_argument(key)
    parser.add_argument('--origin',type=int,help='one existing legal origin, instead of the nine-origin census')
    parser.add_argument('--expect',type=int,choices=(0,3,5),help='required actual native result for the selected origin')
    raise SystemExit(main(**vars(parser.parse_args())))
