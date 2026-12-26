"""Cooked-content audit and complete portable tactical simulations, including real WT volumes.

The compile fixture only decodes the exact package into C. Game orders use unmodified
shared grid, combat, held arrivals and trigger kernels. Time-to-think is never inferred.
"""
import argparse,hashlib,json,os,struct,subprocess,tempfile
from test_cold_return_bsp import Compiled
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
    targets={t['id']:sum(waves[a['spawn']] for a in t['actions'] if 'spawn' in a) for t in events['targets']}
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
    terrain=g.get('elevation');terrain_decl='static const uint8_t elevation[]='+v(terrain)+';' if terrain else ''
    terrain_init='.elevation=elevation,' if terrain else ''
    door_decl=''
    if events['doors'] and path.name=='outer-habitat':
        [door]=events['doors']
        x,z,nx,nz,half=side['route']['gates'][door['gate']]
        hx=(half*1000 if nz else door['depthMM']/2)
        hz=(half*1000 if nx else door['depthMM']/2)
        lo=[round(x*1000-hx),door['baseMM'],round(z*1000-hz)]
        hi=[round(x*1000+hx),door['baseMM']+door['heightMM'],round(z*1000+hz)]
        [target]=[t['id'] for t in events['targets'] if {'open':door['name']} in t['actions']]
        door_decl=(f'#define HABITAT_DOOR_TARGET {target}\n'
                   f'static const WTMover shelterDoor={{{{{v(lo)},{v(hi)}}},{v(door["travelMM"])},{door["durationTicks"]}}};')
    return f"""
{terrain_decl}
{door_decl}
static const char tiles[]={json.dumps(cells)};
static const uint8_t edges[]={v(g['edges'])};
static BreachTacticsMap map={{.width={g['width']},.height={g['height']},.levels=1,.tiles=tiles,.edgeMask=edges,{terrain_init}.corporal={g['corporal']},.originX={g['origin'][0]},.originZ={g['origin'][1]},
.unitCount={len(cm)},.starts={{{start}}},.exit={v(g['exit'])},.destinations={{{dest}}},.destinationCount={len(g['destinations'])},
.requireExtraction=true,.heldUnits={held},.objectives={{{objective}}},.telegraphArrivals=true}};
static const WTVolume vols[]={{{vols}}};
static const uint32_t ids[]={v(sorted(targets))};
static const uint16_t waves[]={v(waves.values())},plan[]={v([0]+[targets[t] for t in sorted(targets)])};
"""
def play(path,seeds,trace=False,optional_west=False,archive_cold=False,vector_service=False,habitat_water=False):
    """Use one exact fixture compiler for ordinary plays, lighting pairs and the voluntary Thermal reserve."""
    with tempfile.TemporaryDirectory() as work:
        dest=Path(work);(dest/'CampaignFixture.h').write_text(fixture(path))
        flags=[]
        roles=json.loads((BASE/'config/balance.json').read_text())['enemies']
        g=json.loads((path/'battlefield.json').read_text())['tactics']
        if optional_west:
            assert path.name=='thermal-plant' and not trace
            event=json.loads((path/'world-events.json').read_text())
            reserve=next(w for w in event['waves'] if w['name']=='duct-g')
            [mouth]=g['encounters'][reserve['encounter']]
            unit=next(i for i,row in enumerate(g['units']) if row[:3]==mouth and row[3])
            assert mouth==[5,28,0] and g['tiles'][28*g['width']+8] in '.E'
            with (dest/'CampaignFixture.h').open('a') as f:
                f.write(f'\n#define WEST_GOAL {{8,28,0}}\n#define WEST_SLOT {unit}\n')
        if any(roles[name]['side']>1 for name in g['roles'] if name):
            bsp=Compiled(path/(path.name+'.bsp'))
            solids=[]
            for _,(x,y,z,X,Y,Z) in bsp.solid:
                if Y<.02 or y>1.82+8*.15:continue
                solids.append('{{%d,%d,%d},{%d,%d,%d}}'%tuple(round(v*1000) for v in (x,y,z,X,Y,Z)))
            (dest/'CampaignSolidFixture.h').write_text('static const WTBox solids[]={'+','.join(solids)+'};\n')
            flags=['-DCAMPAIGN_PHYSICAL_HULL']
        if path.name=='vector-control':
            flags.append('-DCAMPAIGN_VECTOR')
        if path.name=='outer-habitat':
            flags.append('-DCAMPAIGN_HABITAT')
        if habitat_water:
            assert path.name=='outer-habitat' and not trace
            flags.append('-DCAMPAIGN_HABITAT_WATER')
        if vector_service:
            assert path.name=='vector-control' and not trace
            flags.append('-DCAMPAIGN_VECTOR_SERVICE')
        if archive_cold:
            assert path.name=='memory-archive' and not trace and not optional_west
            flags.append('-DCAMPAIGN_ARCHIVE_COLD')
        source=BASE/'tests'/('OptionalWestPlay.c' if optional_west else 'CampaignPlay.c')
        if trace:
            source=dest/'trace.c'
            source.write_text('#include "BreachReplayTrace.h"\n#include "CampaignPlay.c"\n')
        subprocess.run([os.environ.get('CC','cc'),'-O2','-x','c',*flags,'-I',work,'-I',str(BASE/'tests'),'-I',str(BASE/'game'),
          '-I',str(ROOT/'plugins/world-triggers'),str(source),str(BASE/'game/BreachTactics.m'),
          str(ROOT/'plugins/grid/game/Grid.m'),str(ROOT/'plugins/world-triggers/game/WorldTriggers.c'),
          str(ROOT/'plugins/world-triggers/game/WorldMovers.c'),'-lm','-o',str(dest/'witness')],check=True)
        if trace:return subprocess.check_output([str(dest/'witness'),str(seeds)])
        subprocess.run([str(dest/'witness'),str(seeds)],check=True)
def main():
    p=argparse.ArgumentParser()
    p.add_argument('ids',nargs='*')
    p.add_argument('--seeds',type=int,default=3)
    p.add_argument('--optional-west',action='store_true',help='Independent voluntary compressor-room route, release, grace and full win')
    p.add_argument('--archive-cold',action='store_true',help='Independent voluntary real recessed cold aisle route and full win')
    p.add_argument('--vector-service',action='store_true',help='Use the real service spine before mustering at the interchange')
    p.add_argument('--habitat-water',action='store_true',help='Use the lower water-service bypass to the habitat coupler')
    p.add_argument('--compare',type=Path,help='Exact paired package of one selected mission; compare every resolved play record')
    args=p.parse_args()
    levels=json.loads((BASE/'environment/levels.json').read_text())['levels'][2:]
    assert [row["id"] for row in levels]==["freight-transfer","thermal-plant","flooded-maintenance","quarantine-infirmary","memory-archive","vector-control","outer-habitat"]
    if args.optional_west and (args.ids!=['thermal-plant'] or args.compare):p.error('Select only thermal-plant for the independent optional route')
    if args.archive_cold and (args.ids!=['memory-archive'] or args.compare or args.optional_west):p.error('Select only memory-archive for the independent cold aisle route')
    if args.vector_service and (args.ids!=['vector-control'] or args.compare or args.optional_west or args.archive_cold):p.error('Select only vector-control for the independent service route')
    if args.habitat_water and (args.ids!=['outer-habitat'] or args.compare or args.optional_west or args.archive_cold or args.vector_service):p.error('Select only outer-habitat for the independent water-service route')
    if args.compare and (len(args.ids)!=1 or args.compare.name!=args.ids[0]):p.error('A paired package must have the selected mission identifier as its folder name')
    with tempfile.TemporaryDirectory() as work:
        binary=Path(work)/'rules'
        subprocess.run([os.environ.get('CC','cc'),'-O2','-x','c',str(BASE/'tests/CampaignRules.c'),
                        str(BASE/'game/BreachTactics.m'),str(ROOT/'plugins/grid/game/Grid.m'),'-lm','-o',str(binary)],check=True)
        subprocess.run([str(binary)],check=True)
    for d in levels:
        id=d['id']
        if args.ids and id not in args.ids:continue
        print(id,flush=True)
        folder=BASE/'environment'/id
        if args.compare:
            a,b=play(args.compare,args.seeds,True),play(folder,args.seeds,True)
            assert a==b,'Accepted state/action replays changed across paired packages'
            print(f'{len(a.splitlines())} identical complete replay records, SHA256 {hashlib.sha256(a).hexdigest()}')
        else:play(folder,args.seeds,optional_west=args.optional_west,archive_cold=args.archive_cold,vector_service=args.vector_service,habitat_water=args.habitat_water)
if __name__=='__main__':main()
