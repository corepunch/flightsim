"""Rebuild Signal Breach's native models with Blender 5.2.

Usage: Blender -b --factory-startup --python-exit-code 1 \
    --python export-characters.py -- SOURCE_DIRECTORY OUTPUT_DIRECTORY
"""

import math
import sys
from pathlib import Path

import bpy

ACTORS = {
    "soldier": ("swat.glb", {"idle": "Idle_Gun_Pointing", "move": "Run_Shoot", "attack": "Idle_Gun_Shoot"}),
    "scout": ("scout.glb", {"idle": "Idle", "move": "Run", "attack": "Shoot"}),
    "striker": ("striker.glb", {"idle": "Idle", "move": "Run", "attack": "Attack"}),
    "heavy": ("heavy.glb", {"idle": "Idle", "move": "Run", "attack": "Shoot"}),
}


def export_actor(source: Path, output: Path, name: str, clips: dict[str, str]) -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(source))
    scene = bpy.context.scene
    armature, = [obj for obj in scene.objects if obj.type == "ARMATURE"]
    animation = armature.animation_data
    actions = {a.name.rsplit("|", 1)[-1]: a for a in bpy.data.actions}
    for track in animation.nla_tracks:
        track.mute = True
    # The glTF imports leaf helper objects for its bone tips. The actual character
    # skeleton is exported from the armature; these marker empties are unnecessary.
    for obj in tuple(scene.objects):
        if obj.type == "EMPTY" and obj.name.endswith("_end"):
            bpy.data.objects.remove(obj, do_unlink=True)
    for output_name, action_name in clips.items():
        action = actions[action_name]
        animation.action = action
        animation.action_slot = action.slots[0]
        scene.frame_start = math.floor(action.frame_range[0])
        scene.frame_end = math.ceil(action.frame_range[1])
        scene.frame_set(scene.frame_start)
        result = bpy.ops.wm.usd_export(
            filepath=str(output / f"{name}-{output_name}.usdz"),
            export_animation=True,
            export_armatures=True,
            export_materials=True,
            export_mesh_colors=True,
            merge_parent_xform=False,
            convert_orientation=True,
            export_global_forward_selection="Z",
            export_global_up_selection="Y",
            generate_preview_surface=True,
        )
        if result != {"FINISHED"}:
            raise RuntimeError(f"USD export failed for {name}/{action_name}: {result}")
        print(f"Exported {name}/{output_name} from {action_name}", flush=True)


def main() -> None:
    source, output = (Path(arg).resolve() for arg in sys.argv[sys.argv.index("--") + 1:])
    output.mkdir(parents=True, exist_ok=True)
    for name, (filename, clips) in ACTORS.items():
        export_actor(source / filename, output, name, clips)


if __name__ == "__main__":
    main()
