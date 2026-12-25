"""Verified original per-level material extensions.

A local overlay adds roles, never shadows the shared registry. The original
compiler and runtime dependency set is exactly the roles actually used by
the level (including emissive partners). Private WIP profiles keep their
legacy role/pixel receipts; only original-only levels get a clean base copy
in a private app bundle. Public bundles do not duplicate common textures.
"""
from pathlib import Path
import hashlib,json,shutil
from station_surface_roles import SURFACES,lens_aliases

CLEAN_ALIASES = dict([(r[0],r[1]) for r in SURFACES] + list(lens_aliases()))

PROFILE='original-overlay-v1'


def digest(path):return hashlib.sha256(path.read_bytes()).hexdigest()


def read(directory,local=False):
    p=Path(directory);manifest=json.loads((p/'materials.json').read_text());credit=json.loads((p/'provenance.json').read_text())
    if local and (manifest.get('schema')!=1 or manifest.get('baseProfile')!='cc0'):raise ValueError('Invalid original level overlay schema')
    roles={k:v for k,v in manifest.items()if '/'in k and isinstance(v,str)}
    if not roles or set(roles.values())!=set(credit['outputs']):raise ValueError('Material role/source registry mismatch')
    sources=credit['sources'];outputs=credit['outputs']
    # A pure procedural LOCAL overlay may have no donor images. Require
    # explicit per-output authoring provenance instead of inventing a
    # license entry for an unrelated substrate. The common library still
    # requires its existing credited CC0 sources.
    procedural=local and not sources and isinstance(credit.get('generator'),str) and bool(credit['generator']) and all(
        entry.get('sources')==[] and entry.get('generator')==credit['generator'] and
        isinstance(entry.get('authorship'),str) and bool(entry['authorship'])
        for entry in outputs.values())
    if not sources and not procedural or any(s['license']!='CC0-1.0' for s in sources.values()):
        raise ValueError('Original level requires credited CC0 sources or explicit procedural provenance')
    for role,name in roles.items():
        if Path(name).name!=name or Path(name).suffix not in ('.jpg','.png') or manifest['samplers'].get(role)not in (['repeat','repeat'],['repeat','clamp'],['clamp','clamp']):raise ValueError('Invalid original material binding '+role)
        # Semantic station aliases intentionally use the exact same public
        # raster and sampler. Only the canonical, explicitly authored alias
        # table is allowed; overlays cannot introduce aliases or replace pixels.
        primary=role if local else CLEAN_ALIASES.get(role,role)
        if roles.get(primary)!=name or manifest['samplers'].get(primary)!=manifest['samplers'][role] or credit['outputs'][name]['role']!=primary or digest(p/name)!=credit['outputs'][name]['sha256']:raise ValueError('Original material checksum '+role)
        if local and max(credit['outputs'][name]['size'])>512:raise ValueError('Original level runtime material exceeds 512 texels '+role)
    return manifest,roles,credit


def resolve(roles,base,overlay,canonical=None):
    """Return exact used role -> (path, sampler, original SHA, layer)."""
    base,overlay=Path(base),Path(overlay);canonical=Path(canonical or base)
    common,shared,credit=read(base);original,canonical_roles,canonical_credit=read(canonical)
    local,extra,extra_credit=read(overlay,local=True)
    if set(shared)&set(extra):raise ValueError('Original-only level overlay cannot replace a shared role')
    result={}
    for role in sorted(set(roles)):
        for candidate in (role,role+'-emit'):
            if candidate in extra:
                name=extra[candidate];result[candidate]=(overlay/name,local['samplers'][candidate],extra_credit['outputs'][name]['sha256'],'overlay')
            elif candidate in shared:
                name=shared[candidate];original_name=canonical_roles.get(candidate)
                if name!=original_name or credit['outputs'][name]['sha256']!=canonical_credit['outputs'][original_name]['sha256'] or common['samplers'][candidate]!=original['samplers'][candidate]:raise ValueError('Original-only level received noncanonical base material '+candidate)
                result[candidate]=(base/name,common['samplers'][candidate],credit['outputs'][name]['sha256'],'base')
            elif candidate==role:raise ValueError('Missing actual level role '+candidate)
    if not result or not any(t[-1]=='overlay'for t in result.values()):raise ValueError('No original level overlay roles used')
    return result


def pins(sources):return {role:item[2]for role,item in sorted(sources.items())}


def stage_original_levels(source,dest,base,private=False):
    """Stage original extension(s), with a clean scoped base only for private bundles."""
    source,dest,base=Path(source),Path(dest),Path(base);leveldir=source/'environment';catalog=leveldir/'levels.json'
    if not catalog.is_file():return
    for row in json.loads(catalog.read_text())['levels']:
        if not row.get('surfacePalette'):continue
        identifier=row['id']
        if row['surfacePalette']!=PROFILE or not identifier or Path(identifier).name!=identifier or any(c not in 'abcdefghijklmnopqrstuvwxyz0123456789-'for c in identifier):raise ValueError('Invalid original level palette descriptor')
        authored=leveldir/identifier;overlay=authored/'surfaces';target=dest/'environment'/identifier/'surfaces'
        side,bsp=authored/'battlefield.json',authored/(identifier+'.bsp')
        if side.exists()!=bsp.exists():raise ValueError('Original level BSP and sidecar must be paired')
        if not side.exists():continue # a source-only level is not offered before a cook
        meta=json.loads(side.read_text());resolve_roles=set(meta['shaders'].values());bound=resolve(resolve_roles,base,overlay,base)
        if meta.get('surfacePalette')!=PROFILE or meta.get('surfacePins')!=pins(bound) or meta.get('bspSHA256')!=digest(bsp):raise ValueError('Original cooked level or actual palette pins are stale')
        target.mkdir(parents=True,exist_ok=True)
        # The source overlay has only original approved files; copy exact bytes.
        _,roles,_=read(overlay,local=True)
        for filename in set(roles.values())|{'materials.json','provenance.json'}:shutil.copy2(overlay/filename,target/filename)
        clean=target/'clean-base'
        if private:
            clean.mkdir(exist_ok=True);reg={'samplers':{}}
            for role,(path,sampler,sha,layer)in bound.items():
                if layer!='base':continue
                shutil.copy2(path,clean/path.name);reg[role]=path.name;reg['samplers'][role]=sampler
            (clean/'materials.json').write_text(json.dumps(reg,sort_keys=True,indent=2)+'\n')
            allowed={v for v in reg.values()if isinstance(v,str)}|{'materials.json'}
            for p in clean.iterdir():
                if p.is_file()and p.name not in allowed:p.unlink()
        elif clean.is_dir():shutil.rmtree(clean)
