"""Run with Blender --background --factory-startup --disable-autoexec --python <this file>.

Exports only the chosen CC0 airframes and their assigned material colors.
The source archive stays intact; unrelated reference images are never exported.
"""
from pathlib import Path
import bpy,tempfile,zipfile
from mathutils import Vector
ROOT=Path(__file__).resolve().parents[1]

def color(material):
    if material and material.use_nodes:
        shader=next((n for n in material.node_tree.nodes if n.type=='BSDF_PRINCIPLED'),None)
        if shader:return tuple(shader.inputs['Base Color'].default_value[:3])
    return tuple(material.diffuse_color[:3]) if material else (0.4,0.4,0.4)

class Obj:
    def __init__(self,name):self.name=name;self.faces=[];self.colors={}
    def face(self,points,material,rgb):
        self.colors[material]=rgb
        for i in range(1,len(points)-1):self.faces.append(([Vector(p) for p in [points[0],points[i],points[i+1]]],material))
    def save(self):
        path=ROOT/'Models'/self.name;lines=['mtllib '+self.name+'.mtl','o '+self.name];last=None
        for i,(points,material) in enumerate(self.faces):
            if material!=last:lines.append('usemtl '+material);last=material
            normal=(points[1]-points[0]).cross(points[2]-points[0]);normal.normalize()
            for p in points:lines.append('v %.5f %.5f %.5f'%tuple(p))
            lines.append('vn %.6f %.6f %.6f'%tuple(normal));lines.append('f '+' '.join(f'{i*3+j+1}//{i+1}' for j in range(3)))
        path.with_suffix('.obj').write_text('\n'.join(lines)+'\n')
        path.with_suffix('.mtl').write_text('\n'.join(f'newmtl {name}\nKd {r:.6f} {g:.6f} {b:.6f}\nKs 0.02 0.02 0.02\nNs 8\nd 1\nillum 2\n' for name,(r,g,b) in self.colors.items()))
        print(self.name,len(self.faces),'triangles')

with tempfile.TemporaryDirectory(prefix='dawn-patrol-') as temp:
    with zipfile.ZipFile(ROOT/'Art/Sources/ww1_planes_painted_2.blend.zip') as z:
        member='WW1_Planes_painted_2.blend';z.extract(member,temp)
    bpy.ops.wm.open_mainfile(filepath=str(Path(temp)/member),load_ui=False,use_scripts=False)
    for collection,body,output in [('SE5a','SE5a','SE5a'),('Fokker_D7','Fokker_D7','FokkerD7')]:
        obj=Obj(output);base=bpy.data.objects[body]
        center=sum((base.matrix_world@Vector(p) for p in base.bound_box),Vector())/8
        for mesh in bpy.data.collections[collection].all_objects:
            if mesh.type!='MESH' or mesh.name.startswith('prop_blur'):continue
            mesh.data.calc_loop_triangles()
            for triangle in mesh.data.loop_triangles:
                points=[]
                for index in triangle.vertices:
                    p=mesh.matrix_world@mesh.data.vertices[index].co-center
                    points.append((p.x,p.z,-p.y))
                material=mesh.material_slots[triangle.material_index].material if mesh.material_slots else None
                obj.face(points,material.name.replace(' ','_') if material else 'canvas',color(material))
        obj.save()
