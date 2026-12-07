"""Bake unit prototypes with the frontier buildings' render stage.

Run in the project root with Blender:
    blender -b -t 8 --python-exit-code 1 -P tools/bake_frontier_outpost_units.py
"""

import json
from pathlib import Path
import sys
import tempfile

import bpy

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))

import bake_frontier_outpost as art
from frontier_outpost_allied_models import footman, peasant, rifleman
from frontier_outpost_special_models import grunt, headhunter, mountain_king


UNIT_MATERIALS = {
    "unit steel": "#858883",
    "unit steel light": "#c5ccbd",
    "unit steel dark": "#4d585a",
    "unit leather": "#6d4630",
    "unit skin": "#c99567",
    "unit skin shadow": "#936648",
    "unit hair": "#633a29",
    "unit rust": "#ad5330",
    "unit olive": "#81945b",
    "unit bone": "#e7d0a0",
    "unit cloth dark": "#203d3c",
}


def main():
    output = art.OUTPUT / "units"
    output.mkdir(parents=True, exist_ok=True)
    art.MATERIALS.update(UNIT_MATERIALS)
    scene, camera = art.create_render_stage()
    models = [
        ("footman", footman, 1.10),
        ("peasant", peasant, 1.08),
        ("mountain_king", mountain_king, 1.14),
        ("headhunter", headhunter, 1.22),
        ("rifleman", rifleman, 1.06),
        ("grunt", grunt, 1.10),
    ]
    collections = []
    feet = {}
    with tempfile.TemporaryDirectory(prefix="frontier-outpost-units-") as scratch:
        render_path = Path(scratch) / "uncropped.png"
        for name, build, focus in models:
            collection = bpy.data.collections.new(name)
            art.MODEL_COLLECTION = collection
            build(art)
            collections.append(collection)
            feet[name] = art.render(scene, camera, name, collection, focus, render_path, output)

    (output / "feet.json").write_text(json.dumps(feet, indent=2) + "\n", encoding="utf-8")

    for index, collection in enumerate(collections):
        scene.collection.children.link(collection)
        for obj in collection.objects:
            obj.location.x += index * 3.0

    sheet_center = (len(collections) - 1) * 1.5
    camera.location = art.point(sheet_center + 5.0, 10, 15)
    camera.rotation_euler = (art.point(sheet_center, 1.1, 0) - camera.location).to_track_quat("-Z", "Y").to_euler()
    camera.data.ortho_scale = len(collections) * 3.0
    scene.render.filepath = "//units_sheet.png"
    bpy.context.preferences.filepaths.save_version = 0
    for screen in bpy.data.screens:
        for area in screen.areas:
            if area.type == "VIEW_3D":
                area.spaces.active.region_3d.view_perspective = "CAMERA"
    bpy.ops.wm.save_as_mainfile(filepath=str(art.OUTPUT / "source" / "units.blend"), compress=True)


if __name__ == "__main__":
    main()
