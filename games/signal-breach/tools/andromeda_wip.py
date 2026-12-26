"""Prepare the private Cold Return deck and material set outside the app bundle."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import uuid

from PIL import Image, ImageOps

import cold_return
from cold_return_floor import TRIMS
from cold_return_props import paint_atlas
from cold_return_radiosity import bake
from cold_return_tactics import compile_grid
from pressure_surfaces import stage_surfaces

GAME = Path(__file__).resolve().parents[1]
LOCAL = GAME.parents[1] / "build" / "SignalBreach" / "Private"
BUNDLE = "com.corepunch.spacefight.signalbreach"
STUDY = "Andromeda-v1"

# Cold Return's private material bindings.
BASE = {
    "industrial/foundry": "floors/u_floor_trimmed2",
    "industrial/oxide": "walls/u_pan1_55",
    "masonry/basalt": "walls/u_pan_x3",
    "industrial/grate": "floors/u_floor_gr8_1b",
    "industrial/hazard": "trim/u_trm16_1",
    "industrial/zinc": "trim/ubase_trim7",
    "industrial/ochre": "walls/ubase_xpanorange",
    "industrial/skirting": "trim/ubase_cable2b",
    "industrial/ceramic": "walls/ubase6",
}
DECKS = {
    "andromeda-floor/pressure": "floors/u_floor_pan1",
    "andromeda-floor/intake": "floors/u_floor_trimmed",
    "andromeda-floor/warm-bypass": "floors/u_floor_gr8_3",
    "andromeda-floor/bridge": "floors/u_floor_gr8_2",
    "andromeda-floor/reactor": "floors/u_floor_pan5",
    "andromeda-floor/recovery": "floors/u_floor3_plat1",
    "andromeda-floor/loading-lane": "floors/u_floor_des_mark",
    "andromeda-floor/work-pad": "floors/u_floor_pan3",
    "andromeda-floor/service-lane": "floors/u_floor_mark_blue",
    "andromeda-floor/lift": "floors/u_floor_pad1",
}
LIGHTS = {
    "panel-cyan": ("u_lamp5_blue", "u_lamp5_blue_blend"),
    "strip-cyan": ("u_lamplong1_blue", "u_lamplong1_blue_blend"),
    "strip-amber": ("u_thinline1_or", "u_thinline1_or_blend"),
}
WALL_LAMPS = {
    "andromeda-lamp/blue": ("u_lamp3_blue", "u_lamp3_blue_blend"),
    "andromeda-lamp/amber": ("u_lamp3_or", "u_lamp3_or_blend"),
    "andromeda-lamp/guide-blue": ("u_lamp4_blue", "u_lamp4_blue_blend"),
    "andromeda-lamp/guide-amber": ("u_lamp4_or", "u_lamp4_or_blend"),
    "andromeda-lamp/gate": ("u_lamp7_blue", "u_lamp7_blue_blend"),
    "andromeda-lamp/work": ("u_lamp5", "u_lamp5_blend"),
    "andromeda-lamp/exit": ("u_lamplong1_gr", "u_lamplong1_gr_blend"),
}
# The screen quads use a 2 × 2 atlas. The two TGA masks use GE128.
CELLS = ("grates/u_gr8_13.tga", "grates/u_gr8_4.tga",
         "walls/u_pan_x3.jpg", "floors/u_floor_gr8_1b.jpg")


def files():
    roles = {k: v+".jpg" for k,v in (BASE|DECKS).items()}
    for role,(name,_) in TRIMS.items():
        roles[cold_return.floor_key(role)]="trim/"+name+".jpg"
    for role, (base, mask) in LIGHTS.items():
        roles["lights/"+role] = "lights/"+base+".jpg"
        roles["lights/"+role+"-emit"] = "lights/"+mask+".jpg"
    for key,(base,mask) in WALL_LAMPS.items():
        roles[key]="lights/"+base+".jpg"
        roles[key+"-emit"]="lights/"+mask+".jpg"
    return roles


def stage(pack, output):
    roles = files()
    inputs = {n: pack / "textures" / ("andromeda_"+n) for n in set(roles.values()) | set(CELLS)}
    for src in inputs.values():
        if not src.is_file(): raise FileNotFoundError(f"Missing material: {src}")
    output.mkdir(parents=True, exist_ok=True)
    # Validate/convert away from the destination; all original files are read-only.
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        tmp = Path(tmp)
        names = {path: path.replace("/","_") for path in roles.values()}
        for name, dst in names.items():
            src = inputs[name]
            with Image.open(src) as tile:
                for stem,size in TRIMS.values():
                    if name=="trim/"+stem+".jpg" and tile.size!=size:
                        raise ValueError(f"{name} has unexpected width/height")
                tile.verify()
            shutil.copyfile(src, tmp / dst)
        atlas = Image.new("RGBA", (512,512))
        for i,name in enumerate(CELLS):
            with Image.open(inputs[name]) as tile:
                if name.endswith(".tga") and "A" not in tile.getbands():
                    raise ValueError(f"{name} must supply an alpha mask")
                cell = ImageOps.fit(tile.convert("RGBA"), (256,256), method=Image.Resampling.LANCZOS)
                if name.endswith(".tga"):
                    cell.putalpha(cell.getchannel("A").point(lambda x: 255 if x >= 128 else 0))
                atlas.paste(cell, (256*(i%2),256*(i//2)))
        atlas.save(tmp/"service-panels.png")
        mapping = {k:names[p] for k,p in roles.items()}
        mapping["industrial/service-panels"]="service-panels.png"
        mapping["industrial/prop-detail"]="prop-detail.png"
        paint_atlas(tmp/mapping["industrial/prop-detail"])
        stage_surfaces(tmp,mapping)
        level=cold_return.load()
        level["tactics"]=compile_grid(level)
        bake(level,tmp,mapping)
        (tmp/"cold-return.json").write_text(json.dumps(level,separators=(",",":")))
        (tmp/"materials.json").write_text(json.dumps(mapping, sort_keys=True))
        # Publish manifest last; an incomplete set cannot be opted into.
        manifest=output/"materials.json"
        previous=set(json.loads(manifest.read_text()).values()) if manifest.is_file() else set()
        manifest.unlink(missing_ok=True)
        # Retire only old generated texture copies. Some roles share one source file.
        for name in previous-set(mapping.values()):
            if (isinstance(name,str) and Path(name).name==name and name.endswith(".jpg")
                    and name.startswith(("floors_","lights_","trim_","walls_"))):
                (output/name).unlink(missing_ok=True)
        for dst in sorted(set(mapping.values())): (tmp/dst).replace(output/dst)
        (tmp/"cold-return-lightmap.png").replace(output/"cold-return-lightmap.png")
        (tmp/"cold-return.json").replace(output/"cold-return.json")
        (tmp/"materials.json").replace(output/"materials.json")
    return len(inputs),len(mapping)


def simulator_data(udid):
    udid = str(uuid.UUID(udid))  # never target an ambiguous 'booted' device
    p = subprocess.run(["xcrun","simctl","get_app_container",udid,BUNDLE,"data"],
                       check=True,capture_output=True,text=True)
    data = Path(p.stdout.strip())
    if not data.is_absolute() or not data.is_dir(): raise ValueError("No simulator game data container")
    return data/"Library/Application Support"/STUDY


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--pack", type=Path, default=Path.home()/"Documents/ts_andromeda")
    cli.add_argument("--simulator", metavar="UDID", help="also stage in the installed app's *data* container")
    args = cli.parse_args()
    count,roles=stage(args.pack,LOCAL/STUDY)
    if args.simulator: stage(args.pack,simulator_data(args.simulator))
    print(f"Staged {count} source textures for {roles} material bindings. No app build or launch.")
