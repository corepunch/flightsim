#!/usr/bin/env python3
"""Build-time selection, inspection and staging of shared data-only texture sets."""
import argparse
import fnmatch
import json
from pathlib import Path
import re
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import packages

LIBRARY = ROOT / 'resources/texture-sets'
IMAGE = {'.png', '.jpg'}
read = packages.load


def safe_relative(value):
    if (not isinstance(value, str) or not value or '\\' in value
            or any(bit in ('', '.', '..') for bit in value.split('/'))):
        raise ValueError(f'not a relative asset path: {value!r}')
    return Path(value)


def library():
    doc = read(LIBRARY / 'registry.json')
    if doc.get('schemaVersion') != 1 or not isinstance(doc.get('sets'), dict):
        raise ValueError('unsupported texture set registry')
    mounts = []
    for name, spec in doc['sets'].items():
        if not re.fullmatch(r'ts_[a-z][a-z0-9_]*', name) or not spec['provenance']['fallback']:
            raise ValueError(f'invalid texture set {name}')
        kind = spec['kind']
        if kind == 'surface-library':
            safe_relative(spec['source'])
            mount = safe_relative(spec['mount'])
            if any(m in mount.parents or mount in m.parents for m in mounts):
                raise ValueError(f'{name}: nested bundle mounts')
            mounts.append(mount)
        elif kind == 'character-sources':
            recipe = read(LIBRARY / safe_relative(spec['recipe']))
            if (recipe['schemaVersion'] != 1 or recipe['runtimeCopiesOfSources'] != 0
                    or any(key in spec for key in ('mount', 'source', 'include'))):
                raise ValueError(f'{name}: character source sets cannot stage raw images')
        else:
            raise ValueError(f'{name}: unknown kind {kind}')
    return doc['sets']


def selected(games, registry):
    paths = [ROOT / 'plugins' / p['folder'] / 'package.json' for p in packages.resolve(games)[0]]
    paths += [packages.GAME_DIRS[g] / 'game.json' for game in games for g in packages.game_chain(game)]
    ids = set()
    for path in dict.fromkeys(paths):
        if not path.exists():
            continue
        names = read(path).get('textureSets', [])
        if not isinstance(names, list) or not all(isinstance(n, str) and n in registry for n in names):
            raise ValueError(f'{path}: invalid or unknown textureSets: {names!r}')
        ids.update(names)
    return sorted(ids)


def files(spec):
    """Only images and metadata in the published, flat runtime directory; not authoring sheets."""
    root = ROOT / safe_relative(spec['source'])
    def accepts(n):
        return any(fnmatch.fnmatchcase(n, p) for p in spec['include']) and n not in spec['exclude']
    results = {}
    for p in sorted(root.iterdir()):
        if not p.name.startswith('.') and accepts(p.name):
            if p.is_symlink() or not p.is_file() or p.suffix not in IMAGE | {'.json'}:
                raise ValueError(f'non-runtime asset {p}')
            results[p.name] = p
    if not results or any(p not in results for p in spec['include'] if '*' not in p):
        raise ValueError(f'incomplete texture library {root}')
    return results


def stage(destination, ids, registry):
    """Own only the surface-library mounts; never stage an owner's private atlas inputs."""
    destination = destination.resolve()
    # Bundle roots may live in the checkout (build/...), but never overwrite an artist's inputs.
    owners = [(ROOT / safe_relative(s['source'])).resolve() for s in registry.values() if 'mount' in s]
    by_mount = {}
    for sid, spec in registry.items():
        if 'mount' not in spec:
            continue
        out = destination / safe_relative(spec['mount'])
        if out.resolve() != out or any(out == p or out in p.parents or p in out.parents for p in owners):
            raise ValueError(f'unsafe bundle mount {out}')
        sources = by_mount.setdefault(out, {})
        if sid in ids:
            add = files(spec)
            if set(add) & sources.keys():
                raise ValueError(f'{sid}: overlapping filenames at {out}')
            sources.update(add)
    for out, sources in by_mount.items():
        if not sources:
            if out.exists():
                shutil.rmtree(out)
            continue
        out.mkdir(parents=True, exist_ok=True)
        for p in out.iterdir():
            if p.is_symlink() or not p.is_file() or p.name not in sources:
                if p.is_dir() and not p.is_symlink():
                    shutil.rmtree(p)
                else:
                    p.unlink()
        for name, src in sources.items():
            dest = out / name
            if dest.exists() and (src.stat().st_size, src.stat().st_mtime_ns) == (dest.stat().st_size, dest.stat().st_mtime_ns):
                continue
            with tempfile.NamedTemporaryFile(dir=out, delete=False) as pending:
                temp = Path(pending.name)
            try:
                shutil.copy2(src, temp)
                temp.replace(dest)
            finally:
                temp.unlink(missing_ok=True)


def materials(sid, spec):
    """Export a portable material view for cookers. Do not copy it into the runtime."""
    if spec['kind'] == 'character-sources':
        return {'id': sid, 'provenance': spec['provenance'], 'atlas': read(LIBRARY / safe_relative(spec['recipe']))}
    assets = files(spec)
    result, known = [], set()
    surface = read(assets[spec['catalog']]) if 'catalog' in spec else {}
    p = spec['provenance']
    elev = read(ROOT / safe_relative(p['elevations'])) if 'elevations' in p else {}
    proofs = {v['file']: {'author': elev['author'], 'license': elev['license'], 'url': elev['sourcePage'],
                          'source': v['source'], 'sourceSha256': v['sourceSHA256']} for v in elev.get('images', [])}
    # Credit the exact survey, not a cc0-looking filename or its neighbors in the contact sheet.
    survey = read(ROOT / safe_relative(p['surveys'])) if 'surveys' in p else {}
    for row in survey.get('storefronts', []):
        if all(row.get(k) for k in ('license','photoAuthor','sourceURL','sourceSHA256')):
            proofs[row['name'] + '.jpg'] = {'author':row['photoAuthor'], 'license':row['license'],
                                           'url':row['sourceURL'], 'sourceSha256':row['sourceSHA256']}
    roofs = read(ROOT / safe_relative(p['roofs']))['roofs'] if 'roofs' in p else {}
    for roof in roofs.values():
        proof = roof['source']
        for f in proof['files'].values():
            proofs[f['file']] = {k: proof[k] for k in ('author','license','url')} | {'sourceSha256': f['sourceSha256']}
    def add(family, file, meta):
        if file not in assets or file in known:
            raise ValueError(f'{sid}: missing or duplicate material {file}')
        known.add(file)
        role, metres = meta.get('role'), meta.get('tileMeters', 0)
        mapping = 'world-tile' if metres > 0 else ('bay-fit' if family in ('facade','storefront') else 'authored-uv')
        wrap = ('repeat' if metres > 0 or role in ('ind-side','wall') else
                'clamp' if family in ('facade','storefront','sign') else 'authored')
        provenance = proofs.get(file, {'status':'unverified', 'rights': p['fallback']})
        item = {'id': f'{sid}/{family}/{Path(file).stem}', 'file': file, 'mount': spec['mount'],
                'mapping': mapping, 'wrap': wrap, 'provenance': provenance}
        if metres > 0:
            item['tileMetres'] = metres
        if 'size' in meta:
            item['rasterPx'] = meta['size']
            item['calibrationPx'] = meta.get('calibrationSize', meta['size'])
        if meta:
            item['record'] = meta  # The cooker's unchanged normalized UVs, trims, strips, bays, source links.
        result.append(item)
    for section, family in [('facades','facade'),('bays','storefront'),('panels','panel'),('shared','shared'),('textures','sign')]:
        for row in surface.get(section, []):
            add(family, row['file'] if 'file' in row else row['name'] + '.jpg', row)
    for leaf, path in assets.items():
        if path.suffix in IMAGE and leaf not in known:
            add('surface', leaf, {})
    if len({r['id'] for r in result}) != len(result):
        raise ValueError(f'{sid}: duplicate logical material ID')
    return {'id': sid, 'materials': result}


def actor_material(sid, spec, path, binding):
    """Resolve a portable private master index supplied explicitly by the artist; never fetch or stage."""
    if spec['kind'] != 'character-sources':
        raise ValueError(f'{sid} is not a character source library')
    doc = read(path)
    if doc.get('schemaVersion') != 1 or doc.get('id') != sid or doc.get('workingOnly') is not True:
        raise ValueError('wrong source set or missing private working-only marker')
    row = doc['bindingsByProfileAndSlot'][binding]
    digest = row['source']
    if not re.fullmatch(r'[0-9a-f]{64}', digest):
        raise ValueError('invalid source digest')
    image = doc['sourcesBySHA256'][digest]
    if image['role'] not in read(LIBRARY / safe_relative(spec['recipe']))['roles']:
        raise ValueError('invalid source role')
    return {'id': sid + '/' + binding, 'materialRole': row['role'], 'sha256': digest,
            'workingOnly': True, 'source': image}


def budget(spec):
    from PIL import Image  # Audit only; not a packaging/build dependency.
    problems = []
    for name, path in files(spec).items():
        if path.suffix in IMAGE:
            with Image.open(path) as image:
                if max(image.size) > 512:
                    problems.append(f'{name}: {image.width}x{image.height}')
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='op', required=True)
    for op in ('list','stage'):
        p = sub.add_parser(op)
        if op == 'stage':
            p.add_argument('destination', type=Path)
        p.add_argument('games', nargs='+')
    opts = library()
    for op in ('catalog', 'audit'):
        sub.add_parser(op).add_argument('set_id', choices=opts)
    p = sub.add_parser('actor-material', help='look up a private original by stable profile/slot; never downloads')
    p.add_argument('set_id', choices=opts)
    p.add_argument('binding', help='profile/elementIndex from the private source manifest')
    p.add_argument('--index', type=Path, required=True, help='explicitly supplied private source manifest')
    args = parser.parse_args()
    if args.op == 'actor-material':
        print(json.dumps(actor_material(args.set_id, opts[args.set_id], args.index, args.binding), indent=2))
    elif args.op == 'catalog':
        print(json.dumps(materials(args.set_id, opts[args.set_id]), indent=2))
    elif args.op == 'audit':
        spec = opts[args.set_id]
        materials(args.set_id, spec)
        overs = budget(spec) if spec['kind'] == 'surface-library' else []
        if overs:
            raise ValueError('over 512 px: ' + ', '.join(overs))
    else:
        ids = selected(args.games, opts)
        if args.op == 'stage':
            stage(args.destination, ids, opts)
        else:
            print(' '.join(ids))


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, OSError) as exc:
        sys.exit(f'texture sets: {exc}')
