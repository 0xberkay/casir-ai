"""Restore the existing flowering çaşır mesh's umbel and stem materials for export."""
from collections import Counter
from pathlib import Path

import bpy

ROOT = Path(__file__).resolve().parents[2]


def bloom_mesh(source):
    mesh = source.copy()
    slots = {material.name: index for index, material in enumerate(mesh.materials)}
    # The original mesh has six basal cards, the central stem, two stem leaves,
    # then alternating branch tubes and triangulated flower discs.
    assert len(mesh.polygons) == 1024
    leaf = slots["M_CasirLeaf"]
    stem = slots["M_CasirStem"]
    flower = slots["M_CasirUmbelFlower"]
    for face in mesh.polygons:
        if len(face.vertices) == 3:
            face.material_index = flower
        elif 72 <= face.index < 136 or face.index >= 160:
            face.material_index = stem
        else:
            face.material_index = leaf
    assert Counter(p.material_index for p in mesh.polygons)[flower] == 588
    return mesh


def export():
    source = bpy.data.objects["casir_flowering"]
    obj = bpy.data.objects.new("casir_flowering_yellow", bloom_mesh(source.data))
    bpy.context.scene.collection.objects.link(obj)
    for selected in bpy.context.selected_objects:
        selected.select_set(False)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(
        filepath=str(ROOT / "assets/plants/casir_flowering_yellow.glb"),
        export_format="GLB",
        use_selection=True,
        export_tangents=True,
    )
    return {"vertices": len(obj.data.vertices), "faces": len(obj.data.polygons)}


if __name__ == "__main__":
    result = export()
