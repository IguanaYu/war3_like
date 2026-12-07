"""Build editable frontier models and bake orthographic sprites with Blender.

Run from the project root:
    blender -b -t 8 -P tools/bake_frontier_outpost.py
"""

from pathlib import Path
import json
import math
import random
import struct
import sys
import tempfile
import zlib

import bmesh
import bpy
import numpy as np
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Vector


OUTPUT = Path(__file__).resolve().parents[1] / "assets" / "frontier_outpost"
RENDER_SIZE = 768
ORTHO_SPAN = 12.0
ELEVATION = math.radians(35)
YAW = math.atan(0.30)
PALISADE_SPAN = 3.6
MATERIALS = {
    "sandstone": "#c7b396",
    "light stone": "#decaab",
    "mortar": "#77634f",
    "stone gray": "#ad977a",
    "deep stone": "#917d62",
    "plaster": "#c6b59a",
    "pitch": "#3c2e23",
    "beam": "#64422b",
    "oak": "#916238",
    "oak light": "#ac7a46",
    "pale oak": "#bd8f5a",
    "iron": "#516064",
    "brass": "#b98d50",
    "roof": "#285f54",
    "roof dark": "#1b453f",
    "roof middle": "#367567",
    "roof light": "#5a9282",
    "cloth": "#2c7365",
    "gold stitching": "#d1a961",
    "window dark": "#3a3830",
    "lantern": "#e7a35b",
    "linen": "#b9a482",
    "orc hide": "#a45d40",
    "orc hide dark": "#653c30",
    "orc hide light": "#be774f",
    "orc bone": "#dfc69b",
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
PALETTE = {}
MODEL_COLLECTION = None
RNG = random.Random(221)


def point(x, y, depth):
    return Vector((x, -depth, y))


def linear_srgb(component):
    return component / 12.92 if component <= 0.04045 else ((component + 0.055) / 1.055) ** 2.4


def materials():
    for name, color in MATERIALS.items():
        srgb = [int(color[at : at + 2], 16) / 255 for at in (1, 3, 5)]
        base = (*map(linear_srgb, srgb), 1)
        mat = bpy.data.materials.new(name)
        mat.diffuse_color = base
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if name == "lantern":
            bsdf.inputs["Base Color"].default_value = base
        else:
            nodes = mat.node_tree.nodes
            links = mat.node_tree.links
            tex_coords = nodes.new("ShaderNodeTexCoord")
            noise = nodes.new("ShaderNodeTexNoise")
            noise.inputs["Scale"].default_value = 4.7
            noise.inputs["Detail"].default_value = 2.0
            ramp = nodes.new("ShaderNodeValToRGB")
            ramp.color_ramp.elements[0].position = 0.12
            ramp.color_ramp.elements[0].color = (*(value * 0.64 for value in base[:3]), 1)
            ramp.color_ramp.elements[1].position = 0.89
            ramp.color_ramp.elements[1].color = (*(value * 1.22 for value in base[:3]), 1)
            links.new(tex_coords.outputs["Object"], noise.inputs["Vector"])
            links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
            links.new(ramp.outputs["Color"], bsdf.inputs["Base Color"])
        bsdf.inputs["Roughness"].default_value = 0.78
        if name == "lantern":
            bsdf.inputs["Emission Color"].default_value = base
            bsdf.inputs["Emission Strength"].default_value = 0.8
        PALETTE[name] = mat


def finish(obj, name, material, bevel=0.0):
    obj.name = name
    obj.data.materials.append(PALETTE[material])
    MODEL_COLLECTION.objects.link(obj)
    for collection in tuple(obj.users_collection):
        if collection != MODEL_COLLECTION:
            collection.objects.unlink(obj)
    if bevel > 0.0:
        modifier = obj.modifiers.new("Softened edges", "BEVEL")
        modifier.width = bevel
        modifier.segments = 1
        modifier.affect = "EDGES"
    return obj


def box(name, pos, size, material, bevel=0.03):
    x, y, z = size
    vertices = [
        point(sx * x / 2, sy * y / 2, sz * z / 2)
        for sz in (-1, 1)
        for sy in (-1, 1)
        for sx in (-1, 1)
    ]
    faces = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    obj = make_mesh(name, vertices, faces, material, bevel)
    obj.location = point(*pos)
    return obj


def make_mesh(name, vertices, faces, material, bevel=0.0):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    topology = bmesh.new()
    topology.from_mesh(mesh)
    bmesh.ops.recalc_face_normals(topology, faces=list(topology.faces))
    topology.to_mesh(mesh)
    topology.free()
    return finish(bpy.data.objects.new(name, mesh), name, material, bevel)


def beam(name, start, end, width, depth, material="beam"):
    start_pos = point(*start)
    end_pos = point(*end)
    obj = box(name, (0, 0, 0), (width, (end_pos - start_pos).length, depth), material, width * 0.075)
    obj.location = (start_pos + end_pos) / 2
    obj.rotation_mode = "QUATERNION"
    obj.rotation_quaternion = (end_pos - start_pos).to_track_quat("Z", "Y")


def solid(name, xy, front, back, material, bevel=0.0):
    count = len(xy)
    vertices = [point(x, y, z) for z in (front, back) for x, y in xy]
    faces = [tuple(range(count)), tuple(reversed(range(count, 2 * count)))]
    for side in range(count):
        following = (side + 1) % count
        faces.append((side, following, following + count, side + count))
    return make_mesh(name, vertices, faces, material, bevel)


def cylinder(name, pos, radius, depth, material, sides=10, radius_top=None):
    if radius_top is None:
        radius_top = radius
    vertices = [
        point(r * math.cos(math.tau * side / sides), y, r * math.sin(math.tau * side / sides))
        for r, y in ((radius, -depth / 2), (radius_top, depth / 2))
        for side in range(sides)
    ]
    faces = [tuple(range(sides)), tuple(reversed(range(sides, sides * 2)))]
    for side in range(sides):
        following = (side + 1) % sides
        faces.append((side, following, following + sides, side + sides))
    obj = make_mesh(name, vertices, faces, material, 0.012)
    obj.location = point(*pos)


def roof_panel(name, points, material, thickness):
    vertices = [Vector(vertex) for vertex in points]
    normal = (vertices[1] - vertices[0]).cross(vertices[2] - vertices[0])
    if normal.z < 0:
        vertices.reverse()
    panel = make_mesh(name, vertices, [tuple(range(len(vertices)))], material)
    shell = panel.modifiers.new("Slate thickness", "SOLIDIFY")
    shell.thickness = thickness
    shell.offset = 0


def roof(x, top_of_wall, z, width, depth, rise, ridge_length):
    """Use a hip with visible overlapping slate courses and pale verge trim."""
    x_half = width / 2
    z_half = depth / 2
    x_ridge = ridge_length / 2
    faces = [
        ((-x_half, z_half), (x_half, z_half), (-x_ridge, 0), (x_ridge, 0)),
        ((x_half, -z_half), (-x_half, -z_half), (x_ridge, 0), (-x_ridge, 0)),
        ((-x_half, -z_half), (-x_half, z_half), (-x_ridge, 0), (-x_ridge, 0)),
        ((x_half, z_half), (x_half, -z_half), (x_ridge, 0), (x_ridge, 0)),
    ]
    for left, right, upper_left, upper_right in faces:
        def roof_point(along, up, gap=0.0):
            first = Vector(left).lerp(Vector(upper_left), up)
            second = Vector(right).lerp(Vector(upper_right), up)
            position = first.lerp(second, along)
            return point(x + position.x, top_of_wall + up * rise + gap, z + position.y)

        corners = ((0, 0), (1, 0), (1, 1), (0, 1))
        face_edges = list(dict.fromkeys(tuple(roof_point(a, t)) for a, t in corners))
        roof_panel("Roof underlay", face_edges, "roof dark", 0.038)

        tile_count = math.ceil((Vector(right) - Vector(left)).length / 0.68)
        for row in range(5):
            start = row / 5
            end = min(1, (row + 1) / 5 + 0.022)
            stagger = row % 2 * 0.5
            for column in range(-1, tile_count):
                a = max(0, (column + stagger + 0.02) / tile_count)
                b = min(1, (column + stagger + 0.97) / tile_count)
                if b - a < 0.015:
                    continue
                gap = 0.107 - row * 0.014
                face = [roof_point(a, start, gap), roof_point(b, start, gap),
                        roof_point(b, end, gap), roof_point(a, end, gap)]
                if (face[-1] - face[-2]).length_squared < 1e-7:
                    face.pop()
                tone = RNG.choices(["roof", "roof middle", "roof dark", "roof light"], [51, 26, 17, 6])[0]
                roof_panel("Slate course", face, tone, 0.069)

        beam(
            "Eave",
            (x + left[0], top_of_wall - 0.055, z + left[1]),
            (x + right[0], top_of_wall - 0.055, z + right[1]),
            0.14,
            0.16,
            "beam",
        )
        beam(
            "Hip cap",
            (x + left[0], top_of_wall + 0.04, z + left[1]),
            (x + upper_left[0], top_of_wall + rise + 0.04, z + upper_left[1]),
            0.11,
            0.12,
            "roof light",
        )
    box("Ridge cap", (x, top_of_wall + rise + 0.06, z), (ridge_length + 0.15, 0.18, 0.22), "roof middle")


def banner(x, y, z, width, height):
    box("Banner rail", (x, y, z), (width + 0.27, 0.09, 0.1), "brass")
    hem = [(x - width / 2, y - 0.02), (x + width / 2, y - 0.02),
           (x + width / 2, y - height + 0.22), (x, y - height), (x - width / 2, y - height + 0.22)]
    solid("Teal garrison cloth", hem, z + 0.035, z - 0.035, "cloth")
    box("Banner stitch", (x, y - 0.16, z + 0.038), (width * 0.86, 0.05, 0.025), "gold stitching", 0.005)
    box("Embroidered pennant diamond", (x, y - 0.47, z + 0.04), (0.20, 0.20, 0.025),
        "gold stitching", 0.006).rotation_euler.y = math.pi / 4


def window(x, y, z, width, height):
    box("Window recess", (x, y, z), (width + 0.17, height + 0.15, 0.12), "pitch")
    box("Warm window", (x, y, z + 0.071), (width, height, 0.023), "lantern", 0.006)
    box("Window bar", (x, y, z + 0.096), (0.07, height + 0.07, 0.056), "beam", 0.01)
    box("Window sill", (x, y - height / 2 - 0.075, z + 0.08), (width + 0.24, 0.10, 0.22), "light stone")


def lantern(x, y, z):
    box("Lantern bracket", (x, y + 0.16, z - 0.11), (0.16, 0.09, 0.33), "iron")
    box("Lantern glass", (x, y, z), (0.195, 0.29, 0.19), "lantern")
    for edge in (-1, 1):
        box("Lantern frame", (x + edge * 0.088, y, z + 0.097), (0.027, 0.31, 0.027), "iron", 0.003)
        box("Lantern cap", (x, y + edge * 0.16, z), (0.27, 0.08, 0.27), "iron", 0.012)


def gatehouse():
    spring = 2.05
    inner = 1.46
    outer = 1.88
    for direction in (-1, 1):
        x = direction * (inner + 0.49)
        box("Continuous gate pier", (x, 2.06, 0), (0.98, 4.12, 2.67), "mortar", 0.036)
        box("Pier foundation", (x, 0.15, 0), (1.08, 0.30, 2.8), "deep stone", 0.045)
        for row in range(9):
            y = 0.37 + row * 0.433
            tone = RNG.choice(["sandstone", "light stone", "stone gray"])
            box("Pier front block", (x, y, 1.33), (0.95, 0.401, 0.18), tone, 0.035)
            for i in range(3):
                box("Pier return", (x + direction * 0.469, y, -0.86 + i * 0.86),
                    (0.16, 0.4, 0.82), RNG.choice(["stone gray", "sandstone", "deep stone"]), 0.031)
        box("Springing block", (direction * 1.73, spring - 0.04, 0), (0.56, 0.22, 2.89), "light stone")
        lantern(direction * 2.12, 1.65, 1.58)

    for i in range(9):
        start = math.pi * i / 9 + 0.013
        end = math.pi * (i + 1) / 9 - 0.013
        tone = "light stone" if i in (1, 4, 7) else "sandstone"
        arch = [(radius * math.cos(angle), spring + radius * math.sin(angle))
                for radius, angle in ((inner, start), (outer, start), (outer, end), (inner, end))]
        solid("Arch voussoir", arch, 1.47, -1.36, tone, 0.032)

    for side in (-1, 1):
        spandrel = [(side * outer, spring), (side * 2.44, spring), (side * 2.44, 4.14), (0, 4.14)]
        spandrel.extend(
            (side * (outer + 0.07) * math.cos(angle), spring + (outer + 0.07) * math.sin(angle))
            for angle in (math.pi / 2, math.pi / 3, math.pi / 6)
        )
        solid("Arch infill", spandrel, 1.29, -1.33, "deep stone")

    box("Gate timber sill", (0, 4.00, 0), (5.04, 0.27, 2.78), "beam", 0.042)
    box("Guardhouse walls", (0, 4.57, 0), (4.91, 1.05, 2.62), "plaster")
    for x in (-2.39, -1.31, 1.31, 2.39):
        for z in (-1.32, 1.32):
            box("Guardhouse post", (x, 4.60, z), (0.17, 1.21, 0.18), "beam", 0.025)
    for x in (-1.83, 1.80):
        window(x, 4.58, 1.36, 0.52, 0.52)
    box("Guardhouse top plate", (0, 5.06, 0), (5.08, 0.21, 2.77), "pitch")
    roof(0, 5.16, 0, 5.81, 3.41, 1.12, 4.27)
    banner(0, 4.99, 1.51, 0.89, 1.03)


def watchtower():
    box("Tower flagstone footing", (0, 0.14, 0), (2.42, 0.28, 2.28), "deep stone", 0.067)
    box("Tower stone core", (0, 0.66, 0), (2.19, 0.84, 2.02), "mortar")
    for row in range(2):
        for i in range(3):
            y = 0.45 + row * 0.41
            offset = -0.72 + i * 0.72
            tone = RNG.choice(["sandstone", "stone gray", "light stone"])
            box("Plinth block", (offset, y, 1.005), (0.693, 0.37, 0.14), tone, 0.037)
            box("Plinth return", (1.085, y, offset * 0.9), (0.14, 0.37, 0.63), tone, 0.037)
    box("Tower shaft", (0, 2.64, 0), (1.96, 3.48, 1.82), "plaster")
    for x in (-0.94, 0.94):
        for z in (-0.87, 0.87):
            box("Tower upright", (x, 2.71, z), (0.20, 3.58, 0.20), "beam")
    for y in (1.22, 2.55, 3.94):
        box("Tower tie beam", (0, y, 0), (2.04, 0.15, 1.94), "beam")
    beam("Tower front brace", (-0.9, 2.55, 0.965), (0.9, 3.93, 0.965), 0.13, 0.12)
    beam("Tower side brace", (1.02, 1.23, -0.8), (1.02, 2.55, 0.8), 0.12, 0.15)
    box("Tower door", (0, 0.78, 1.11), (0.82, 1.43, 0.16), "pitch")
    for i in range(3):
        box("Door plank", (-0.24 + i * 0.24, 0.77, 1.203), (0.219, 1.3, 0.10), "oak", 0.016)
    box("Door lintel", (0, 1.50, 1.22), (1.02, 0.12, 0.19), "light stone")
    box("Door latch", (0.18, 0.75, 1.28), (0.19, 0.06, 0.04), "iron", 0.01)
    lantern(-0.69, 1.50, 1.22)

    box("Watch room floor", (0, 4.48, 0), (2.86, 0.35, 2.64), "beam")
    box("Watch room", (0, 5.29, 0), (2.55, 1.34, 2.36), "plaster")
    for x in (-1.26, 1.26):
        for z in (-1.16, 1.16):
            box("Watch room corner", (x, 5.32, z), (0.20, 1.50, 0.20), "beam")
    for x in (-0.73, 0.73):
        window(x, 5.40, 1.21, 0.66, 0.65)
    box("Balcony sill", (0, 4.68, 1.27), (2.78, 0.13, 0.46), "oak")
    box("Balcony rail", (0, 5.00, 1.44), (2.79, 0.09, 0.11), "oak")
    for x in (-1.24, -0.65, 0, 0.65, 1.24):
        box("Balcony baluster", (x, 4.84, 1.44), (0.12, 0.34, 0.12), "beam", 0.012)
    banner(0, 4.67, 1.54, 0.63, 1.15)
    roof(0, 6.01, 0, 3.00, 2.79, 1.53, 0.88)
    cylinder("Ridgeline pin", (0, 7.70, 0), 0.072, 0.48, "brass", 6, 0.024)


def barracks():
    wall_top = 2.89
    door_x = -0.99
    door_width = 1.45
    front = 1.44
    box("Barracks slab", (0, 0.14, 0), (4.88, 0.28, 3.18), "deep stone", 0.07)
    box("Barracks side and back core", (0, 1.46, -0.27), (4.63, 2.82, 2.67), "mortar")
    box("Recessed doorway", (door_x, 1.26, 1.09), (door_width, 2.06, 0.14), "pitch")
    for side in (-1, 1):
        box("Door jamb", (door_x + side * door_width * 0.53, 1.32, front + 0.05),
            (0.19, 2.28, 0.24), "beam")
    box("Door lintel", (door_x, 2.45, front + 0.07), (1.88, 0.25, 0.35), "light stone")
    box("Worn threshold", (door_x, 0.22, front + 0.22), (1.62, 0.19, 0.55), "stone gray")

    stone = ("sandstone", "light stone", "stone gray", "deep stone")
    for row in range(5):
        y = 0.48 + row * 0.46
        for left, right, count in ((-2.34, -1.79, 1), (-0.20, 2.34, 3)):
            for column in range(count):
                width = (right - left) / count
                x = left + (column + 0.5) * width
                box("Barracks front block", (x, y, front - 0.075),
                    (width - 0.022, 0.424, 0.29), RNG.choice(stone), 0.047)
        for column in range(3):
            depth = -0.97 + column * 0.95
            for side in (-1, 1):
                box("Barracks stone return", (side * 2.31, y, depth), (0.24, 0.43, 0.925),
                    RNG.choice(stone), 0.040)

    for x in (-2.39, 2.39):
        box("Barracks corner plinth", (x, 0.22, front - 0.05), (0.47, 0.41, 0.52), "light stone")
        box("Barracks corner upright", (x, 1.53, front - 0.035), (0.28, 2.86, 0.37), "beam", 0.045)
    box("Barracks top plate", (0, 2.83, 0), (4.92, 0.33, 3.09), "beam", 0.04)
    roof(0, wall_top + 0.11, 0, 5.32, 3.68, 1.19, 3.48)
    box("Barracks chimney", (1.60, 4.04, -0.76), (0.62, 1.22, 0.71), "sandstone")
    box("Chimney stone cap", (1.60, 4.68, -0.76), (0.78, 0.19, 0.85), "light stone")
    box("Chimney mouth", (1.60, 4.79, -0.76), (0.42, 0.04, 0.47), "mortar")
    window(1.00, 1.86, front + 0.104, 0.57, 0.51)
    lantern(-1.96, 1.87, front + 0.26)
    banner(1.94, 2.46, front + 0.17, 0.60, 1.19)

    # Front porch awning marks the staffed door visually.
    near_left = (-1.94, 1.99, 2.43)
    near_right = (-0.04, 1.99, 2.43)
    back_left = (-1.94, 2.65, front + 0.08)
    back_right = (-0.04, 2.65, front + 0.08)
    roof_panel("Doorway canvas",
               [point(*corner) for corner in (near_left, near_right, back_right, back_left)],
               "linen", 0.042)
    for x in (-1.82, -0.17):
        beam("Awning support", (x, 0.16, 2.30), (x, 2.02, 2.30), 0.13, 0.14, "oak")
        roof_panel("Canvas trim", [point(x - 0.065, 1.997, 2.43), point(x + 0.065, 1.997, 2.43),
                  point(x + 0.065, 2.657, front + 0.08), point(x - 0.065, 2.657, front + 0.08)],
                  "cloth", 0.055)
    beam("Awning valance rail", near_left, near_right, 0.08, 0.10, "oak")


def palisade():
    width = PALISADE_SPAN
    box("Palisade bedding", (0, 0.21, 0), (width, 0.42, 0.68), "mortar", 0.05)
    for index in range(7):
        x = -width / 2 + 0.26 + index * 0.514
        box("Wall plinth block", (x, 0.28, 0.04), (0.49, 0.47, 0.67),
            RNG.choice(["stone gray", "sandstone", "deep stone"]), 0.039)
    for index in range(12):
        x = -1.65 + index * 0.30
        top = 1.50 + RNG.uniform(-0.06, 0.09)
        box("Vertical palisade plank", (x, (0.44 + top) / 2, 0), (0.275, top - 0.44, 0.31),
            RNG.choice(["oak", "oak", "beam", "oak light"]), 0.031)
    for x in (-1.61, 0, 1.61):
        box("Palisade upright", (x, 1.03, 0.02), (0.28, 1.37, 0.43), "beam", 0.032)
        box("Palisade post cap", (x, 1.73, 0.02), (0.35, 0.13, 0.49), "oak light")
    box("Palisade crossbar", (0, 0.88, 0.20), (width, 0.16, 0.12), "beam", 0.027)
    box("Palisade top rail", (0, 1.57, 0), (width, 0.14, 0.42), "oak light")


def crate(x, y, z, width, height, depth):
    box("Crate core", (x, y + height / 2, z), (width, height, depth), "pitch")
    for row in range(3):
        yy = y + height * (row + 0.5) / 3
        tone = RNG.choice(["oak", "oak light", "pale oak"])
        box("Crate front plank", (x, yy, z + depth / 2), (width, height / 3 - 0.028, 0.08), tone, 0.014)
        box("Crate side plank", (x + width / 2, yy, z), (0.08, height / 3 - 0.028, depth), tone, 0.014)
        box("Crate lid plank", (x, y + height, z + depth * (row - 1) / 3),
            (width, 0.079, depth / 3 - 0.023), tone, 0.013)
    for side in (-1, 1):
        box("Crate batten", (x + side * width * 0.39, y + height / 2, z + depth / 2 + 0.065),
            (0.12, height, 0.07), "beam", 0.018)
        box("Crate lid batten", (x + side * width * 0.39, y + height + 0.066, z),
            (0.12, 0.075, depth), "beam", 0.018)
    box("Crate brass latch", (x, y + height * 0.76, z + depth / 2 + 0.064),
        (0.14, 0.105, 0.05), "brass", 0.013)


def barrel(x, z, radius, height):
    cylinder("Cask base", (x, height * 0.18, z), radius * 0.83, height * 0.36, "oak", 11, radius)
    cylinder("Cask body", (x, height * 0.50, z), radius, height * 0.28, "oak light", 11)
    cylinder("Cask shoulder", (x, height * 0.82, z), radius, height * 0.36, "oak", 11, radius * 0.83)
    for y in (0.28, 0.72):
        cylinder("Cask hoop", (x, height * y, z), radius * 1.025, 0.09, "iron", 11)
    cylinder("Cask lid rim", (x, height + 0.01, z), radius * 0.84, 0.056, "beam", 11)
    cylinder("Cask lid", (x, height + 0.036, z), radius * 0.72, 0.018, "pale oak", 11)


def supplies():
    crate(-0.63, 0, -0.12, 1.22, 0.83, 1.14)
    crate(-0.75, 0.84, -0.16, 0.84, 0.59, 0.76)
    crate(0.67, 0, -0.26, 0.84, 0.63, 0.93)
    barrel(0.6, 0.52, 0.38, 0.99)
    barrel(1.29, 0.11, 0.33, 0.86)
    sack = box("Folded linen roll", (-0.37, 0.27, 0.78), (0.75, 0.43, 0.5), "linen", 0.13)
    sack.rotation_euler.z = -0.19
    box("Linen strap", (-0.33, 0.49, 0.78), (0.07, 0.042, 0.47), "beam", 0.016).rotation_euler.z = -0.19


def lighting(scene):
    world = bpy.data.worlds.new("Frontier overcast")
    world.use_nodes = True
    scene.world = world
    background = world.node_tree.nodes.get("Background")
    background.inputs["Color"].default_value = (0.43, 0.55, 0.65, 1)
    background.inputs["Strength"].default_value = 0.29
    for name, position, power, size, color in (
        ("Main softbox", (-7, 12, 8), 2960, 7, (1.0, 0.88, 0.72)),
        ("Cool fill", (8, 7, 7), 960, 11, (0.78, 0.87, 1.0)),
        ("Rim fill", (-2, 9, -9), 1520, 10, (0.88, 0.95, 1.0)),
    ):
        light = bpy.data.lights.new(name, "AREA")
        light.energy = power
        light.shape = "DISK"
        light.size = size
        light.color = color
        obj = bpy.data.objects.new(name, light)
        scene.collection.objects.link(obj)
        obj.location = point(*position)
        obj.rotation_euler = (point(0, 2.5, 0) - obj.location).to_track_quat("-Z", "Y").to_euler()


def rgb_png(path, rgba):
    """Write straight sRGB pixels with a lossless alpha crop."""
    height, width, _ = rgba.shape

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    pixels = b"".join(b"\0" + row.tobytes() for row in rgba)
    with path.open("wb") as stream:
        stream.write(b"\x89PNG\r\n\x1a\n")
        stream.write(chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)))
        stream.write(chunk(b"sRGB", b"\0"))
        stream.write(chunk(b"IDAT", zlib.compress(pixels, 9)))
        stream.write(chunk(b"IEND", b""))


def soften_sprite_edge(rgba):
    """Underpaint a two-pixel contact edge without altering opaque regions."""
    edge_radius = 2
    alpha = rgba[:, :, 3:4].astype(np.float32) / 255
    height, width, _ = alpha.shape
    padded = np.pad(alpha, ((edge_radius, edge_radius), (edge_radius, edge_radius), (0, 0)))
    expanded = alpha.copy()
    for dy in range(-edge_radius, edge_radius + 1):
        for dx in range(-edge_radius, edge_radius + 1):
            distance = math.hypot(dx, dy)
            if distance > edge_radius:
                continue
            y = edge_radius + dy
            x = edge_radius + dx
            weight = 0.83 if distance < 1.5 else 0.56
            np.maximum(expanded, padded[y:y + height, x:x + width] * weight, out=expanded)
    underpaint = expanded * (1 - alpha)
    final_alpha = alpha + underpaint
    ink = np.array([45, 36, 29], dtype=np.float32)
    mixed = (rgba[:, :, :3] * alpha + ink * underpaint) / np.maximum(final_alpha, 0.001)
    return np.rint(np.concatenate((mixed, final_alpha * 255), axis=2)).astype(np.uint8)


def render(scene, camera, name, collection, focus, render_path, output_dir=OUTPUT):
    scene.collection.children.link(collection)
    camera.location = point(
        24 * math.cos(ELEVATION) * math.sin(YAW),
        focus + 24 * math.sin(ELEVATION),
        24 * math.cos(ELEVATION) * math.cos(YAW),
    )
    camera.rotation_euler = (point(0, focus, 0) - camera.location).to_track_quat("-Z", "Y").to_euler()
    bpy.context.view_layer.update()
    origin = world_to_camera_view(scene, camera, point(0, 0, 0))
    scene.render.filepath = str(render_path)
    bpy.ops.render.render(write_still=True)

    image = bpy.data.images.load(str(render_path), check_existing=False)
    image.colorspace_settings.name = "Non-Color"
    image.alpha_mode = "STRAIGHT"
    raw = np.empty(RENDER_SIZE * RENDER_SIZE * 4, dtype=np.float32)
    image.pixels.foreach_get(raw)
    rgba = np.rint(np.clip(raw, 0, 1) * 255).astype(np.uint8).reshape((RENDER_SIZE, RENDER_SIZE, 4))[::-1]
    rgba = soften_sprite_edge(rgba)
    ys, xs = np.nonzero(rgba[:, :, 3] > 0)
    padding = 4
    left = max(0, xs.min() - padding)
    right = min(RENDER_SIZE, xs.max() + padding + 1)
    top = max(0, ys.min() - padding)
    bottom = min(RENDER_SIZE, ys.max() + padding + 1)
    rgb_png(output_dir / (name + ".png"), rgba[top:bottom, left:right])
    bpy.data.images.remove(image)
    scene.collection.children.unlink(collection)
    foot = (origin.x * RENDER_SIZE - left, (1 - origin.y) * RENDER_SIZE - top)
    print(f"ASSET {name} {right - left}x{bottom - top} foot=({foot[0]:.2f},{foot[1]:.2f})", flush=True)
    return foot


def create_render_stage():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 20
    scene.cycles.use_denoising = True
    scene.render.film_transparent = True
    scene.render.resolution_x = RENDER_SIZE
    scene.render.resolution_y = RENDER_SIZE
    scene.render.resolution_percentage = 100
    scene.render.image_settings.color_mode = "RGBA"
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.look = "AgX - Medium High Contrast"
    lighting(scene)
    camera = bpy.data.objects.new("RTS orthographic camera", bpy.data.cameras.new("RTS orthographic camera"))
    camera.data.type = "ORTHO"
    camera.data.ortho_scale = ORTHO_SPAN
    scene.collection.objects.link(camera)
    scene.camera = camera
    materials()
    return scene, camera


def main():
    global MODEL_COLLECTION
    sys.dont_write_bytecode = True
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from frontier_outpost_orc_barracks import orc_barracks
    from frontier_outpost_town_hall import town_hall

    source = OUTPUT / "source"
    source.mkdir(parents=True, exist_ok=True)
    scene, camera = create_render_stage()
    art = sys.modules[__name__]

    models = [
        ("gatehouse", gatehouse, 2.6),
        ("watchtower", watchtower, 3.57),
        ("barracks", barracks, 2.1),
        ("supplies", supplies, 0.60),
        ("palisade", palisade, 0.68),
        ("town_hall", lambda: town_hall(art), 2.74),
        ("orc_barracks", lambda: orc_barracks(art), 2.05),
    ]
    collections = []
    foot = {}
    with tempfile.TemporaryDirectory(prefix="frontier-outpost-") as scratch:
        render_path = Path(scratch) / "uncropped.png"
        for name, build, focus in models:
            MODEL_COLLECTION = bpy.data.collections.new(name.title())
            build()
            collections.append(MODEL_COLLECTION)
            foot[name] = render(scene, camera, name, MODEL_COLLECTION, focus, render_path)

    pixels_per_unit = RENDER_SIZE / ORTHO_SPAN
    span = PALISADE_SPAN * pixels_per_unit
    layout = {
        "foot": foot,
        "wall_step": (span * math.cos(YAW), span * math.sin(YAW) * math.sin(ELEVATION)),
        "road_dx_per_dy": -math.tan(YAW) / math.sin(ELEVATION),
    }
    (OUTPUT / "layout.json").write_text(json.dumps(layout, indent=2) + "\n", encoding="utf-8")

    # Keep all editable geometry spread out on a single sheet.
    for collection, x in zip(collections, (0, 6.9, 12.5, 18.2, 22.7, 29.1, 38.1)):
        scene.collection.children.link(collection)
        for obj in collection.objects:
            obj.location.x += x

    camera.location = point(30, 21, 28)
    camera.rotation_euler = (point(19.1, 2.4, 0) - camera.location).to_track_quat("-Z", "Y").to_euler()
    camera.data.ortho_scale = 47
    scene.render.filepath = "//models_sheet.png"
    bpy.context.preferences.filepaths.save_version = 0
    for _, screen in bpy.data.screens.items():
        for area in screen.areas:
            if area.type == "VIEW_3D":
                area.spaces.active.region_3d.view_perspective = "CAMERA"
    bpy.ops.wm.save_as_mainfile(filepath=str(source / "models.blend"), compress=True)


if __name__ == "__main__":
    main()
