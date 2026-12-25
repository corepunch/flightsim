#!/usr/bin/env python3
"""QA-only: stamp/sign the reviewed isolated Harbor perf-check bundle, never deploy.

Default prints a receipt only. This file must be run in the dedicated, clean
QA revision, not a shipping/user checkout. Explicit --sign-only is required
for local signing; no profile creation, remote install, launch or upload.
"""
import argparse
import ast
import hashlib
import importlib.util
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import tempfile

BUNDLE = 'com.corepunch.harbor.perfcheck'
ROOT = Path(__file__).resolve().parents[3]


def require(c, message):
    if not c: raise ValueError(message)


def sha_file(path):
    require(path.is_file() and not path.is_symlink(), 'Missing or nonregular runtime map resource')
    h=hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024*1024),b''): h.update(chunk)
    return h.hexdigest()


def runtime_names(root):
    # The current reviewed cooker is the runtime allowlist, not a stale
    # hardcoded list from a previous map revision. Parse literals, no cook.
    source=ast.parse((root/'plugins/city/tools/prepare_cities.py').read_text())
    out={}
    for node in source.body:
        if isinstance(node,ast.Assign):
            for k in node.targets:
                if isinstance(k,ast.Name) and k.id in ('FILES','OPTIONAL_RUNTIME_FILES'):
                    out[k.id]=tuple(ast.literal_eval(node.value))
    require(set(out)=={'FILES','OPTIONAL_RUNTIME_FILES'},'Cannot identify current exact cooker runtime allowlist')
    names=out['FILES']+out['OPTIONAL_RUNTIME_FILES']
    require(len(names)==len(set(names)) and all(isinstance(n,str) and Path(n).name==n and n not in ('.','..') for n in names),'Invalid map runtime allowlist')
    return out['FILES'],out['OPTIONAL_RUNTIME_FILES']


def receipt(root, map_dir):
    mandatory,optional=runtime_names(root)
    names=tuple(mandatory)+tuple(n for n in optional if (map_dir/n).is_file())
    values={n:sha_file(map_dir/n) for n in names}
    require(all(n in values for n in ('routes.json','world.bin','traffic.bin','activity.json')),'Incomplete reviewed map runtime')
    return hashlib.sha256(json.dumps(values,sort_keys=True,separators=(',',':')).encode()).hexdigest()


def git(*args):
    return subprocess.check_output(['git','-C',str(ROOT),*args],text=True).strip()


def run(a):
    require(re.fullmatch(r'[a-f0-9]{40}',a.revision) and git('rev-parse','HEAD')==a.revision,'Unexpected exact reviewed QA source revision')
    if subprocess.run(['git','-C',str(ROOT),'symbolic-ref','-q','HEAD'],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode==0:
        raise ValueError('Refuse signing in an active branch; check out the reviewed QA commit in an isolated detached worktree')
    require(not git('status','--porcelain','--untracked-files=no'),'Source has tracked modifications')
    require((ROOT/'games/harbor-district/tests/HDeviceDrive.h').is_file(),'Dedicated fixture not present')
    family,sdk,support=('iOS','iphoneos','iPhoneOS') if a.platform=='iOS' else ('tvOS','appletvos','AppleTVOS')
    expected=ROOT/'build'/family/(sdk+'-arm64')/'HarborDistrict/HarborDistrict.app'
    app=a.app.resolve();require(app==expected.resolve() and app.is_dir() and ROOT in app.parents,'Not the exact isolated unsigned Harbor build path')
    game=json.loads((ROOT/'games/harbor-district/game.json').read_text());require(game.get('developmentOnly') is True,'Not a development-only game')
    info=app/'Info.plist';d=plistlib.loads(info.read_bytes())
    require(d.get('FSDefaultGame')=='HarborDistrict' and d.get('CFBundleExecutable')=='KestrelFrontier' and
            (app/'KestrelFrontier').is_file() and d.get('CFBundleIdentifier') in ('com.corepunch.harbor-prototype',BUNDLE) and
            d.get('CFBundleSupportedPlatforms')==[support],'Unexpected target/platform/product identity')
    raw=ROOT/'games/harbor-district/data/maps/smena';bundled=app/'games/harbor-district/data/maps/smena'
    cooked=receipt(ROOT,raw);require(cooked==a.map_receipt==receipt(ROOT,bundled),'Build/staged map differs from exact rehearsed runtime receipt')
    spec=importlib.util.spec_from_file_location('checked_device_signing',ROOT/'tools/deploy-ios.py')
    mod=importlib.util.module_from_spec(spec);spec.loader.exec_module(mod)
    profile,identity,ent=mod.signing_profile(BUNDLE,a.device_udid,a.platform)
    require(ent['application-identifier'].endswith('.'+BUNDLE) and ent['get-task-allow'] is True,'Dedicated development profile mismatch')
    print(json.dumps({'build':a.revision,'mapReceipt':cooked,'platform':a.platform,'bundleID':BUNDLE,'profileCoverage':True,'drawCaptureBundle':a.draw_capture_bundle,'action':'local-sign-only' if a.sign_only else 'read-only-preflight'},sort_keys=True))
    if not a.sign_only:return
    d.update(CFBundleIdentifier=BUNDLE,CFBundleName='Harbor Perf Check',CFBundleDisplayName='Harbor Perf Check',HarborProfileBuild=a.revision,HarborProfileMapReceipt=cooked)
    if a.draw_capture_bundle:d['MetalCaptureEnabled']=True
    else:d.pop('MetalCaptureEnabled',None)
    info.write_bytes(plistlib.dumps(d));shutil.copyfile(profile,app/'embedded.mobileprovision')
    with tempfile.TemporaryDirectory() as t:
        p=Path(t)/'dedicated-entitlements.plist';p.write_bytes(plistlib.dumps(ent))
        subprocess.run(['codesign','--force','--sign',identity,'--entitlements',str(p),'--generate-entitlement-der',str(app)],check=True)
    subprocess.run(['codesign','--verify','--strict',str(app)],check=True)
    print('Local development signature verified. No installation or launch.')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--revision',required=True);p.add_argument('--map-receipt',required=True);p.add_argument('--device-udid',required=True);p.add_argument('--platform',required=True,choices=('iOS','tvOS'));p.add_argument('--app',required=True,type=Path);p.add_argument('--sign-only',action='store_true');p.add_argument('--draw-capture-bundle',action='store_true',help='Separate diagnostic capture only; never sustained timing');a=p.parse_args()
    require(re.fullmatch(r'[a-f0-9]{64}',a.map_receipt),'Expected exact map SHA-256 receipt');run(a)
