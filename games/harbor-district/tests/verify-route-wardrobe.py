"""A recording of two unmodified campaigns on each *unseen* camera, never a screenshot mockup."""
from pathlib import Path
import concurrent.futures,json,os,re,subprocess,sys,stat
from PIL import Image,ImageDraw

game,exe,table,out=map(lambda x:Path(x).resolve(),sys.argv[1:]);out.mkdir(parents=True,exist_ok=True)
assert table.is_file();cfg=json.loads(table.read_text());assert cfg['count']==24893
maps={}
for label in ('original','frozen'):
    m=out/(label+'-map');m.mkdir();maps[label]=m
    for p in game.iterdir():
        if p.name!='routes.json':(m/p.name).symlink_to(p,target_is_directory=p.is_dir())
    obj=json.loads((game/'routes.json').read_text());obj['pedestrians'].pop('wardrobe',None)
    if label=='frozen':obj['pedestrians']['wardrobe']=cfg
    (m/'routes.json').write_text(json.dumps(obj,separators=(',',':')))
expected={'original':{},'frozen':{}}
summary=out/'compact';summary.mkdir();rows={}
rx=re.compile(r'^CASTLIVE \S+ (\d+) identities, motion digest ([0-9a-f]{16}), sampled same-look pair counts (.*)$',re.M)
def observe(k):
    result={}
    for label in ('original','frozen'):
        d=out/f'{label}-{k}';d.mkdir();env=dict(os.environ,HARBOR_TEST_MAP=str(maps[label]),HARBOR_FIXED_HOUR='12');ls=d/'run.log'
        with ls.open('w')as f: subprocess.run([exe,d,str(k),'--photo'],env=env,stdout=f,stderr=subprocess.STDOUT,check=True)
        log=ls.read_text();complete=rx.search(log);assert complete,(k,label,log[-1000:]);act,digest,counts=complete.groups()
        groups=re.findall(r'(?:^| )(6|9|16|24)m=(\d+)/(\d+)',counts);assert len(groups)==4
        near={t:int(n)for t,n in re.findall(r'CASTSHOT \S+ t=(\d+\.\d+) nearby60=(\d+)',log)};assert len(near)==5
        result[label]=dict(identities=int(act),digest=digest,same=[int(n)for _,n,_ in groups],pairs=[int(n)for _,_,n in groups],near=near)
        print('BLIND',k,label,complete[0],flush=True)
    a,b=result.values();assert a['digest']==b['digest'] and a['pairs']==b['pairs'] and a['identities']==b['identities'] and a['near']==b['near'],result
    # Select using ordinary population count ONLY. No image content or outfit score can select the time.
    t=max(a['near'],key=lambda t:(a['near'][t],-float(t)));suffix=int(float(t)+.5);imgs=[]
    for label in ('original','frozen'):
        p=out/f'{label}-{k}'/f'route-hold-{k}-{suffix:03}.png'
        with Image.open(p)as im: tile=im.convert('RGB');tile.thumbnail((680,383));imgs.append(tile.copy())
    board=Image.new('RGB',(1360,416),(23,29,33));draw=ImageDraw.Draw(board)
    for i,im in enumerate(imgs):
        board.paste(im,(i*680,27));draw.text((i*680+4,6),f'{("Original" if i==0 else "Frozen")}  |  unseen camera {k+1}  |  same {t}s, {a["near"][t]} residents within 60m',fill='white')
    board.save(summary/f'actual-matched-camera-{k}.jpg',quality=78,optimize=True)
    return k,result
with concurrent.futures.ThreadPoolExecutor(max_workers=3)as pool: rows=dict(pool.map(observe,range(6)))
regress=[];totals={label:[sum(r[label]['same'][i]for r in rows.values())for i in range(4)]for label in ('original','frozen')}
for k,row in rows.items():
    a,b=row.values()
    for i in [0,1]:
        if b['same'][i]-a['same'][i]>max(50,.2*a['same'][i]):regress.append([k,i])
result=dict(sites=rows,totals=totals,materialRegressions=regress);(summary/'unseen-actual-worlds.json').write_text(json.dumps(result,indent=2));print('BLIND actual close look pairs',totals,'individual material regressions',regress,flush=True)
print('PASS: identical physical motions and cast identities throughout six unseen natural campaigns; no per-frame rerolls.')
if regress or not all(totals['frozen'][j]<totals['original'][j]for j in [0,1]): raise SystemExit(2)
