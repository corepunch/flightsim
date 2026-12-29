"""Build both fixed views of the same kit with Blender 5 in background mode."""

from math import pi
from pathlib import Path
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
from bay import deck, overhead, pipe_bank, wall
from finishes import finishes, haze, vapour
from geometry import Parts
from hatch import hatch


def bulkhead(m):
    m.box('iron',(0,9.25,1.70),(4.55,.20,3.40),.016)
    for sign in (-1,1):
        m.box('steel',(1.561*sign,9.072,1.56),(.131,.173,2.88),.021)
        for i in range(5):
            m.rod('iron', (sign*(1.68+.107*i),8.99,.23),
                  (sign*(1.68+.107*i),8.99,3.07),.045)
    hatch(m)


def kit():
    finishes_by_name = finishes()
    groups = {}
    for name, builder, args in (
        ('Sill',pipe_bank,(False,)), ('Crown',pipe_bank,(True,)),
        ('Inspection',wall,(True,)), ('Recess',wall,(False,)),
        ('Soffit',overhead,()), ('Walkway',deck,()), ('Lock',bulkhead,())):
        mesh = Parts()
        builder(mesh,*args)
        groups[name] = mesh.collection(name,finishes_by_name)
    return groups


def instance(scene, group, y=0, left=False):
    obj = bpy.data.objects.new(group.name,None)
    obj.instance_type = 'COLLECTION'
    obj.instance_collection = group
    obj.location.y = y + (3 if left else 0)
    obj.rotation_euler.z = pi if left else 0
    obj.empty_display_size = .15
    scene.collection.objects.link(obj)
    return obj


def aim(scene, data, p, target):
    obj = bpy.data.objects.new(data.name,data)
    scene.collection.objects.link(obj)
    obj.location = p
    obj.rotation_euler = (Vector(target)-Vector(p)).to_track_quat('-Z','Y').to_euler()
    return obj


def light(scene, name, p, target, power, color, width, height):
    data = bpy.data.lights.new(name,'AREA')
    data.shape = 'RECTANGLE'
    data.size, data.size_y = width, height
    data.energy, data.color = power, color
    aim(scene,data,p,target)


def gallery(scene, groups):
    for y in (-3,0,3,6):
        instance(scene,groups['Walkway'],y)
        instance(scene,groups['Soffit'],y)
        for left in (True,False):
            lit = y in ((-3,3) if left else (0,6))
            for name in ('Sill','Crown','Inspection' if lit else 'Recess'):
                instance(scene,groups[name],y,left)
            if lit:
                side = -1 if left else 1
                v = y+(.96 if left else 2.04)
                light(scene,'Louvres',(side*1.93,v,1.70),(-side*1.73,v-.64,.72),
                      7 if left else 11,(.50,.75,1),.59,1.12)
    instance(scene,groups['Lock'])
    light(scene,'Hatch wash',(0,7.90,2.66),(0,8.75,1.45),27,(.57,.76,1),1.16,.13)
    for i, y in enumerate((-.96,2.58,5.83)):
        side = (-1,1,-1)[i]
        light(scene,'Maintenance strip',(side*1.33,y,2.90),(-side*.91,y-.67,.09),
              (12,4,6)[i],(.99,.74,.56),1.68,.112)
    light(scene,'Edge reflection',(-.81,-2.62,1.20),(1.54,.21,.65),12,(.63,.8,1),.12,2.10)
    light(scene,'Glancing light',(.18,-1.69,2.52),(1.81,2.10,2.38),6,(1,.69,.49),1.2,.33)
    light(scene,'Pipe glint',(1.37,.78,1.03),(1.79,.15,.41),3.6,(.85,.94,1),.068,.43)
    light(scene,'Steam rim',(1.57,3.74,.96),(.9,2.89,.83),5,(.63,.85,1),.08,.32)
    light(scene,'Bounce',(-.35,1.04,1.44),(-.58,5.8,1.71),2.2,(.6,.76,1),2.1,1.62)
    air = Parts()
    air.box('haze',(0,3,1.70),(4.5,12.1,3.48))
    instance(scene,air.collection('Air',{'haze':haze()}))
    # Each cloud has its own generated coordinates and soft density falloff.
    mist = vapour()
    for i, (p, size) in enumerate((
        ((1.63,3.18,.666),(.49,.39,.45)), ((1.40,3.15,.783),(.76,.67,.67)),
        ((1.12,3.11,1.01),(.69,.85,.77)), ((.90,3.19,1.31),(.86,.64,.59)),
        ((1.59,6.17,.72),(.59,.53,.46)), ((1.26,6.14,.91),(.86,.60,.69)),
        ((1.55,.16,.39),(.51,.48,.41)))):
        m = Parts()
        m.box('mist',p,size)
        instance(scene,m.collection(f'Vent {i+1}',{'mist':mist}))
    data = bpy.data.cameras.new('Passage')
    data.lens = 26
    scene.camera = aim(scene,data,(-.45,-2.16,1.57),(2.31,9,.58))


def cutaway(scene, groups):
    for y in (3,6):
        instance(scene,groups['Walkway'],y)
        instance(scene,groups['Sill'],y,True)
        instance(scene,groups['Sill'],y)
        instance(scene,groups['Inspection' if y==3 else 'Recess'],y)
    instance(scene,groups['Lock'])
    light(scene,'Hatch wash',(0,7.94,2.7),(0,8.77,1.3),29,(.62,.8,1),1.2,.13)
    light(scene,'Key',(-2.3,4.2,6.3),(0,6,0),220,(.83,.82,.8),4.3,2.4)
    light(scene,'Rim',(2.92,7.78,4.83),(-.72,6,.22),225,(.50,.77,1),3.7,.84)
    light(scene,'Strip',(1.91,5,1.7),(-1,5,0),15,(.56,.81,1),.6,1.1)
    data = bpy.data.cameras.new('Open deck')
    data.type = 'ORTHO'
    data.ortho_scale = 10.93
    scene.camera = aim(scene,data,(-6.37,-2.66,10.68),(0,6.09,1.68))


def configure(scene, size, ambient):
    scene.world = bpy.data.worlds.new(scene.name)
    scene.world.color = (ambient*.62,ambient*.78,ambient)
    scene.render.engine = 'CYCLES'
    scene.cycles.samples = 20
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 5
    scene.cycles.volume_bounces = 1
    scene.cycles.sample_clamp_indirect = 4
    scene.render.resolution_x, scene.render.resolution_y = size
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_mode = 'RGB'
    scene.view_settings.view_transform = 'AgX'
    scene.view_settings.look = 'AgX - Medium High Contrast'
    scene.view_settings.exposure = .08
    tree = bpy.data.node_groups.new(scene.name+' glow','CompositorNodeTree')
    scene.compositing_node_group = tree
    tree.interface.new_socket(name='Image', in_out='OUTPUT',socket_type='NodeSocketColor')
    source = tree.nodes.new('CompositorNodeRLayers')
    source.scene = scene
    glow = tree.nodes.new('CompositorNodeGlare')
    glow.inputs['Type'].default_value = 'Fog Glow'
    glow.inputs['Quality'].default_value = 'High'
    glow.inputs['Threshold'].default_value = 1.25
    glow.inputs['Strength'].default_value = .53
    output = tree.nodes.new('NodeGroupOutput')
    source.location.x, output.location.x = -285,310
    tree.links.new(source.outputs['Image'],glow.inputs['Image'])
    tree.links.new(glow.outputs['Image'],output.inputs['Image'])


def main(out, views):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.filepaths.save_version = 0
    out.mkdir(parents=True,exist_ok=True)
    groups = kit()
    corridor = bpy.context.scene
    corridor.name = 'Passage'
    configure(corridor,(1600,1120),.005)
    gallery(corridor, groups)
    study = bpy.data.scenes.new('Cutaway')
    configure(study,(1280,1024),.022)
    cutaway(study, groups)
    for scene in (corridor,study):
        scene.render.filepath = '//'+scene.name.lower()+'.png'
    for area in bpy.context.screen.areas:
        if area.type == 'VIEW_3D':
            area.spaces.active.region_3d.view_perspective = 'CAMERA'
            area.spaces.active.overlay.show_overlays = False
    bpy.ops.wm.save_as_mainfile(filepath=str(out/'Service Bay.blend'),compress=True)
    for name in views:
        bpy.ops.render.render(write_still=True,scene=name)


if __name__ == '__main__':
    folder, *views = sys.argv[sys.argv.index('--')+1:]
    main(Path(folder).resolve(), views)
