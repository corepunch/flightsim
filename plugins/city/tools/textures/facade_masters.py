#!/usr/bin/env python3
"""Verify offline facade sheet inputs or restore a verified set into the ignored authoring paths."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import sys

KIT = Path(__file__).resolve().parents[3] / 'buildings'
SHEETS = KIT / 'art/building-sheets'
LOCK = SHEETS / 'masters.lock.json'


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def lock():
    data = json.loads(LOCK.read_bytes())
    if data['version'] != 1 or not data['sheets']:
        raise ValueError(f'Unsupported sheet receipt: {LOCK.name}')
    return data['sheets']


def verified_sheet(name, location, receipt, required=True):
    if Path(name).name != name or not name.endswith('.png'):
        raise ValueError(f'Invalid sheet name: {name}')
    path = location / name
    if not path.exists() and not path.is_symlink() and not required:
        return None
    if (path.is_symlink() or not path.is_file() or path.stat().st_size != receipt['bytes']
            or sha(path) != receipt['sha256']):
        raise ValueError(f'Missing or changed facade sheet {name}. Restore the verified private '
                         'masters with: python3 plugins/city/tools/textures/facade_masters.py --restore DOWNLOAD_DIR')
    return path


def verify_all(location, records):
    return {n:verified_sheet(n, location, r) for n,r in records.items()}


def restore(source, dest, records):
    originals = verify_all(source, records)
    for n,r in records.items():
        verified_sheet(n, dest, r, required=False)  # Reject *all* conflicts before changing anything.
    dest.mkdir(parents=True, exist_ok=True)
    for name,p in originals.items():
        target = dest / name
        if not target.exists():
            with target.open('xb') as out, p.open('rb') as inp:
                shutil.copyfileobj(inp, out)
    verify_all(dest, records)


def cooked_digest(entries, textures):
    """Pin metadata and actual encoded bytes from the same previously source-checked run."""
    h = hashlib.sha256()
    for entry in entries:
        name = entry['name']
        if Path(name).name != name:
            raise ValueError(f'Invalid material name: {name}')
        record = json.dumps(entry, ensure_ascii=True, sort_keys=True, separators=(',',':')).encode()
        h.update(record + b'\n' + sha(textures/(name+'.jpg')).encode() + b'\n')
    return h.hexdigest()


def records_digest(sheet, source_records):
    family = Path(sheet).stem
    selected = [r for r in source_records['facades'] if r.get('family') == family]
    selected += [r for r in source_records['storefronts'] if r.get('source') == family]
    return hashlib.sha256(json.dumps(selected, ensure_ascii=True, sort_keys=True,
                                     separators=(',',':')).encode()).hexdigest()


def check_products(sheet, entries, textures, records, require_sources=False):
    """Clean CI checks byte-exact results; a restored checkout additionally runs source-pixel comparisons."""
    receipt = records.get(sheet)
    if not receipt:
        return SHEETS / sheet  # Small working inputs remain tracked at their original paths.
    authored = json.loads((SHEETS/'photo-records.json').read_bytes())
    if (len(entries) != receipt['products'] or cooked_digest(entries, textures) != receipt['productsSHA256']
            or records_digest(sheet, authored) != receipt['sourceRecordsSHA256']):
        raise ValueError(f'Cooked product or calibration changed: {sheet}. Recheck against the restored master.')
    return verified_sheet(sheet, SHEETS, receipt, required=require_sources)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    mode=p.add_mutually_exclusive_group(required=True)
    mode.add_argument('--verify', type=Path, metavar='DOWNLOAD_DIR')
    mode.add_argument('--restore', type=Path, metavar='DOWNLOAD_DIR')
    opts=p.parse_args()
    try:
        rows=lock()
        if opts.restore: restore(opts.restore, SHEETS, rows)
        else: verify_all(opts.verify,rows)
        print(f'{len(rows)} exact archived facade sheets verified.')
    except (OSError,ValueError,KeyError) as err:
        sys.exit(str(err))
