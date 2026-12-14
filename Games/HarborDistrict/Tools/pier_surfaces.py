"""Read the six static, unrotated beach pier decks from the local PC archive."""
import struct

PIERS = {6188, 6189, 6300, 6448, 6449, 6450}


def chunks(data, start, end):
    while start+12 <= end:
        kind, size, _ = struct.unpack_from('<III', data, start)
        if not kind:
            break
        start += 12
        if start+size > end:
            raise ValueError('Truncated RenderWare chunk')
        yield kind, start, start+size
        start += size


def geometry(data, start, end):
    for kind, a, b in chunks(data, start, end):
        if kind in (16, 26):  # clump and geometry list
            yield from geometry(data, a, b)
        elif kind == 15:
            typ, offset, limit = next(chunks(data, a, b))
            flags, count, vertices, morphs = struct.unpack_from('<4I', data, offset)
            if typ != 1 or morphs != 1 or flags & 0x01000000:
                raise ValueError('Expected standard PC static geometry')
            uv_sets = (flags >> 16) & 255
            faces = offset + 16 + vertices * (4*bool(flags & 8) + uv_sets*8)
            points = faces + count*8 + 24
            if points+12*vertices > limit:
                raise ValueError('Truncated pier geometry')
            xyz = list(struct.iter_unpack('<3f', data[points:points+12*vertices]))
            for j,i,_,k in struct.iter_unpack('<4H', data[faces:faces+8*count]):
                yield xyz[i],xyz[j],xyz[k]


def decks(image, entries, rows):
    """Project upward deck triangles into plan, retaining their model IDs."""
    surfaces = {}
    for row in rows:
        model = int(row['Model ID'])
        if model not in PIERS:
            continue
        x,y,z = (float(row[f"{axis} (m)"]) for axis in "XYZ")
        start, size = entries[row['Model name'].lower()+'.dff']
        faces = []
        for a,b,c in geometry(image,start,start+size):
            u,v = b[0]-a[0],b[1]-a[1]
            s,t = c[0]-a[0],c[1]-a[1]
            area = u*t-v*s
            dz,ez = b[2]-a[2],c[2]-a[2]
            if area > 0.001 and (v*ez-t*dz)**2+(s*dz-u*ez)**2 < .25*area**2:
                faces.append((x+a[0],y+a[1],u,v,s,t,area,z+a[2],dz,ez))
        surfaces[model] = faces
    if set(surfaces) != PIERS:
        raise ValueError('Missing beach pier placements')
    return surfaces


def below(surfaces, row):
    x,y = float(row['X (m)']),float(row['Y (m)'])
    for model, faces in surfaces.items():
        for a,b,u,v,s,t,area,h,dz,ez in faces:
            i,j = (x-a)*t-(y-b)*s, (y-b)*u-(x-a)*v
            if i >= 0 and j >= 0 and i+j <= area:
                surface = h + (i*dz+j*ez)/area
                if -0.5 <= float(row['Z (m)'])-surface <= 7:
                    return model
    return ''
