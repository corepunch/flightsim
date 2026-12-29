"""Verify and stage the owner-local ts_andromeda industrial surfaces."""
import argparse, hashlib, json, os, shutil, subprocess, sys, tempfile, zipfile
from pathlib import Path
import station_surface_roles
from station_surface_roles import native_profile_files, private_registry
ROOT=Path(__file__).resolve().parents[2]
CLEAN=ROOT/'resources/industrial-surfaces'
SOURCE_DIGEST='8d1b7946e961650717fb0776d0750cf157750fce8f243413974173fd2bfc12c1'
ARCHIVE_DIGEST='9cfe53f7e0155381b516549c9fb120d95d4283198f04de9c797a5226f2c7c795'
NAMES=('drift','sluice','cinder','helix','freeport','ship')
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def profile():
    value=os.getenv('FLIGHT_SURFACE_PROFILE','andromeda-wip')
    if value!='andromeda-wip':
        raise ValueError('unknown or disallowed FLIGHT_SURFACE_PROFILE: only ts_andromeda (andromeda-wip) is supported')
    return value

def private_root():
    p=Path(os.environ.get('FLIGHT_PRIVATE_ASSET_CACHE') or (Path.home()/'Library/Caches/CorePunch/FlightSimPrivate')).expanduser().resolve()
    if p==ROOT or ROOT in p.parents:raise ValueError('private asset cache must be outside source checkout')
    directory=p/'andromeda-wip'
    if directory.is_symlink():raise ValueError('private cache must not redirect to another folder')
    return directory
def assert_dev(dest=None):
    profile()
    if os.environ.get('FLIGHT_PRIVATE_DEVELOPMENT','1')!='1':raise ValueError('ts_andromeda requires private development')
    if os.environ.get('GITHUB_ACTIONS')=='true':raise ValueError('Private Andromeda artwork cannot be staged in GitHub Actions')
    if os.environ.get('CONFIGURATION','debug').lower()!='debug' or os.environ.get('ACTION','build').lower() in ('archive','install') or os.environ.get('DEPLOYMENT_POSTPROCESSING','no').lower()=='yes':
        raise ValueError('Andromeda WIP cannot be archived or released')
    if dest is not None and ('.xcarchive' in str(Path(dest).resolve()) or '.ipa' in str(Path(dest).resolve())):raise ValueError('archive destination')
    if dest is not None:
        dest=Path(dest).resolve()
        if dest.is_relative_to(ROOT) and not dest.is_relative_to(ROOT/'build'):
            raise ValueError('private outputs must stay outside the source tree')
        if any(p.is_symlink() for p in dest.rglob('*')):
            raise ValueError('symlink in private output tree')


def local_checkout():
    # Linked worktrees share the primary checkout's ignored owner pack.
    if not (ROOT/'.git').is_file():
        return ROOT
    common=subprocess.check_output(
        ['git','-C',str(ROOT),'rev-parse','--path-format=absolute','--git-common-dir'],text=True)
    return Path(common.strip()).parent.resolve()


def source():
    explicit=os.environ.get('FLIGHT_ANDROMEDA_SOURCE')
    if explicit:
        p=Path(explicit).expanduser()
    else:
        p=private_root()/'ts_andromeda'
        if not p.exists():
            p=ROOT/'resources/ts_andromeda'
            if not p.exists():p=local_checkout()/'resources/ts_andromeda'
    if p.is_symlink():raise ValueError('no symlinks in authoring pack')
    p=p.resolve()
    if p.is_file() and p.suffix.lower()=='.zip':
        # The owner's original archive is pinned before extraction. No network
        # or Git checkout is involved, and existing sources are never replaced.
        cache=private_root(); unpacked=cache/'ts_andromeda'
        with p.open('rb') as stream:
            if hashlib.sha256(stream.read()).hexdigest()!=ARCHIVE_DIGEST:
                raise ValueError('unexpected Andromeda archive checksum')
            if not unpacked.exists():
                cache.mkdir(parents=True,exist_ok=True)
                with tempfile.TemporaryDirectory(dir=cache) as tmp:
                    with zipfile.ZipFile(stream) as original:original.extractall(tmp)
                    (Path(tmp)/'ts_andromeda').rename(unpacked)
        p=unpacked.resolve()
    if not p.is_dir():raise FileNotFoundError(f'Missing ts_andromeda at {p}. Set FLIGHT_ANDROMEDA_SOURCE to the original pack.')
    owner=ROOT if p.is_relative_to(ROOT) else local_checkout()
    if p.is_relative_to(owner):
        if p!=owner/'resources/ts_andromeda':raise ValueError('unexpected in-checkout source')
        rel=str(p.relative_to(owner))
        if subprocess.run(['git','-C',str(owner),'ls-files','--',rel],check=True,capture_output=True).stdout or subprocess.run(['git','-C',str(owner),'check-ignore','-q',rel+'/speedys_andromeda.txt']).returncode:
            raise ValueError('local pack must be wholly untracked and .gitignored')
    # Check every original file and relative name, not merely the license text or source count.
    h=hashlib.sha256();n=0
    for f in sorted(p.rglob('*'),key=lambda f:f.relative_to(p).as_posix()):
        if f.is_symlink():raise ValueError('no symlinks in authoring pack')
        if not f.is_file() or f.name=='.DS_Store':continue
        rel=f.relative_to(p).as_posix();h.update(f'{rel}\0{sha(f)}\n'.encode());n+=1
    if n!=252 or h.hexdigest()!=SOURCE_DIGEST:raise ValueError('original pack content does not match approved private archive')
    return p
def hashes(s,registry):
    return {f:sha(s/f) for f in sorted({v for k,v in registry.items() if '/' in k and isinstance(v,str)})}
def _validate_private(s):
    m=json.loads((s/'materials.json').read_text());p=json.loads((s/'PRIVATE-PROFILE.json').read_text())
    clean=json.loads((CLEAN/'materials.json').read_text())
    if m!=private_registry(clean) or p.get('profile')!='andromeda-wip' or p.get('source')!=SOURCE_DIGEST or p.get('outputs')!=hashes(s,m):
        raise ValueError('invalid or stale private profile; rebuild it from the original')
    return p
def prepare():
    assert_dev();pack=source();cache=private_root();out=cache/'industrial-surfaces'
    if out.is_symlink():raise ValueError('symlink in private material cache')
    from PIL import Image,ImageOps
    sys.path.insert(0,str(ROOT/'games/signal-breach/tools'))
    import andromeda_wip as bindings
    registry=private_registry(json.loads((CLEAN/'materials.json').read_text()))
    expected={k for k,v in registry.items() if isinstance(v,str)}
    native=native_profile_files(bindings.files());extra={'industrial/prop-detail','industrial/service-panels','lights/strip-magenta','lights/strip-magenta-emit'}
    if expected!=set(native)|extra:raise ValueError('release and local WIP roles diverged')
    # The output receipt is about pixels: changing validation or app staging cannot invalidate every bake.
    import inspect
    builder=hashlib.sha256((inspect.getsource(prepare)+sha(station_surface_roles.__file__)+sha(bindings.__file__)+sha(CLEAN/'materials.json')).encode()).hexdigest()
    if (out/'PRIVATE-PROFILE.json').is_file():
        try:
            if _validate_private(out).get('builder')==builder:return out
        except (ValueError,OSError):pass
    cache.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=cache) as tmp:
        tmp=Path(tmp)
        def original(name):return pack/'textures'/('andromeda_'+name)
        mapped={}
        for key,s in native.items():
            filename=registry[key]
            if filename in mapped and mapped[filename]!=s:raise ValueError('private material alias has conflicting original pixels: '+filename)
            mapped[filename]=s
            dest=tmp/filename
            if key.endswith('-emit'):
                with Image.open(original(s)) as im:im.convert('RGB').save(dest)
            else:shutil.copyfile(original(s),dest)
        for suffix in ('','-emit'):
            key='lights/strip-magenta'+suffix
            with Image.open(original(native['lights/strip-amber'+suffix])) as amber:
                r,g,b=amber.convert('RGB').split();im=Image.merge('RGB',(r,b,r));im.save(tmp/registry[key],**({'quality':92} if suffix=='' else {}))
        atlas=Image.new('RGBA',(512,512))
        for i,name in enumerate(bindings.CELLS):
            with Image.open(original(name)) as im:
                cell=ImageOps.fit(im.convert('RGBA'),(256,256),method=Image.Resampling.LANCZOS)
                if i<2:
                    if 'A' not in im.getbands():raise ValueError('expected alpha-tested grate')
                    cell.putalpha(cell.getchannel('A').point(lambda k:255 if k>=128 else 0))
                atlas.paste(cell,((i%2)*256,(i//2)*256))
        atlas.save(tmp/registry['industrial/service-panels'])
        # Match the existing four prop UV quadrants using only pack artwork.
        # Vertex paint supplies the hue, so keep the atlas single-channel.
        detail=Image.new('L',(256,256))
        for i,name in enumerate(('walls/ubase4.jpg','floors/u_floor_des_mark.jpg',
                                 'floors/u_floor_gr8_1b.jpg','walls/u_thing1.jpg')):
            with Image.open(original(name)) as im:
                cell=ImageOps.fit(im.convert('L'),(128,128),method=Image.Resampling.LANCZOS)
                detail.paste(ImageOps.autocontrast(cell),((i%2)*128,(i//2)*128))
        detail.save(tmp/registry['industrial/prop-detail'])
        (tmp/'materials.json').write_text(json.dumps(registry,indent=2,sort_keys=True)+'\n')
        for f in ('speedys_andromeda.txt','speedys_andromeda2.txt'):shutil.copyfile(pack/f,tmp/f)
        record={'profile':'andromeda-wip','source':SOURCE_DIGEST,'builder':builder,'license':'private non-commercial development only','outputs':hashes(tmp,registry)}
        (tmp/'PRIVATE-PROFILE.json').write_text(json.dumps(record,sort_keys=True))
        _validate_private(tmp)
        out.mkdir(exist_ok=True)
        for f in tmp.iterdir():
            if f.name!='PRIVATE-PROFILE.json':f.replace(out/f.name)
        (tmp/'PRIVATE-PROFILE.json').replace(out/'PRIVATE-PROFILE.json')
    return out
def stage_materials(dest):
    assert_dev(dest);src=prepare();record=_validate_private(src)
    allow=set(record['outputs'])|{'materials.json','PRIVATE-PROFILE.json','speedys_andromeda.txt','speedys_andromeda2.txt'}
    dest.mkdir(parents=True,exist_ok=True)
    for name in sorted(allow):shutil.copy2(src/name,dest/name)
    from andromeda_campaign import bindings
    (dest/'materials.json').write_text(json.dumps(bindings(src),sort_keys=True,indent=2)+'\n')
    for f in dest.iterdir():
        if f.is_file() and f.name not in allow:f.unlink()
def world_dir(game):
    if game=='driftline':return private_root()/'cooked/driftline/maps'
    if game=='signal-breach':return private_root()/'cooked/signal-breach/environment/cold-return'
    raise ValueError(game)
def stamp_world(path,art,inputs):
    # The receipt binds profile art + source geometry + compiler pipeline + actual lit BSP bytes.
    data=Path(path).read_bytes()
    import struct
    if data[:8]!=b'IBSP'+struct.pack('<i',46):raise ValueError('not final Quake III v46')
    for i in (14,16):
        start,length=struct.unpack_from('<ii',data,8+i*8)
        if length<=0 or start+length>len(data):raise ValueError('Missing light/visibility data')
    return {'profile':'andromeda-wip','source':SOURCE_DIGEST,'materialSet':hashlib.sha256(json.dumps(_validate_private(art)['outputs'],sort_keys=True).encode()).hexdigest(),'bsp':sha(path),'inputs':{k:sha(v) for k,v in sorted(inputs.items())}}
def drift_inputs(name,maps,root=None):
    root=root or ROOT
    base=root/'games/driftline/art'
    inputs={'source':maps/(name+'.world.json'),'gameplay':maps/(name+'.json'),'builder':base/'build_interiors.py',
            'compiler':root/'tools/bsp/compile_q3_world.py','sharedGeometry':root/'tools/bsp/compile_world.py'}
    # Each station_ module is an authoring input even when its changes leave
    # terminals/sidecars untouched. New station programs are picked up by name.
    inputs.update({p.name:p for p in sorted(base.glob('station_*.py'))})
    inputs['modelInterchange']=root/'tools/bsp/static_model_obj.py'
    # A comparison may reference a revision from before the shared service bay.
    service=root/'tools/art/service_bay.py'
    if root==ROOT or service.is_file():inputs['serviceBay']=service
    # Actual vertex-lit model corners and albedo affect the Q3 shadow and
    # irradiance bake. Bind these original source inputs as well as brushes.
    # Shared industrial albedo hashes are already part of stamp_world(art).
    side=inputs['gameplay']
    if side.is_file():
        game=base.parent
        for mesh in sorted({p['mesh'] for p in json.loads(side.read_text())['props']
                            if not p.get('sign') and not p.get('cargo')}):
            if not isinstance(mesh,str) or not mesh or Path(mesh).name!=mesh:
                raise ValueError('invalid static model name')
            for ext in ('.obj','.mtl'):
                path=game/'models/props'/(mesh+ext)
                inputs[str(path.relative_to(root))]=path
            for line in path.read_text().splitlines():
                parts=line.split()
                if parts[:1]!=['map_Kd']:continue
                if len(parts)!=2:raise ValueError('invalid model material path')
                rel=Path(parts[1])
                if rel.parts[:3]==('..','..','textures'):
                    texture=game/'textures'/rel.name
                    inputs[str(texture.relative_to(root))]=texture
    return inputs

def sign_world(path,art,inputs):
    assert_dev();path=Path(path)
    if private_root() not in path.resolve().parents:raise ValueError('never seal in-checkout or unrelated output')
    path.with_suffix('.private.json').write_text(json.dumps(stamp_world(path,art,inputs),sort_keys=True))
def verified_drift_world(name,art,root=None):
    p=world_dir('driftline')/(name+'.bsp')
    maps=(root or ROOT)/'games/driftline/maps'
    expected=stamp_world(p,art,drift_inputs(name,maps,root))
    if expected!=json.loads(p.with_suffix('.private.json').read_text()):raise ValueError('private BSP is stale: '+name)
    return p

def stage_worlds(dest,game):
    assert_dev(dest);art=prepare()
    if game=='driftline':
        pairs=[(verified_drift_world(name,art),dest/'maps'/(name+'.bsp')) for name in NAMES]
    elif game=='signal-breach':
        src=world_dir(game)
        p=src/'cold-return.bsp';inp=cold_inputs(src)
        clean_side=ROOT/'games/signal-breach/environment/cold-return/battlefield.json'
        if sha(src/'battlefield.json')!=sha(clean_side):raise ValueError('private bake changed battlefield gameplay or shader-role schema')
        if stamp_world(p,art,inp)!=json.loads(p.with_suffix('.private.json').read_text()):raise ValueError('private Cold Return bake is stale')
        from andromeda_campaign import stage
        env=ROOT/'games'/game/'environment'
        overrides={'cold-return':p}
        for row in json.loads((env/'levels.json').read_text())['levels']:
            key=row['id']
            if key=='cold-return':continue
            local=src.parent/key/(key+'.bsp')
            if local.exists() or local.with_suffix('.private.json').exists():
                if stamp_world(local,art,campaign_inputs(key))!=json.loads(local.with_suffix('.private.json').read_text()):
                    raise ValueError('stale private campaign bake: '+key)
                overrides[key]=local
        stage(env,dest/'environment',art,_validate_private(art)['outputs'],overrides,sha)
        return
    else:raise ValueError(game)
    for p,out in pairs:out.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,out)


def seal_campaign(key,art):
    # A private re-light must never change gameplay or shader-role ownership.
    base=ROOT/'games/signal-breach/environment'/key
    cooked=world_dir('signal-breach').parent/key
    def gameplay(directory):
        plan=json.loads((directory/'battlefield.json').read_text())
        if plan.pop('bspSHA256')!=sha(directory/(key+'.bsp')):
            raise ValueError('unmatched BSP and sidecar: '+key)
        plan.pop('surfacePins',None);plan.pop('surfacePalette',None)
        events=directory/'world-events.json'
        return plan,json.loads(events.read_text()) if events.is_file() else None
    if gameplay(base)!=gameplay(cooked):
        raise ValueError('private campaign gameplay changed: '+key)
    sign_world(cooked/(key+'.bsp'),art,campaign_inputs(key))


def campaign_inputs(key):
    base=ROOT/'games/signal-breach'
    inputs=cold_inputs(None)
    tools=base/'tools'
    files=[tools/'tactical_bsp_cook.py',base/'environment'/key/'battlefield.json',
           ROOT/'tools/art/andromeda_campaign.py']
    if key=='perihelion-relay':
        files.extend(tools/name for name in ('perihelion-relay.json','perihelion_relay.py',
                     'cook_perihelion_relay_bsp.py','tactical_scener.py','make_perihelion_signs.py'))
    else:
        files.extend(sorted(tools.glob('campaign_*.py')))
        files.extend((tools/'cook_campaign.py',base/'environment'/key/'world-events.json'))
    inputs.update({str(p.relative_to(ROOT)):p for p in files})
    return inputs


def cold_inputs(src):
    base=ROOT/'games/signal-breach/tools'
    files=[*base.glob('cold_return*.py'),base/'cold-return.json',base/'cook_cold_return_bsp.py',
           ROOT/'tools/art/service_bay.py',
           ROOT/'tools/bsp/compile_q3_world.py',ROOT/'tools/bsp/compile_world.py']
    return {str(p.relative_to(ROOT)):p for p in files}
if __name__=='__main__':
    c=argparse.ArgumentParser(description=__doc__);c.add_argument('--dest',type=Path);c.add_argument('--game',choices=('driftline','signal-breach'));c.add_argument('--seal-cold',action='store_true');a=c.parse_args()
    if a.seal_cold:
        p=world_dir('signal-breach')/'cold-return.bsp';sign_world(p,prepare(),cold_inputs(p.parent))
    elif a.dest:
        if a.game:stage_worlds(a.dest,a.game)
        else:stage_materials(a.dest)
    else:print(prepare())

