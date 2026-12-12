"""ÇAŞIR-AI preview renders (EEVEE). Usage inside Blender:
  RENDER_MODE = "assets" | "scene"   (set before exec, default "scene")
Outputs previews/blender_*.png
"""
import math
import os
import sys

import bpy
from mathutils import Vector

sys.path.insert(0, "/Users/notroot/casir-ai/blender/scripts")
import importlib
import common
importlib.reload(common)
from common import *  # noqa

PREV = f"{ROOT}/previews"
os.makedirs(PREV, exist_ok=True)
MODE = globals().get("RENDER_MODE", "scene")


def setup_render(res=(1600, 900), samples=48):
    sc = bpy.context.scene
    sc.render.engine = "BLENDER_EEVEE"
    sc.render.resolution_x, sc.render.resolution_y = res
    sc.render.resolution_percentage = 100
    ee = sc.eevee
    if hasattr(ee, "taa_render_samples"):
        ee.taa_render_samples = samples
    for attr, val in (("use_shadows", True), ("use_raytracing", True)):
        if hasattr(ee, attr):
            setattr(ee, attr, val)
    sc.view_settings.view_transform = "AgX"
    sc.view_settings.look = "AgX - Base Contrast" if "AgX - Base Contrast" in [i.identifier for i in sc.view_settings.bl_rna.properties["look"].enum_items] else "None"
    sc.render.image_settings.file_format = "PNG"
    sc.view_settings.exposure = -0.35


def setup_world():
    w = bpy.data.worlds.get("World") or bpy.data.worlds.new("World")
    bpy.context.scene.world = w
    w.use_nodes = True
    nt = w.node_tree
    nt.nodes.clear()
    env = nt.nodes.new("ShaderNodeTexEnvironment")
    env.image = load_image(f"{ASSETS}/materials/sky/kloofendal_48d_partly_cloudy_puresky_2k.hdr")
    mp = nt.nodes.new("ShaderNodeMapping")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    mp.inputs["Rotation"].default_value[2] = 0.0
    nt.links.new(tc.outputs["Generated"], mp.inputs["Vector"])
    nt.links.new(mp.outputs[0], env.inputs[0])
    bg = nt.nodes.new("ShaderNodeBackground")
    bg.inputs["Strength"].default_value = 0.6
    out = nt.nodes.new("ShaderNodeOutputWorld")
    nt.links.new(env.outputs[0], bg.inputs[0])
    nt.links.new(bg.outputs[0], out.inputs[0])
    sun = bpy.data.objects.get("Sun")
    if sun is None:
        sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
        bpy.context.scene.collection.objects.link(sun)
    sun.data.energy = 3.2
    sun.data.angle = math.radians(1.0)
    sun.data.color = (1.0, 0.96, 0.9)
    # match the sun pixel of the HDRI (u = 0.5947, elevation 48 deg); Blender equirect u = atan2(y, -x)/2pi + 0.5
    az = (0.5947 - 0.5) * math.tau
    el = math.radians(48.0)
    d = Vector((-math.cos(az) * math.cos(el), math.sin(az) * math.cos(el), math.sin(el)))
    sun.rotation_euler = (-d).to_track_quat("-Z", "Y").to_euler()


def camera(name, loc, target, lens=35):
    cam = bpy.data.objects.get(name)
    if cam is None:
        cam = bpy.data.objects.new(name, bpy.data.cameras.new(name))
        collection("Cameras").objects.link(cam)
    cam.location = loc
    d = Vector(target) - Vector(loc)
    cam.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = lens
    cam.data.clip_start = 0.01
    cam.data.clip_end = 9000
    bpy.context.scene.camera = cam
    return cam


def render(path):
    bpy.context.scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def only_collections(names):
    for c in bpy.context.scene.collection.children:
        c.hide_render = c.name not in names


def assets():
    setup_render((1600, 900), 32)
    setup_world()
    only_collections(["Assets_Plants", "Assets_Mushrooms", "Assets_Rocks", "Assets_Grass", "Cameras", "Preview_Ground"])
    g = collection("Preview_Ground")
    if not g.objects:
        bpy.ops.mesh.primitive_plane_add(size=40, location=(4, 6, 0))
        p = bpy.context.active_object
        for c in p.users_collection:
            c.objects.unlink(p)
        g.objects.link(p)
        p.data.materials.append(bpy.data.materials["M_Terrain"])
    camera("Cam_Plants", (2.6, -0.6, 1.0), (2.6, 4, 0.5), 32)
    render(f"{PREV}/blender_assets_plants.png")
    camera("Cam_Mush", (0.5, 1.45, 0.16), (0.5, 2.0, 0.02), 50)
    render(f"{PREV}/blender_assets_mushrooms.png")
    camera("Cam_Rocks", (4.0, 3.5, 1.6), (4.0, 8.5, 0.2), 35)
    render(f"{PREV}/blender_assets_rocks_grass.png")
    g.hide_render = True


def scene():
    setup_render((1600, 900), 48)
    setup_world()
    only_collections(["Terrain", "Cameras"])
    T = bpy.data.objects["Terrain_Main"]
    import numpy as np
    H = np.fromfile(f"{ASSETS}/terrain/heightmap.r32", "<f4").reshape(RES, RES)

    def h(x, y):  # Blender coords -> height
        i, j = int(round(x + HALF)), int(round(-y + HALF))
        return float(H[min(max(j, 0), RES - 1), min(max(i, 0), RES - 1)])

    shots = {
        "ground": ((2.0, -3.0), 0.35, (0.0, 3.0), 0.0, 28),
        "oblique": ((-30.0, -45.0), 22.0, (5.0, 10.0), 0.0, 30),
        "topdown": ((0.0, -0.01), 45.0, (0.0, 0.0), 0.0, 35),
        "vista": ((-120.0, -160.0), 14.0, (60.0, 120.0), 10.0, 24),
    }
    for name, ((x, y), above, (tx, ty), tz_above, lens) in shots.items():
        loc = (x, y, h(x, y) + above)
        tgt = (tx, ty, h(tx, ty) + tz_above)
        camera(f"Cam_{name}", loc, tgt, lens)
        render(f"{PREV}/blender_scene_{name}.png")


if MODE == "assets":
    assets()
else:
    scene()
bpy.ops.wm.save_as_mainfile(filepath=BLEND)
result = {"mode": MODE, "files": sorted(f for f in os.listdir(PREV) if f.startswith("blender_"))}
