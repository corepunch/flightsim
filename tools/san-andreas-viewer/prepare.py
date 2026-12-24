#!/usr/bin/env python3
"""Convert a local PC GTA III or San Andreas installation into a SceneKit viewer cache."""
import argparse
import csv
import math
import mmap
import plistlib
import struct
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
    # GTA III keeps sector pairs in a sibling DIR. San Andreas embeds
    # a VER2 index with a 16-bit streaming size in the IMG itself.
    with path.open('rb') as f:
        data = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    if data[:4] == b'VER2':
        count, = struct.unpack_from('<I', data, 4)
        directory = data[8:8+32*count]
        record = '<IH2x24s'
    else:
        directory = path.with_suffix('.dir').read_bytes()
        record = '<II24s'
    entries = {}
    for offset, size, name in struct.iter_unpack(record, directory):
        entries[name.split(b'\0')[0].decode('ascii', 'replace').lower()] = (offset * 2048, size * 2048)
    return data, entries


def read_entry(data, entries, name):
    offset, size = entries[name.lower()]
    return data[offset:offset + size]


def liberty_files(data_dir):
    # The disc also contains older copies at the top of maps/. Only load
    # the files named by the PC game's two manifests, in their given order.
    paths = {p.relative_to(data_dir.parent).as_posix().lower(): p for p in data_dir.rglob('*')}
    for manifest in ('default.dat', 'gta3.dat'):
        for line in (data_dir / manifest).read_text('latin-1').splitlines():
            parts = line.partition('#')[0].strip().lower().split(None, 1)
            if len(parts) == 2 and parts[0] in ('ide', 'ipl') and parts[1].endswith(('.ide', '.ipl')):
                yield paths[parts[1].replace('\\', '/')]


def object_names(files, liberty):
    definitions = {}
    for path in files:
        if path.suffix.lower() != '.ide': continue
        section = ''
        for row in rows(path):
            if len(row) == 1:
                section = row[0].lower()
            elif section in ('objs', 'tobj', 'anim') and len(row) >= 3 and row[0].isdigit():
                if liberty and section == 'tobj':
                    # Use noon for the static viewer so night variants do not overlap.
                    start, end = map(int, row[-2:])
                    if (12-start) % 24 >= (end-start) % 24: continue
                definitions[int(row[0])] = (row[1].lower(), row[2].lower())
    return definitions


def liberty_objects(files):
    for path in files:
        if path.suffix.lower() != '.ipl': continue
        active = False
        for row in rows(path):
            if row[0].lower() == 'inst': active = True
            elif row[0].lower() == 'end': active = False
            elif active:
                if len(row) != 12: raise ValueError(f'Invalid placement in {path}: {row}')
                # Position, scale, quaternion on disk. Append scale to the old cache layout.
                yield int(row[0]), 0, tuple(map(float, row[2:5] + row[8:12] + row[5:8]))


def san_andreas_objects(files, image, entries):
    records = []
    for path in files:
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
    for model, area, x, y, z, qx, qy, qz, qw, lod, group, index, is_text in records:
        if is_text and (group, index) in targets: continue
        yield model, area & 255, (x, y, z, qx, qy, qz, qw)


def export_textures(directory, blob):
    directory.mkdir(exist_ok=True)
    for texture in Txd.from_bytes(blob).textures:
        rgba, _ = texture.to_rgba()
        if rgba and texture.width and texture.height:
            (directory / (texture.name.lower() + '.png')).write_bytes(png(texture.width, texture.height, rgba[0]))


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
    liberty = (data_dir / 'gta3.dat').is_file()
    files = list(liberty_files(data_dir)) if liberty else list(data_dir.rglob('*'))
    definitions = object_names(files, liberty)
    image, entries = index_image(image_path)
    with image:
        records = liberty_objects(files) if liberty else san_andreas_objects(files, image, entries)
        instances = []
        for model, area, pose in records:
            if area != args.area or model not in definitions: continue
            if args.center and math.dist(pose[:2], args.center) > args.radius: continue
            name, txd = definitions[model]
            if name.startswith(('lod', 'islandlod')) or name + '.dff' not in entries: continue
            if not all(map(math.isfinite, pose)): continue
            instances.append([name, txd, *pose])
        if not instances:
            parser.error('no map objects found in the selected area')
        output.mkdir(parents=True, exist_ok=True)
        (output / 'models').mkdir(exist_ok=True)
        (output / 'textures').mkdir(exist_ok=True)
        if liberty and not args.reindex:
            for path in image_path.parent.iterdir():
                if path.name.lower() in ('misc.txd', 'generic.txd'):
                    export_textures(output / 'textures' / '_shared', path.read_bytes())
        pairs = sorted({(i[0], i[1]) for i in instances})
        errors = []
        done_txd = set()
        for number, (name, txd) in enumerate([] if args.reindex else pairs, 1):
            try:
                model_file = output / 'models' / (name + '.plist')
                if not model_file.exists():
                    meshes = []
                    dff = Dff.from_bytes(read_entry(image, entries, name + '.dff'))
                    if liberty:
                        near = [a for a in dff.atomics if dff.frames[a.frame_index].name.lower().endswith('_l0')]
                        if near: dff.atomics = near
                    for mesh in dff.to_generic_meshes():
                        if not mesh.positions or not mesh.indices: continue
                        meshes.append(dict(positions=mesh.positions_as_bytes(), normals=mesh.normals_as_bytes(),
                                           uv=mesh.texcoords_as_bytes(), colors=mesh.colors_as_bytes(),
                                           indices=mesh.indices_as_bytes('u32'), texture=mesh.texture_name.lower(),
                                           color=list(mesh.diffuse_color), transform=mesh.transform))
                    model_file.write_bytes(plistlib.dumps(meshes, fmt=plistlib.FMT_BINARY))
                if txd not in done_txd and txd + '.txd' in entries:
                    done_txd.add(txd)
                    export_textures(output / 'textures' / txd, read_entry(image, entries, txd + '.txd'))
            except Exception as error:
                errors.append(f'{name} ({txd}): {error}')
            if number % 100 == 0: print(f'{number}/{len(pairs)} models', flush=True)
        valid = [i for i in instances if (output / 'models' / (i[0] + '.plist')).exists()]
        spawn = [*args.center, 35] if args.center else ([910.77, -452, 25] if liberty else [])
        world = dict(instances=valid, area=args.area, spawn=spawn, city='Liberty City' if liberty else 'San Andreas')
        (output / 'world.plist').write_bytes(plistlib.dumps(world, fmt=plistlib.FMT_BINARY))
        if errors:
            (output / 'conversion-errors.txt').write_text('\n'.join(errors) + '\n')
        print(f'Converted {len(valid)} placements, {len(pairs)} model/texture pairs; {len(errors)} errors. {output}')


if __name__ == '__main__':
    main()
