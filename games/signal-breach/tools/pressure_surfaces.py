"""Stage the Pressure Lock paint over private Andromeda metal and floor finishes."""
from pathlib import Path

from PIL import Image, ImageChops
from pressure_surface_guide import REGIONS, SIZE

# A fitted wall bay and one mirrored sliding leaf. Both deck skins tile over
# the existing four-metre grid. Only the light slots receive emission maps.
SURFACES = {
    "pressure/wall": ("wall", "industrial/oxide", (512,256)),
    "pressure/leaf": ("leaf", "industrial/ceramic", (256,512)),
    "andromeda-floor/pressure": ("deck", "andromeda-floor/pressure", (512,512)),
    "andromeda-floor/pressure-work": ("pad", "andromeda-floor/work-pad", (512,512)),
    "andromeda-floor/loading-lane": ("deck", "andromeda-floor/loading-lane", (512,512)),
}
LENSES = {
    "wall": [(800,45,1326,69),(618,154,649,350),(1464,154,1495,350)],
    "leaf": [(40,97,68,401),(40,622,68,932),(448,481,496,542)],
}


def stage_surfaces(directory, mapping):
    with Image.open(Path(__file__).resolve().parents[1]/"art/PressureSurfacesPaint.png") as master:
        if master.size != SIZE:
            raise ValueError(f"Pressure paint must align with the {SIZE} UV guide")
        source=dict(mapping)
        for role,(island,base,size) in SURFACES.items():
            bounds=REGIONS[island]
            coat=master.crop(bounds).convert("RGB").resize(size,Image.Resampling.LANCZOS)
            with Image.open(directory/source[base]) as original:
                metal=original.convert("RGB").resize(size,Image.Resampling.LANCZOS)
            # Let the original tread and metal grain show through broad enamel
            # areas. Preserve the painted joints, bright trim and recessed vents.
            weight=160 if island in LENSES else 94
            opacity=coat.convert("L").point(lambda v:min(236,weight+abs(v-85)*1.6))
            finish=Image.composite(coat,metal,opacity)
            filename=role.replace("/","-")
            mapping[role]=filename+".png"
            finish.save(directory/mapping[role])
            if island in LENSES:
                light=Image.new("RGB",master.size)
                for rect in LENSES[island]:
                    light.paste(master.crop(rect),rect)
                light=light.crop(bounds).resize(size,Image.Resampling.LANCZOS)
                # Suppress the non-luminous rim surrounding each lens.
                mask=light.convert("L").point(lambda v:max(0,min(255,(v-112)*2)))
                glow=ImageChops.multiply(light,mask.convert("RGB"))
                mapping[role+"-emit"]=filename+"-emit.png"
                glow.save(directory/mapping[role+"-emit"])
