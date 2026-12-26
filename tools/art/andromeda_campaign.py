"""Signal Breach bindings for the owner's verified, noncommercial working pack."""
import json
import shutil

PROFILE = 'andromeda-wip'
# Keep map shader keys and UV charts intact. Reuse pack images by role,
# including trims whose vertical sampler must clamp.
ALIASES = {
    'floor/orbital-'+key: 'andromeda-floor/'+value for key, value in {
        'bridge':'bridge', 'intake':'intake', 'loading':'loading-lane', 'lock':'lift',
        'pressure':'pressure', 'reactor':'reactor', 'recovery':'recovery',
        'service':'service-lane', 'thermal':'warm-bypass', 'work':'work-pad',
    }.items()
}
ALIASES.update({'trim/orbital-'+key:'andromeda-trim/'+key
                for key in ('edge','sill','rust','joint','trench','cargo')})
ALIASES.update({
    'archive/bronze':'industrial/ochre', 'archive/cold':'industrial/ceramic',
    'archive/lane':'andromeda-floor/loading-lane', 'archive/slate':'industrial/foundry',
    'archive/vault':'andromeda-floor/pressure', 'archive/rack-face':'industrial/grate',
    'archive/rack-top':'industrial/zinc', 'clinical/blue-lane':'andromeda-floor/service-lane',
    'clinical/decon':'andromeda-floor/work-pad', 'clinical/panel':'industrial/ceramic',
    'clinical/vinyl':'andromeda-floor/recovery', 'industrial/sump-water':'andromeda-lamp/blue',
})


def bindings(art):
    registry=json.loads((art/'materials.json').read_text())
    for role, base in ALIASES.items():
        if role in registry:
            raise ValueError('conflicting private role '+role)
        registry[role]=registry[base]
        registry['samplers'][role]=(['clamp','clamp'] if role.startswith('archive/rack-')
                                    else ['repeat','repeat'] if role=='industrial/sump-water' else registry['samplers'][base])
    registry['profile']=PROFILE
    return registry


def pins(shaders, registry, outputs):
    result={}
    for role in set(shaders.values()):
        if role not in registry['samplers'] or not isinstance(registry.get(role),str):
            raise ValueError('missing Andromeda role '+role)
        for key in (role,role+'-emit'):
            if key in registry:
                result[key]=outputs[registry[key]]
    return result


def stage(source, dest, art, outputs, overrides, digest):
    registry=bindings(art)
    catalog=json.loads((source/'levels.json').read_text())
    prepared=[]
    for row in catalog['levels']:
        key=row['id']
        if not key or any(c not in 'abcdefghijklmnopqrstuvwxyz0123456789-' for c in key):
            raise ValueError('invalid campaign identifier')
        original=source/key
        plan=json.loads((original/'battlefield.json').read_text())
        bsp=original/(key+'.bsp')
        if 'bspSHA256' in plan and plan['bspSHA256']!=digest(bsp):
            raise ValueError('unmatched original BSP '+key)
        if key in overrides:
            bsp=overrides[key]
        row['surfacePalette']=plan['surfacePalette']=PROFILE
        plan['surfacePins']=pins(plan['shaders'],registry,outputs)
        plan['bspSHA256']=digest(bsp)
        prepared.append((key,bsp,plan))
    if dest.resolve().is_relative_to(source.resolve()):
        raise ValueError('never replace source files with private art')
    for key,bsp,plan in prepared:
        target=dest/key
        target.mkdir(parents=True,exist_ok=True)
        if (target/'surfaces').is_dir():
            shutil.rmtree(target/'surfaces')
        shutil.copy2(bsp,target/bsp.name)
        (target/'battlefield.json').write_text(json.dumps(plan,separators=(',',':'))+'\n')
    (dest/'levels.json').write_text(json.dumps(catalog,indent=2)+'\n')
