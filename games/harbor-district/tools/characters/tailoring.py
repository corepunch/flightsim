"""One bind-space mesh for wardrobe alterations and attached accessories."""
import numpy as np


class Outfit:
    def __init__(self, points, uv, triangles, bones, weights):
        keep, remap = np.unique(np.asarray(triangles).ravel(), return_inverse=True)
        self.faces = remap.reshape(-1, 3).tolist()
        self.points = points[keep].tolist()
        self.tex = uv[keep].tolist()
        self.joints = [list(bones[i]) for i in keep]
        self.blends = [list(weights[i]) for i in keep]

    def vertex(self, pos, st, joint):
        self.points.append(pos)
        self.tex.append(st)
        self.joints.append([joint, None, None, None])
        self.blends.append([1., 0., 0., 0.])
        return len(self.points)-1

    def strip(self, a, b):
        for i in range(len(a)-1):
            self.faces.extend(((a[i], a[i+1], b[i+1]), (a[i], b[i+1], b[i])))

    def mesh(self):
        # Smooth coincident corners across UV islands without welding the charts.
        p, tri = np.asarray(self.points), np.asarray(self.faces)
        unique, group = np.unique(p, return_inverse=True, axis=0)
        group = group.ravel()
        normal = np.zeros_like(unique)
        a, b, c = p[tri].transpose(1, 0, 2)
        np.add.at(normal, group[tri], np.cross(b-a, c-a)[:, None, :])
        normal /= np.linalg.norm(normal, axis=1, keepdims=True)
        return p, normal[group], tri, np.asarray(self.tex)/[512, -512]+[0, 1], self.joints, self.blends
