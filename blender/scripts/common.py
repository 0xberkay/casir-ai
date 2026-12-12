"""Shared helpers for ÇAŞIR-AI Blender build scripts.

Run any script inside Blender, e.g. via Blender MCP `execute_blender_code_for_cli`
with code `exec(open('/Users/notroot/casir-ai/blender/scripts/02_terrain.py').read())`,
or headless: blender -b blender/terrain.blend --python blender/scripts/02_terrain.py
"""
import os

import bpy

ROOT = "/Users/notroot/casir-ai"
ASSETS = f"{ROOT}/assets"
BLEND = f"{ROOT}/blender/terrain.blend"

# Terrain contract (shared with Godot: scripts/environment/terrain_data.gd)
SIZE_M = 500.0          # metres per side
RES = 501               # samples per side (1 m spacing)
HALF = SIZE_M / 2.0
CHUNKS = 4              # 4x4 chunks of 125 m
SEED = 1907


def collection(name, parent=None, hide_render=False):
    col = bpy.data.collections.get(name)
    if col is None:
        col = bpy.data.collections.new(name)
        (parent or bpy.context.scene.collection).children.link(col)
    col.hide_render = hide_render
    return col


def clear_collection(name):
    col = bpy.data.collections.get(name)
    if not col:
        return
    for o in list(col.objects):
        data = o.data
        bpy.data.objects.remove(o, do_unlink=True)
        if data is not None and getattr(data, "users", 1) == 0:
            if isinstance(data, bpy.types.Mesh):
                bpy.data.meshes.remove(data)


def load_image(path, non_color=False):
    name = os.path.basename(path)
    img = bpy.data.images.get(name)
    if img is None or img.filepath != path:
        img = bpy.data.images.load(path, check_existing=True)
    if non_color:
        img.colorspace_settings.name = "Non-Color"
    return img


def export_glb(objects, path, materials="EXPORT"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    for o in objects:
        o.hide_set(False)
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.export_scene.gltf(
        filepath=path,
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=True,
        export_materials=materials,
        export_image_format="AUTO",
        export_extras=True,
    )
    bpy.ops.object.select_all(action="DESELECT")


def tri_count(obj):
    dg = bpy.context.evaluated_depsgraph_get()
    me = obj.evaluated_get(dg).to_mesh()
    n = sum(len(p.vertices) - 2 for p in me.polygons)
    obj.evaluated_get(dg).to_mesh_clear()
    return n
