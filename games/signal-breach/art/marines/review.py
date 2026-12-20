"""Render the exported USDZ studies in Blender with -- OUTPUT SUIT [SUIT ...]."""
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector


def material(name, color, metallic=.36, roughness=.42):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    tree = mat.node_tree
    shader = tree.nodes.get("Principled BSDF")
    shader.inputs['Roughness'].default_value = roughness
    shader.inputs['Metallic'].default_value = metallic
    shader.inputs['Base Color'].default_value = color
    return mat


def photograph(output, suit, view, offset, width, height, samples):
    scene = bpy.context.scene
    scene.render.engine = 'CYCLES'
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 3
    scene.render.resolution_x, scene.render.resolution_y = width, height
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = 'PNG'
    scene.render.filepath = str(output / f"{suit}-{view}.png")
    scene.view_settings.view_transform = 'AgX'
    scene.view_settings.look = 'AgX - Medium High Contrast'
    scene.world = bpy.data.worlds.new("Hangar")
    scene.world.color = (.155, .19, .25)
    studio = bpy.data.collections.new("Studio")
    scene.collection.children.link(studio)
    target = Vector((0, 0, 1.18))

    def aim(data, pos):
        obj = bpy.data.objects.new(data.name, data)
        studio.objects.link(obj)
        obj.location = pos
        obj.rotation_euler = (target - obj.location).to_track_quat('-Z', 'Y').to_euler()
        return obj

    camera = bpy.data.cameras.new("Portrait")
    camera.lens = 86
    scene.camera = aim(camera, target + Vector(offset).normalized()*6.67)
    for pos, power, size, tint in [
            ((-3, -4, 5), 560, 3.2, (1, .9, .8)),
            ((3, -3, 2.4), 200, 2.8, (.64, .79, 1)),
            ((1, 2.2, 3.7), 610, 1.8, (.62, .83, 1)),
            ((-2, 1, 2.7), 240, 1.6, (1, .73, .5))]:
        lamp = bpy.data.lights.new("Softbox", 'AREA')
        lamp.energy, lamp.size, lamp.color = power, size, tint
        aim(lamp, pos)
    # A continuous sweep avoids a horizon line behind the helmet.
    floor_mesh = bpy.data.meshes.new("Sweep")
    path = [(-12, 0), (2, 0)] + [(2+2*math.sin(i*math.tau/48), 2-2*math.cos(i*math.tau/48))
                                  for i in range(1, 13)] + [(4, 12)]
    floor_mesh.from_pydata([(x, y, z) for y, z in path for x in (-12, 12)], [],
                           [(i, i+1, i+3, i+2) for i in range(0, len(path)*2-2, 2)])
    floor = bpy.data.objects.new("Cyclorama", floor_mesh)
    studio.objects.link(floor)
    floor.rotation_euler.z = math.atan2(offset[0], -offset[1])
    floor.data.materials.append(material("Slate", color=(.022, .032, .05, 1), metallic=.05, roughness=.82))
    bpy.ops.render.render(write_still=True)
    for obj in tuple(studio.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    bpy.data.collections.remove(studio)


def review(folder, name, draft):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.wm.usd_import(filepath=str(folder / (name+".usdz")))
    obj, = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    assert all(len(p.vertices) == 3 for p in obj.data.polygons)
    print(name, len(obj.data.polygons), "triangles", flush=True)
    front = (1.93, -6.5, 1.18)
    if draft:
        photograph(folder, name, "draft", front, 492, 630, 5)
        return
    photograph(folder, name, "front", front, 768, 960, 12)
    photograph(folder, name, "high", (5.4, 10.15, 11.9), 490, 570, 8)
    clay = material("Topology", (.48, .57, .62, 1), 0, .8)
    tree = clay.node_tree
    wire = tree.nodes.new('ShaderNodeWireframe')
    wire.use_pixel_size = True
    wire.inputs["Size"].default_value = 1.15
    ink = tree.nodes.new("ShaderNodeMixRGB")
    ink.inputs[1].default_value = (.48, .57, .62, 1)
    ink.inputs[2].default_value = (.003, .007, .01, 1)
    tree.links.new(wire.outputs[0], ink.inputs[0])
    tree.links.new(ink.outputs[0], tree.nodes.get("Principled BSDF").inputs['Base Color'])
    obj.data.materials[0] = clay
    photograph(folder, name, "wire", front, 490, 610, 6)


if __name__ == "__main__":
    directory, *names = sys.argv[sys.argv.index("--")+1:]
    for design in names:
        if design != "--draft":
            review(Path(directory).resolve(), design, "--draft" in names)
