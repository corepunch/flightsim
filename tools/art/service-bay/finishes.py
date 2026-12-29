"""Surface finishes and local vapour, entirely procedural so the master is portable."""

import bpy


def shader(name):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    tree = mat.node_tree
    tree.nodes.clear()
    def node(kind, x, y, **values):
        n = tree.nodes.new('ShaderNode'+kind)
        n.location = x, y
        for key, value in values.items():
            n.inputs[key].default_value = value
        return n
    return mat, node, tree.links.new


def finish(name, rgb, metal, rough, emit=0):
    mat, node, link = shader(name)
    color = (*rgb,1)
    mat.diffuse_color, mat.metallic, mat.roughness = color, metal, rough
    bs = node('BsdfPrincipled',0,300, Metallic=metal, Roughness=rough)
    bs.inputs['Base Color'].default_value = color
    link(bs.outputs[0],node('OutputMaterial',320,300).inputs['Surface'])
    if emit:
        bs.inputs['Emission Color'].default_value = color
        bs.inputs['Emission Strength'].default_value = emit
        return mat
    pos = node('TexCoord',-1200,0).outputs['Object']
    stain = node('TexNoise',-955,390,Scale=3.9,Detail=6.0,Roughness=.72,Distortion=.35)
    link(pos,stain.inputs['Vector'])
    patina = node('ValToRGB',-605,460)
    ramp = patina.color_ramp
    for p, k, stop in zip((.29,.70),(.44,1.19),ramp.elements):
        stop.position = p
        stop.color = (*(c*k for c in rgb),1)
    link(stain.outputs[0],patina.inputs[0])
    link(patina.outputs[0],bs.inputs['Base Color'])
    sheen = node('MapRange',-328,145)
    for pin,val in [('From Min',.28),('From Max',.73),('To Min',max(.06,rough-.14)),
                    ('To Max',rough+.19)]:
        sheen.inputs[pin].default_value = val
    link(stain.outputs[0],sheen.inputs[0])
    link(sheen.outputs[0],bs.inputs['Roughness'])
    grain = node('TexNoise',-935,-84,Scale=146,Detail=3.5,Roughness=.64)
    link(pos,grain.inputs['Vector'])
    bump = node('Bump',-559,-197,Strength=.24,Distance=.0011)
    link(grain.outputs[0],bump.inputs['Height'])
    link(bump.outputs[0],bs.inputs['Normal'])
    return mat


def finishes():
    return {name:finish(name,*values) for name,values in {
        'void':   ((.009,.011,.014),.32,.53),
        'rubber': ((.018,.021,.024),.08,.40),
        'iron':   ((.107,.117,.127),.78,.30),
        'steel':  ((.31,.32,.32),.83,.26),
        'deck':   ((.216,.215,.198),.74,.22),
        'nickel': ((.65,.68,.69),.94,.165),
        'copper': ((.325,.180,.116),.79,.30),
        'gold':   ((.56,.31,.098),.68,.275),
        'bone':   ((.59,.552,.438),.24,.39),
        'ash':    ((.275,.267,.241),.45,.34),
        'oxide':  ((.214,.047,.029),.45,.34),
        'glass':  ((.48,.745,1.0),.19,.25,2.55),
        'lamp':   ((.65,.865,1.0),.16,.19,14.0),
        'go':     ((.054,1.0,.22),0,.20,6.0),
    }.items()}


def haze():
    mat, node, link = shader('Suspended moisture')
    fog = node('VolumeScatter',0,0,Color=(.66,.82,.94,1),Density=.016,Anisotropy=.28)
    link(fog.outputs[0],node('OutputMaterial',260,0).inputs['Volume'])
    return mat


def vapour():
    mat, node, link = shader('Condensate')
    pos = node('TexCoord',-1160,210).outputs['Generated']
    radius = node('VectorMath',-924,360)
    radius.operation = 'DISTANCE'
    radius.inputs[1].default_value = (.5,.5,.5)
    link(pos,radius.inputs[0])
    cloud = node('TexNoise',-946,40,Scale=3.9,Detail=6.0,Roughness=.67,Distortion=.54)
    link(pos,cloud.inputs['Vector'])
    falloff = node('Math',-654,284)
    falloff.operation = 'MULTIPLY'
    falloff.inputs[1].default_value = .83
    link(radius.outputs['Value'],falloff.inputs[0])
    shape = node('Math',-445,102)
    shape.operation = 'SUBTRACT'
    link(cloud.outputs[0],shape.inputs[0])
    link(falloff.outputs[0],shape.inputs[1])
    density = node('MapRange',-227,170)
    for pin,val in [('From Min',.244),('From Max',.60),('To Max',5.7)]:
        density.inputs[pin].default_value = val
    link(shape.outputs[0],density.inputs[0])
    vol = node('VolumeScatter',15,120,Color=(.81,.865,.93,1),Anisotropy=.16)
    link(density.outputs[0],vol.inputs['Density'])
    link(vol.outputs[0],node('OutputMaterial',264,120).inputs['Volume'])
    return mat
