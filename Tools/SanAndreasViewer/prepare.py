#!/usr/bin/env python3
"""Convert a local PC San Andreas installation into a SceneKit viewer cache."""
import argparse
import csv
import math
import mmap
import plistlib
import struct
import sys
import zlib
from pathlib import Path

from rwfury import Dff, Txd


def rows(path):
    with path.open(encoding='latin-1', newline='') as f:
        for row in csv.reader(f):
            row = [s.split('#', 1)[0].strip() for s in row]
            if row and row[0]:
                yield row


def png(width, height, rgba):
    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))
    raw = b''.join(b'\0' + rgba[y * width * 4:(y + 1) * width * 4] for y in range(height))
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')


def index_image(path):
    f = path.open('rb')
    data = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    if data[:4] != b'VER2':
        raise ValueError(f'{path} is not a San Andreas IMG v2 archive')
    count, = struct.unpack_from('<I', data, 4)
    entries = {}
    for i in range(count):
        offset, size, _, name = struct.unpack_from('<IHH24s', data, 8 + i * 32)
        entries[name.split(b'\0')[0].decode('ascii', 'replace').lower()] = (offset * 2048, size * 2048)
    return f, data, entries


def read_entry(data, entries, name):
    offset, size = entries[name.lower()]
    return data[offset:offset + size]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('game', type=Path, help='extracted PC game folder with data/ and models/gta3.img')
    parser.add_argument('output', type=Path, help='empty output folder outside the game installation')
    parser.add_argument('--area', type=int, default=0, help='interior number, 0 for the exterior')
    parser.add_argument('--center', nargs=2, type=float, metavar=('X', 'Y'), help='convert a region around these game coordinates')
    parser.add_argument('--radius', type=float, default=600, help='region radius in metres (with --center)')
    parser.add_argument('--reindex', action='store_true', help='rebuild placements in an existing converted cache')
    args = parser.parse_args()
    root, output = args.game, args.output
    if not args.reindex and output.exists() and any(output.iterdir()):
        parser.error('output folder must be empty; choose a new folder to preserve existing files')
    if args.reindex and not (output / 'models').is_dir():
        parser.error('reindex requires an existing converted cache')
    data_dir, image_path = root / 'data', root / 'models' / 'gta3.img'
    if not data_dir.is_dir() or not image_path.is_file():
        parser.error('expected data/ and models/gta3.img in the game folder (lowercase names)')
    definitions = {}
    for path in data_dir.rglob('*'):
        if path.suffix.lower() != '.ide': continue
        active = False
        for row in rows(path):
            if row[0].lower() in ('objs', 'tobj', 'anim'): active = True
            elif row[0].lower() == 'end': active = False
            elif active and len(row) >= 3 and row[0].isdigit():
                definitions[int(row[0])] = (row[1].lower(), row[2].lower())
    file, image, entries = index_image(image_path)
    try:
        records = []
        for path in data_dir.rglob('*'):
            if path.suffix.lower() != '.ipl': continue
            active = False
            index = 0
            for row in rows(path):
                if row[0].lower() == 'inst': active = True
                elif row[0].lower() == 'end': active = False
                elif active and len(row) >= 11:
                    try:
                        records.append((int(row[0]), int(row[2]), *map(float, row[3:10]), int(row[10]), path.stem.lower(), index, True))
                    except ValueError: pass
                    index += 1
        for name in entries:
            if '_stream' not in name or not name.endswith('.ipl'): continue
            blob = read_entry(image, entries, name)
            if blob[:4] != b'bnry' or len(blob) < 32: continue
            count, = struct.unpack_from('<I', blob, 4)
            start, = struct.unpack_from('<I', blob, 28)
            if start < 32 or start + count * 40 > len(blob):
                raise ValueError(f'invalid streamed IPL: {name}')
            for i in range(count):
                x, y, z, qx, qy, qz, qw, model, area, lod = struct.unpack_from('<7f3i', blob, start + i * 40)
                records.append((model, area, x, y, z, qx, qy, qz, qw, lod, name.split('_stream', 1)[0], i, False))
        targets = {(row[10], row[9]) for row in records if row[9] >= 0}
        instances = []
        for model, area, x, y, z, qx, qy, qz, qw, lod, group, index, is_text in records:
            if is_text and (group, index) in targets: continue
            if area & 255 != args.area or model not in definitions: continue
            if args.center and math.hypot(x - args.center[0], y - args.center[1]) > args.radius: continue
            name, txd = definitions[model]
            if name.startswith('lod') or name + '.dff' not in entries: continue
            if not all(math.isfinite(v) for v in (x, y, z, qx, qy, qz, qw)): continue
            instances.append([name, txd, x, y, z, qx, qy, qz, qw])
        output.mkdir(parents=True, exist_ok=True)
        (output / 'models').mkdir(exist_ok=True)
        (output / 'textures').mkdir(exist_ok=True)
        pairs = sorted({(i[0], i[1]) for i in instances})
        errors = []
        done_txd = set()
        for number, (name, txd) in enumerate([] if args.reindex else pairs, 1):
            try:
                model_file = output / 'models' / (name + '.plist')
                if not model_file.exists():
                    meshes = []
                    for mesh in Dff.from_bytes(read_entry(image, entries, name + '.dff')).to_generic_meshes():
                        if not mesh.positions or not mesh.indices: continue
                        meshes.append(dict(positions=mesh.positions_as_bytes(), normals=mesh.normals_as_bytes(),
                                           uv=mesh.texcoords_as_bytes(), colors=mesh.colors_as_bytes(),
                                           indices=mesh.indices_as_bytes('u32'), texture=mesh.texture_name.lower(),
                                           color=list(mesh.diffuse_color), transform=mesh.transform))
                    model_file.write_bytes(plistlib.dumps(meshes, fmt=plistlib.FMT_BINARY))
                if txd not in done_txd and txd + '.txd' in entries:
                    done_txd.add(txd)
                    directory = output / 'textures' / txd
                    directory.mkdir(exist_ok=True)
                    for texture in Txd.from_bytes(read_entry(image, entries, txd + '.txd')).textures:
                        rgba, _ = texture.to_rgba()
                        if rgba and texture.width and texture.height:
                            (directory / (texture.name.lower() + '.png')).write_bytes(png(texture.width, texture.height, rgba[0]))
            except Exception as error:
                errors.append(f'{name} ({txd}): {error}')
            if number % 100 == 0: print(f'{number}/{len(pairs)} models', flush=True)
        valid = [i for i in instances if (output / 'models' / (i[0] + '.plist')).exists()]
        (output / 'world.plist').write_bytes(plistlib.dumps(dict(instances=valid, area=args.area, spawn=([args.center[0], args.center[1], 35] if args.center else [])), fmt=plistlib.FMT_BINARY))
        if errors:
            (output / 'conversion-errors.txt').write_text('\n'.join(errors) + '\n')
        print(f'Converted {len(valid)} placements, {len(pairs)} model/texture pairs; {len(errors)} errors. {output}')
    finally:
        image.close()
        file.close()


if __name__ == '__main__':
    main()
