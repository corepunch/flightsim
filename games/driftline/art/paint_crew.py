#!/usr/bin/env python3
"""Cook original, UV-aligned Driftline flightdeck crew into a fresh output directory.

The body geometry/UV and cloth photographs are versioned source inputs. A
local, explicitly authorized Mixamo cache is required; the tool never pulls
or ships any raw third-party rig or motion library. See crew/SOURCES.md.
"""
from pathlib import Path
import argparse, hashlib, json, os, shutil, subprocess, sys, tempfile

ROOT = Path(__file__).resolve().parents[3]
ART = Path(__file__).resolve().parent / 'crew'
MODELS = {'player':'966ed7fdef4c0bf70401f5567df7b0b2148c0c5b', 'street':'52eb8ba58909e522b7606a4da0de48d2748987ef', 'woman':'0c5fc194217857b732809fd6cbde9bb2cb2a9b31', 'hoodie':'0b8f71ac35840662aa2fb47fdb869dc71f365402', 'local':'9a2c5d697a1e7209d64af48f3710033f26a11174'}
TAKES = {'idle':'idle-male','walk':'walk-male','run':'run-male','idle-female':'idle-female','walk-female':'walk','run-female':'run-female'}


def run(source_root, cache, out):
    if out == ROOT or ROOT in out.parents:
        raise SystemExit('Cook workspace must be outside this public source checkout')
    if out.exists(): raise SystemExit('Refusing to overwrite an existing wardrobe; cook into a fresh directory, then replace the obsolete staged pack.')
    people = source_root / 'games/harbor-district/data/people'
    source = json.loads((source_root/'games/harbor-district/tools/characters/mixamo/sources.json').read_text())
    if source['revision'] != '6f8c6a0fc730ad67c0a6f2c45b56875485bfb390': raise SystemExit('Mixamo provenance revision changed; re-audit the motion source.')
    for key in TAKES.values():
        entry=source['takes'][key]; f=cache/entry['file']
        assert f.parent == cache and f.is_file() and hashlib.sha256(f.read_bytes()).hexdigest()==entry['sha256'], f'Missing or changed authorized take {key}'
    for key, blob in MODELS.items():
        data=(people/f'{key}.usdz').read_bytes(); assert hashlib.sha1(f'blob {len(data)}\0'.encode()+data).hexdigest()==blob, f'Re-audit body/UV source before cooking {key}'
    with tempfile.TemporaryDirectory(prefix='driftline-original-crew') as td:
        t=Path(td); photos=t/'suits'; rig=t/'independent'; env=os.environ.copy(); env.update(CREW_SOURCE_ROOT=str(source_root),CREW_OUTPUT=str(photos),CREW_PHOTOS=str(photos),CREW_RIG_OUT=str(rig),CREW_MIXAMO_CACHE=str(cache))
        for step in ('cook.py','flight_boots.py','flightdeck_rig.py'):
            subprocess.run([sys.executable,str(ART/step)],env=env,check=True)
        audit=json.loads((rig/'rig-audit.json').read_text()); assert audit['joints']==22 and len(audit['clips'])==6
        out.mkdir(parents=True,exist_ok=False)
        for key in MODELS: shutil.copyfile(rig/key/f'{key}.usdz',out/f'{key}.usdz')
        for key in TAKES: shutil.copyfile(rig/f'{key}.usdz',out/f'{key}.usdz')
        manifest=json.loads((ART.parent.parent/'data/people/motions.json').read_text())
        for family in manifest['families'].values():
            for gait in family.values():
                if 'metresPerSecond' in gait: gait['metresPerSecond']=audit['clips'][gait['take']]['stanceSpeed_m_s']
        (out/'motions.json').write_text(json.dumps(manifest,indent=2)+'\n')
        files={p.name:{'bytes':p.stat().st_size,'sha256':hashlib.sha256(p.read_bytes()).hexdigest()} for p in sorted(out.iterdir())}
        audit['products']=files
        (out.parent/f'{out.name}-audit.json').write_text(json.dumps(audit,indent=2)+'\n')
        print(f'{len(files)} production files, {sum(m["bytes"] for m in files.values())} bytes; private raw takes were not copied.')

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source-root',type=Path,required=True,help='explicit owner-authorized working source tree containing the original body UVs and CC0 materials')
    parser.add_argument('--mixamo-cache',type=Path,required=True,help='authorized local cache from the exact project sources.json revision')
    parser.add_argument('--output',type=Path,required=True,help='fresh production people directory, no overwrite')
    args=parser.parse_args();run(args.source_root.expanduser().resolve(),args.mixamo_cache.expanduser().resolve(),args.output.expanduser().resolve())
