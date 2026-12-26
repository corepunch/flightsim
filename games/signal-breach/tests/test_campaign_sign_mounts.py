"""Campaign text is a direct wall decal, never a floating sign or panel."""
import json,math
from pathlib import Path
from test_cold_return_bsp import Compiled
BASE=Path(__file__).resolve().parents[1]
def inspect(folder):
    bsp=Compiled(folder/(folder.name+'.bsp'))
    field=json.loads((folder/'battlefield.json').read_text())
    # Ignore the sky enclosure and invisible collision shapes: require a
    # genuine drawn structural surface behind the entire visible lettering.
    solids=[b for name,b in bsp.solid if name not in ('depot/_sky','depot/_solidclip')]
    def solid(p):return any(all(a-.002<=v<=B+.002 for a,v,B in zip(box[:3],p,box[3:])) for box in solids)
    if folder.name=='outer-habitat':
        names={row[0].removeprefix('habitat-') for row in field['signs']}
        assert names=={'arrival','isolation','promenade','cistern','coupler','reserve','air','shelter'}
    for name,x,y,z,width,height,heading in field['signs']:
        nx,nz=math.sin(heading),math.cos(heading);tx,tz=math.cos(heading),-math.sin(heading)
        for k in range(17):
            u=width*(k/16-.5)
            for v in (-height*.5,0,height*.5):
                X,Y,Z=x+tx*u,y+v,z+tz*u
                assert solid((X-.06*nx,Y,Z-.06*nz)),(folder.name,name,'unbacked wall text',u,v)
                assert not solid((X+.015*nx,Y,Z+.015*nz)),(folder.name,name,'text front is in solid',u,v)
    print(f'{folder.name}: {len(field["signs"])} backed, unobstructed real BSP wall decals')
if __name__=='__main__':
    levels=json.loads((BASE/'environment/levels.json').read_text())['levels'][2:]
    for row in levels:inspect(BASE/'environment'/row['id'])
