#!/usr/bin/env python3
"""Replay original Scener relief authoring into checked portable Wavefront.

Only this source interchange is checked into art; Quake3 embeds its exact
geometry in lobby.bsp. No generated model or material is loaded at runtime.
"""
import argparse,hashlib,json,math,subprocess,sys,tempfile
from pathlib import Path
GAME=Path(__file__).resolve().parents[1]
REPO=GAME.parents[1];sys.path.insert(0,str(REPO/'tools/bsp'))
from static_model_obj import read_obj
ROOT=GAME/'art/scener';OUT=ROOT/'cooked'
MODELS=('MeridianSunburst','MeridianHarborRelief')
# Exact original Scener palette identities (RGB) to already shipped art.
ROLES={'m_413025_s8':'wood_dark','m_a17840_s8':'brass','m_c4baa6_s8':'cream'}
def digest(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def validate(p):
    v,t,n,g=read_obj(p)
    if set(g)!=set(ROLES.values()):raise ValueError(f'{p}: unexpected materials')
    bounds=[[min(q[i]for q in v)for i in range(3)],[max(q[i]for q in v)for i in range(3)]]
    if bounds[0][2]<-.025 or not .09<bounds[1][2]<.14 or any(abs(bounds[0][i]+bounds[1][i])>.002 for i in (0,1)):raise ValueError(f'{p}: invalid wall relief bounds {bounds}')
    count=0
    for faces in g.values():
        for f in faces:
            a,b,c=(v[i[0]]for i in f);u=[b[i]-a[i]for i in range(3)];w=[c[i]-a[i]for i in range(3)]
            cross=(u[1]*w[2]-u[2]*w[1],u[2]*w[0]-u[0]*w[2],u[0]*w[1]-u[1]*w[0]);
            if sum(q*q for q in cross)<1e-14:raise ValueError(f'{p}: degenerate relief triangle')
            count+=1
    if not 200<count<700:raise ValueError(f'{p}: unbounded or flat model {count}')
    return {'triangles':count,'bounds':bounds,'roles':sorted(g)}
def export(scener):
    OUT.mkdir(exist_ok=True);receipt={}
    with tempfile.TemporaryDirectory() as tmp:
        for model in MODELS:
            source=ROOT/(model+'.blk');raw=Path(tmp)/(model+'.obj');target=OUT/(model+'.obj')
            check=json.loads(subprocess.check_output([scener,'--check',str(source),'--json'],text=True))
            if check['errors'] or check['warnings'] or check['issues']:raise ValueError(check)
            subprocess.run([scener,'--export',str(raw),str(source)],check=True)
            rows=[]
            for line in raw.read_text().splitlines():
                if line.startswith('# Scener '):line=f'# Original Scener {source.name}, metres, Y up'
                elif line.startswith('mtllib '):continue  # roles supplied by shared Q3 cooker
                elif line.startswith('usemtl '):line='usemtl '+ROLES[line.split()[1]]
                rows.append(line)
            target.write_text('\n'.join(rows)+'\n')
            receipt[model]={'sourceSHA256':digest(source),'exportSHA256':digest(target),'scenerObjects':check['objects'],**validate(target)}
    (OUT/'meridian-wall-art.json').write_text(json.dumps(receipt,sort_keys=True,indent=2)+'\n')
def check():
    receipt=json.loads((OUT/'meridian-wall-art.json').read_text())
    if set(receipt)!=set(MODELS):raise ValueError('incomplete wall art export')
    for model,row in receipt.items():
        src=ROOT/(model+'.blk');obj=OUT/(model+'.obj')
        if digest(src)!=row['sourceSHA256'] or digest(obj)!=row['exportSHA256'] or validate(obj)!={k:row[k]for k in ('triangles','bounds','roles')}:raise ValueError(f'{model}: stale Scener export')
    return receipt
if __name__=='__main__':
    ap=argparse.ArgumentParser(description=__doc__);ap.add_argument('--scener',default='scener');ap.add_argument('--check',action='store_true');args=ap.parse_args()
    if not args.check:export(args.scener)
    print(json.dumps(check(),sort_keys=True))
