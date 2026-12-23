"""Export the basemesh wardrobe and its animation clips as standalone USDZs."""
import argparse
import json
from pathlib import Path
import runpy
import tempfile

import bind_wardrobe
from wardrobe_rig import Rig
from wardrobe_actions import punch_clip
import civilian_motion
import usd_format as usd


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--basemesh',required=True,type=Path)
    parser.add_argument('--policequest',type=Path,help='Also cook both vehicle entry and exit tracks.')
    parser.add_argument('--motions-only',action='store_true')
    bind_wardrobe.add_mesh_options(parser)
    parser.add_argument('output',type=Path)
    args = parser.parse_args()
    out = args.output.resolve()
    out.mkdir(exist_ok=True,parents=True)
    rig = Rig(args.basemesh)
    if not args.motions_only:
        from garments import basemesh
        model = basemesh()
        for look,number in bind_wardrobe.CAST.items():
            with tempfile.TemporaryDirectory() as work:
                size = 1024 if look == 'player' else 512
                mesh = bind_wardrobe.make(model,number,rig,size,Path(work),
                                           joined_shoes=args.joined_shoes,merged_hands=args.merged_hands)
                usd.cook(rig.usd(mesh=mesh,double_sided=True),look+'.usdz',out,Path(work)/'Body.jpg')
    civilian = {name:civilian_motion.poses(rig,name) for name in civilian_motion.TAKES}
    for name,world in civilian.items():
        clip = civilian_motion.clip(rig,world,name)
        usd.cook(rig.usd(clip=clip),name+'.usdz',out)
    usd.cook(rig.usd(clip=punch_clip(rig)),'punch.usdz',out)
    manifest = dict(idle='idle',jump='jump')
    for slot in ('walk','run','run-civi'):
        manifest[slot] = civilian_motion.movement(civilian[slot],rig,slot)
    (out/'motions.json').write_text(json.dumps(manifest,indent=2)+'\n')
    if args.policequest:
        car = runpy.run_path(str(Path(__file__).with_name('cook-car-entry.py')))
        car['cook'](rig,args.policequest,out)


if __name__ == '__main__':
    main()
