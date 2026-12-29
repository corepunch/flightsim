"""Metre-scale, Z-up parts. Batch disconnected solids by metal and edge radius."""

from collections import defaultdict
from math import cos, sin, tau

import bpy
from mathutils import Vector


class Parts:
    def __init__(self):
        self.batches = defaultdict(lambda: ([], [], []))

    def solid(self, material, bevel, points, faces, smooth=()):
        vertices, polygons, curved = self.batches[material, bevel]
        offset = len(vertices)
        vertices.extend(points)
        curved.extend(len(polygons) + i for i in smooth)
        polygons.extend(tuple(offset + i for i in f) for f in faces)

    def extrusion(self, material, a, b, bevel):
        n = len(a)
        faces = [tuple(reversed(range(n))), tuple(range(n, 2*n))]
        for i in range(n):
            j = (i+1) % n
            faces.append((i, j, j+n, i+n))
        self.solid(material, bevel, a+b, faces)

    def prism(self, material, xz, y, depth, bevel=0):
        """Counterclockwise profile as seen from the entrance."""
        def plane(d):
            return [(x, y+d, z) for x, z in xz]
        self.extrusion(material, plane(depth/2), plane(-depth/2), bevel)

    def panel(self, material, yz, x, depth, bevel=0):
        def plane(d):
            return [(x+d, y, z) for y, z in yz]
        self.extrusion(material, plane(-depth/2), plane(depth/2), bevel)

    def box(self, material, center, size, bevel=0):
        x, y, z = center
        a, b, c = size
        self.prism(material, [(x+i*a/2, z+j*c/2) for i, j in
                              ((-1,-1), (1,-1), (1,1), (-1,1))], y, b, bevel)

    def pipe(self, material, points, radii, sides=16, smooth=True):
        """Sweep a round profile along the centreline, carrying the local frame."""
        path = list(map(Vector, points))
        frame = None
        vertices, faces = [], [tuple(reversed(range(sides)))]
        for i, (p, r) in enumerate(zip(path, radii, strict=True)):
            axis = (path[min(len(path)-1, i+1)] - path[max(0, i-1)]).normalized()
            if frame is None:
                frame = axis.orthogonal()
            frame = (frame - axis*frame.dot(axis)).normalized()
            tangent = axis.cross(frame)
            for k in range(sides):
                angle = tau*k/sides
                vertices.append(p + r*(cos(angle)*frame + sin(angle)*tangent))
                if i:
                    a, b = sides*(i-1)+k, sides*(i-1)+(k+1)%sides
                    faces.append((a, b, b+sides, a+sides))
        faces.append(tuple(range(len(vertices)-sides, len(vertices))))
        self.solid(material, 0, vertices, faces, range(1, len(faces)-1) if smooth else ())

    def rod(self, material, a, b, radius, sides=12):
        self.pipe(material, [a, b], [radius]*2, sides, smooth=sides>8)

    def collection(self, name, materials):
        group = bpy.data.collections.new(name)
        for (mat, bevel), (verts, faces, curved) in self.batches.items():
            mesh = bpy.data.meshes.new(f'{name} · {mat}')
            mesh.from_pydata(verts, [], faces)
            if mesh.validate():
                raise ValueError(f'Invalid geometry in {mesh.name}')
            for i in curved:
                mesh.polygons[i].use_smooth = True
            mesh.materials.append(materials[mat])
            obj = bpy.data.objects.new(mesh.name, mesh)
            group.objects.link(obj)
            if bevel:
                chamfer = obj.modifiers.new('Machined edges', 'BEVEL')
                chamfer.width = bevel
                chamfer.segments = 3
                chamfer.harden_normals = True
                normals = obj.modifiers.new('Panel normals', 'WEIGHTED_NORMAL')
                normals.keep_sharp = True
        return group
