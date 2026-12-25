"""Cooked-content audit and complete portable tactical simulations, including real WT volumes.

The compile fixture only decodes the exact package into C. Game orders use unmodified
shared grid, combat, held arrivals and trigger kernels. Time-to-think is never inferred.
"""
import argparse,hashlib,json,os,struct,subprocess,tempfile
from pathlib import Path
BASE=Path(__file__).resolve().parents[1];ROOT=BASE.parents[1]
def v(row):return '{'+','.join(str(e) for e in row)+'}'
def fixture(path):
    side=json.loads((path/'battlefield.json').read_text());g=side['tactics']
    events=json.loads((path/'world-events.json').read_text())
    bsp=(path/(path.name+'.bsp')).read_bytes();assert bsp[:8]==b'IBSP'+struct.pack('<i',46)
    assert hashlib.sha256(bsp).hexdigest()==side['bspSHA256']
    lumps=[struct.unpack_from('<ii',bsp,8+i*8) for i in range(17)]
    assert all(0<=o<=len(bsp) and 0<=n<=len(bsp)-o for o,n in lumps)
    assert lumps[14][1]>=49152 and lumps[16][1]>8 and lumps[13][1]>0
    cm=[tuple(u[:3]) for u in g['units']];assert len(cm)==len(set(cm))
    waves={w['name']:sum(1<<cm.index(tuple(c)) for c in g['encounters'][w['encounter']]) for w in events['waves']}
    held=sum(waves.values())
    targets={t['id']:sum(waves[a['spawn']] for a in t['actions']) for t in events['targets']}
    cells=g['tiles'];assert len(cells)==g['width']*g['height'] and len(cells)==len(g['edges'])
    for c in cm+list(map(tuple,g['destinations'])):assert cells[c[0]+g['width']*c[1]] in '.E'
    kinds={'visit':0,'rally':1,'secure':2,'extract':0,'use':3}
    starts=[]
    for i,r in enumerate(g['units']):
        key=g['roles'][i];role='Breach'+key.capitalize()+'Role' if key else 'BreachSentryRole'
        starts.append('{.cell='+v(r[:3])+f',.enemy={r[3]},.role={role},.hp=5,.ap='+('0}' if r[3] else '4}'))
    start=','.join(starts);dest=','.join(map(v,g['destinations']))
    objective=','.join(v([kinds[x['kind']],x.get('target',0)]) for x in g['objectives'])
    vols=','.join('{.bounds={'+v(row['minMM'])+','+v(row['maxMM'])+'},.id=%d,.target=%d,.teams=1,.once=true}'%(row['id'],row['target']) for row in events['volumes'])
    return f"""
static const char tiles[]={json.dumps(cells)};
static const uint8_t edges[]={v(g['edges'])};
static BreachTacticsMap map={{.width={g['width']},.height={g['height']},.levels=1,.tiles=tiles,.edgeMask=edges,.corporal={g['corporal']},.originX={g['origin'][0]},.originZ={g['origin'][1]},
.unitCount={len(cm)},.starts={{{start}}},.exit={v(g['exit'])},.destinations={{{dest}}},.destinationCount={len(g['destinations'])},
.requireExtraction=true,.heldUnits={held},.objectives={{{objective}}},.telegraphArrivals=true}};
static const WTVolume vols[]={{{vols}}};
static const uint32_t ids[]={v(sorted(targets))};
static const uint16_t waves[]={v(waves.values())},plan[]={v([0]+[targets[t] for t in sorted(targets)])};
"""
def main():
    p=argparse.ArgumentParser();p.add_argument('ids',nargs='*');p.add_argument('--seeds',type=int,default=3);args=p.parse_args()
    levels=json.loads((BASE/'environment/levels.json').read_text())['levels'][2:]
    assert [row["id"] for row in levels]==["freight-transfer"]
    with tempfile.TemporaryDirectory() as work:
        binary=Path(work)/'rules'
        subprocess.run([os.environ.get('CC','cc'),'-O2','-x','c',str(BASE/'tests/CampaignRules.c'),
                        str(BASE/'game/BreachTactics.m'),str(ROOT/'plugins/grid/game/Grid.m'),'-lm','-o',str(binary)],check=True)
        subprocess.run([str(binary)],check=True)
    for d in levels:
        id=d['id']
        if args.ids and id not in args.ids:continue
        with tempfile.TemporaryDirectory() as work:
            dest=Path(work);(dest/'CampaignFixture.h').write_text(fixture(BASE/'environment'/id))
            subprocess.run([os.environ.get('CC','cc'),'-O2','-x','c','-I',work,'-I',str(ROOT/'plugins/world-triggers'),
              str(BASE/'tests/CampaignPlay.c'),str(BASE/'game/BreachTactics.m'),str(ROOT/'plugins/grid/game/Grid.m'),
              str(ROOT/'plugins/world-triggers/game/WorldTriggers.c'),'-lm','-o',str(dest/'witness')],check=True)
            print(id,flush=True)
            subprocess.run([str(dest/'witness'),str(args.seeds)],check=True)
if __name__=='__main__':main()
