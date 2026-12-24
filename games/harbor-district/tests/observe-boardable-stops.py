"""Sample *every* physically boardable native stop, not the most convenient scene.
Only the observer position changes. A real transfer may be followed beyond the
fixed 210s opportunity window. Map data, missions, doors, fleet and residents
are unchanged. Keep misses and faults visible in the run log."""
import base64,concurrent.futures,heapq,json,math,os,re,struct,subprocess,sys,zlib
from pathlib import Path
from PIL import Image,ImageDraw
def main(game,exe,geometry,out):
    game=Path(game).resolve();out=Path(out).resolve();out.mkdir(parents=True,exist_ok=True)
    rows=Path(geometry).read_text().splitlines();origins={}
    for l in rows:
        hit=re.match(r"LEGAL service (\S+) stop (\d+) -> (\d+)/(\d+), anchors (\d+) -> (\d+), chord ",l)
        if hit: origins.setdefault(int(hit[5]),[]).append(hit[1])
    assert len(origins)>=3
    d=json.loads((game/'routes.json').read_text());raw=zlib.decompress(base64.b64decode(d['pedestrians']['packed']),-15)
    magic,n,e,places=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
    xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]));off=16+8*n;walk=set();zebra=set()
    for a,b,w,flags in struct.iter_unpack('<IIiB',raw[off:off+13*e]):(walk if w<0 else zebra).update((a,b))
    ordinary=walk-zebra
    def run(node):
        region=out/str(node);region.mkdir();g=xy[node]
        choices=heapq.nsmallest(32,((abs(math.dist(xy[j],g)-23.),xy[j],j)for j in ordinary if 16<math.dist(xy[j],g)<34))
        assert choices
        env=dict(os.environ,HARBOR_BOARD_CANDIDATES=json.dumps([pt for _,pt,j in choices]),HARBOR_BOARD_SHOTS=str(region))
        with (region/'run.log').open('w') as stream:
            q=subprocess.run([exe,str(game),'--schedule','--bends','--survey'],env=env,stdout=stream,stderr=subprocess.STDOUT)
        ls=(region/'run.log').read_text(errors='replace').splitlines()
        for l in ls:
            if l.startswith(('NORMAL WORLD','Stage ','Real resident','PASS: same resident','UNAVAILABLE','FAULT','ACTUAL street witness','No known clear')) or 'failed' in l.lower() and 'assert' in l.lower():print('BOARD '+str(node)+' '+l,flush=True)
        for l in reversed(ls):
            if l.startswith('Final diagnostic '):
                d=json.loads(l.split('Final diagnostic ',1)[1]);print('BOARD final',node,'official coaches',origins[node],'scheduled trips/arrived/boarded',d['scheduledTrips'],d['scheduledArrivals'],d['scheduledBoarded'],'open windows',d['qualifiedEarlyBoardWindowSamples'],'waiting target samples',d['qualifyingWaitSamples'],flush=True);break
        return node,q.returncode
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:outcomes=dict(pool.map(run,sorted(origins)))
    print('All grounded observers:',len(origins),'native result codes:',outcomes,flush=True)
    # A compact review artifact, not full raw render dumps. All completed and
    # partial physical stage photographs are labelled by actor/coach & anchor.
    dest=out/'compact';dest.mkdir(exist_ok=True)
    for k in sorted(origins):
        imgs=sorted((out/str(k)).glob('*.jpg'));cols=2
        if not imgs:continue
        tile=Image.new('RGB',(800,249*((len(imgs)+1)//2)),(19,23,29));draw=ImageDraw.Draw(tile)
        for i,file in enumerate(imgs):
            with Image.open(file) as im: p=im.convert('RGB');p.thumbnail((398,224));x=(i%2)*400;y=(i//2)*249;tile.paste(p,(x,y));draw.text((x+3,y+226),file.stem,fill='white')
        tile.save(dest/(str(k)+'-real-steps.jpg'),quality=80,optimize=True)
    assert sum(i.stat().st_size for i in dest.glob('*.jpg'))<4*1024*1024
    if any(c not in (0,2,3) for c in outcomes.values()):return 1
    return 0 if 0 in outcomes.values() else 2
if __name__=='__main__':raise SystemExit(main(*sys.argv[1:]))
