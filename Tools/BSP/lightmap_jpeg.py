"""Pack a Quake II lighting lump as JPEG pages in BSPX LIGHTJPEG."""
from io import BytesIO
from math import ceil, floor
import struct

from PIL import Image

PAGE_SIZE = 1024
BLOCK = 8


def align(value, block):
    return (value + block - 1) // block * block


def lighting_charts(lumps):
    faces, textures, points, edges, surfedges = (lumps[i] for i in (6, 5, 2, 11, 12))
    records = []
    for face in struct.iter_unpack('<Hhihh4Bi', faces):
        _, _, first, count, texture, *styles, offset = face
        flags, = struct.unpack_from('<i', textures, texture * 76 + 32)
        if offset < 0 or flags & (4 | 8):
            continue
        axes = struct.unpack_from('<8f', textures, texture * 76)
        coords = []
        for j in range(count):
            edge, = struct.unpack_from('<i', surfedges, (first + j) * 4)
            vertex, = struct.unpack_from('<H', edges, abs(edge) * 4 + 2 * (edge < 0))
            point = struct.unpack_from('<3f', points, vertex * 12)
            coords.append(tuple((sum(a*b for a,b in zip(point, axes[k:k+3])) + axes[k+3]) / 16
                                for k in (0, 4)))
        w,h = (ceil(max(axis)) - floor(min(axis)) + 1 for axis in zip(*coords))
        for i in range(next((i for i, v in enumerate(styles) if v == 255), len(styles))):
            records.append((offset + i*w*h*3, w, h))
    end = 0
    for offset,w,h in sorted(records):
        if offset != end:
            raise ValueError(f'Unexpected Quake II lightmap extent at byte {offset} (expected {end})')
        end += w*h*3
    if end != len(lumps[7]):
        raise ValueError('Lightmap charts do not cover the Quake II lighting lump')
    return records


def jpeg_lump(lumps):
    rgb = lumps[7]
    charts = sorted(lighting_charts(lumps), key=lambda c: (-align(c[2], BLOCK), -align(c[1], BLOCK), c[0]))
    pages = []
    page = Image.new('RGB', (PAGE_SIZE, PAGE_SIZE))
    rects = bytearray()

    def finish_page(height):
        image = page.crop((0, 0, PAGE_SIZE, height))
        stream = BytesIO()
        image.save(stream, format='JPEG', quality=97, subsampling=0, optimize=True)
        data = stream.getvalue()
        pages.append(struct.pack('<III', height, len(rects)//12, len(data)) + rects + data)

    x = y = row = 0
    for offset,w,h in charts:
        width, height = align(w, BLOCK), align(h, BLOCK)
        if max(width, height) > PAGE_SIZE:
            raise ValueError('Lightmap chart exceeds JPEG page dimensions')
        if x + width > PAGE_SIZE:
            x, y, row = 0, y + row, 0
        if y + height > PAGE_SIZE:
            finish_page(y)
            page = Image.new('RGB', (PAGE_SIZE, PAGE_SIZE))
            rects.clear()
            x = y = row = 0
        chart = Image.frombytes('RGB', (w,h), rgb[offset:offset+w*h*3])
        # Each chart has its own JPEG blocks. Replicate edge pixels so the
        # codec never blends a bright chart with a dark neighbor.
        if width > w:
            page.paste(chart.crop((w-1, 0, w, h)).resize((width-w, h)), (x+w, y))
        page.paste(chart, (x, y))
        if height > h:
            page.paste(page.crop((x, y+h-1, x+width, y+h)).resize((width, height-h)), (x,y+h))
        rects.extend(struct.pack('<I4H', offset, x, y, w, h))
        x += width
        row = max(row, height)
    if rects:
        finish_page(y + row)
    return struct.pack('<III', 1, len(rgb), len(pages)) + b''.join(pages)


def compress_lightmaps(bsp):
    directory = [struct.unpack_from('<ii', bsp, 8+i*8) for i in range(19)]
    lumps = [bsp[offset:offset+size] for offset,size in directory]
    if not lumps[7]:
        raise ValueError('No uncompressed lightmaps in BSP')
    end = align(max(offset+size for offset,size in directory), 4)
    extensions = []
    if bsp[end:end+4] == b'BSPX':
        count, = struct.unpack_from('<I', bsp, end+4)
        for i in range(count):
            name,offset,size = struct.unpack_from('<24sII', bsp, end+8+i*32)
            extensions.append((name, bsp[offset:offset+size]))
    compressed = jpeg_lump(lumps)
    if len(compressed) >= len(lumps[7]):
        return bsp
    extensions.append((b'LIGHTJPEG', compressed))
    lumps[7] = b''
    result = bytearray(bsp[:160])
    for i, data in enumerate(lumps):
        struct.pack_into('<ii', result, 8+i*8, len(result), len(data))
        result.extend(data)
        result.extend(b'\0' * (-len(result) % 4))
    directory_start = len(result)
    result.extend(struct.pack('<4sI', b'BSPX', len(extensions)))
    result.extend(bytes(len(extensions)*32))
    for i,(name, data) in enumerate(extensions):
        struct.pack_into('<24sII', result, directory_start+8+i*32, name, len(result), len(data))
        result.extend(data)
        result.extend(b'\0' * (-len(result) % 4))
    return bytes(result)
