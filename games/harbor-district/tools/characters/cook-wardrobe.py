"""Export the basemesh wardrobe and its animation clips as standalone USDZs."""
import argparse
import json
from pathlib import Path
import tempfile

import bind_wardrobe
from wardrobe_rig import Rig
from wardrobe_actions import punch_clip
import mixamo_motion
import cast_design
from stock_atlases import native_atlas
import original_doors
import usd_format as usd


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--basemesh',required=True,type=Path)
    parser.add_argument('--vehicles',type=Path,default=Path(__file__).resolve().parents[2]/'data/vehicles',
                        help='Actual cooked Harbor vehicle art and fitted cabin attachments.')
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
                size = 512
                mesh = bind_wardrobe.make(model,number,rig,size,Path(work),appearance=look,
                                           joined_shoes=args.joined_shoes,merged_hands=args.merged_hands)
                # Lay out UVs at the canonical authoring scale; do not let an integer
                # half-scale collapse the existing padding or sole swatches.
                body = Path(work)/'Body.jpg'
                if look != 'player': body.write_bytes(native_atlas(body.read_bytes()))
                usd.cook(rig.usd(mesh=mesh,double_sided=True),look+'.usdz',out,body)
    manifest = dict(idle='idle',jump='jump',female={'idle':'idle-female'},cast=cast_design.manifest())
    for name in mixamo_motion.TAKES:
        clip,positions,soles = mixamo_motion.transfer(rig,name,details=True)
        usd.cook(rig.usd(clip=clip),name+'.usdz',out)
        if name in mixamo_motion.MOVEMENT:
            family,gait=mixamo_motion.MOVEMENT[name]
            target=manifest if family=='male' else manifest['female']
            target[gait]=mixamo_motion.movement(rig,name,positions,soles)
    usd.cook(rig.usd(clip=punch_clip(rig)),'punch.usdz',out)
    (out/'motions.json').write_text(json.dumps(manifest,indent=2)+'\n')
    # The old SA-derived NPC run is superseded by the one approved male
    # Mixamo run; do not retain the obsolete shipped clip after a recook.
    (out/'run-civi.usdz').unlink(missing_ok=True)
    original_doors.cook(rig,args.vehicles,out)


if __name__ == '__main__':
    main()
