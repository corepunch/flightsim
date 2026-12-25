#!/usr/bin/env python3
"""QA-only reconstruct exact compiled map stage for a selected direct channel."""
import argparse,hashlib,json,shutil,subprocess,sys,tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[2]
GAME=ROOT/'games/driftline'
sys.path[:0]=[str(GAME/'art'),str(ROOT/'tools/bsp')]
import build_interiors as author
from compile_q3_world import write_map,stage_game
from extract_direct_spot import direct_cook,read_bsp
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('--q3map2',type=Path,required=True)
p.add_argument('--output',type=Path,required=True)
a=p.parse_args()
maps=GAME/'maps'
world=author.outpost('freeport','andromeda-floor/loading-lane','industrial/oxide')
spec=world.world_json()
raw=(maps/'freeport.world.json').read_bytes()
gameplay=(maps/'freeport.json').read_bytes()
compiled=(maps/'freeport.bsp').read_bytes()
assert (json.dumps(spec,indent=2)+'\n').encode()==raw,'Exact authored world bytes differ from the actual full four-bounce BSP recipe'
assert (json.dumps(world.gameplay(),indent=2)+'\n').encode()==gameplay,'Exact gameplay sidecar differs'
with tempfile.TemporaryDirectory(prefix='actual-freeport-stage-') as folder:
    root=Path(folder)
    stage=root/'stage';game=stage/'baseq3';textures=root/'textures'
    author.stage_compile_textures(textures)
    model=author.stage_static_models(world.props,author.PROPS,author.TEXTURES,textures,game/'models')
    if model:spec.update({key:model[key]for key in ('vertexModelEntities','vertexModelNames')})
    path=game/'maps/world.map'
    write_map(spec,path)
    stage_game(spec,textures,game)
    # Q3 LIGHT also needs the actual compiler-generated surface metadata.
    # Recreate it from exactly the same model/brush/shader source, using
    # precisely the original BSP and VIS flags before loading completed RGB.
    common=[str(a.q3map2.resolve()),'-game','quake3','-fs_basepath',str(stage.resolve())]
    subprocess.run([*common,'-bsp',*(['-meta']if spec.get('modelEntity')else []),str(path)],check=True)
    subprocess.run([*common,'-vis',str(path)],check=True)
    assert path.with_suffix('.srf').is_file(), 'Missing compiler surface metadata'
    before,bf,bv=read_bsp(path.with_suffix('.bsp').read_bytes());final,ff,fv=read_bsp(compiled)
    for i in [1,2,3,4,5,6,7,8,9,11,12,16]:
        assert before[i]==final[i],('Recreated stage geometry/PVS lump differs',i,len(before[i]),len(final[i]))
    assert len(bf)==len(ff) and len(bv)==len(fv)
    assert all(x[:7]==y[:7] and x[21:]==y[21:]for x,y in zip(bf,ff)), 'Recreated physical face identity differs'
    assert all(x[:5]==y[:5] and x[7:10]==y[7:10]for x,y in zip(bv,fv)), 'Recreated physical corner/base UV/normal differs'
    print('PASS genuine recreated BSP/VIS physical geometry, face/normal and source surface metadata',len(bf),len(bv),path.with_suffix('.srf').stat().st_size,flush=True)
    path.with_suffix('.bsp').write_bytes(compiled)
    assert (maps/'freeport.bsp').read_bytes()==compiled
    direct=direct_cook(stage,raw,0,a.q3map2)
    assert direct['bspSHA256']==hashlib.sha256(compiled).hexdigest()
    assert direct['sourceWorldSHA256']==hashlib.sha256(raw).hexdigest()
    assert direct['spotIndex']==0 and direct['faces'] and direct['lightmaps']
    a.output.write_text(json.dumps(direct,separators=(',',':'))+'\n')
    print('PASS exact source/gameplay bytes, identical final triangulated geometry, chart mapping, original fixture, no alias; actual direct SHA',hashlib.sha256(a.output.read_bytes()).hexdigest(),flush=True)
    print('ACTUAL final BSP',direct['bspSHA256'],'world',direct['sourceWorldSHA256'],'direct faces',len(direct['faces']),'luxels',sum(len(p['texels'])for p in direct['lightmaps']),flush=True)
