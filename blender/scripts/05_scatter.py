"""ÇAŞIR-AI Blender-side scatter (Geometry Nodes, instances only) for the 100 x 100 m test zone.

Adds point attributes to Terrain_Main (w_grass, w_open, detail) and a GN modifier "GN_Scatter"
that instances Assets_* collections. Instances are NOT realized (no giant mesh).
Godot does its own seed-based scatter (scripts/environment/vegetation_scatter.gd); this one is for
Blender previews/renders. Distribution is synthetic, not ecological data.
"""
import sys

import bpy
import numpy as np

sys.path.insert(0, "/Users/notroot/casir-ai/blender/scripts")
import importlib
import common
importlib.reload(common)
from common import *  # noqa

DETAIL_HALF = 50.0


def set_attrs(obj):
    me = obj.data
    W = np.fromfile(f"{ASSETS}/terrain/surface.rgba8", np.uint8).reshape(RES, RES, 4).astype(np.float32) / 255.0
    n = len(me.vertices)
    co = np.zeros(n * 3, np.float32)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    i = np.clip(np.round(co[:, 0] + HALF).astype(int), 0, RES - 1)
    j = np.clip(np.round(-co[:, 1] + HALF).astype(int), 0, RES - 1)
    w = W[j, i]
    vals = {
        "w_grass": np.clip(w[:, 0] + w[:, 1] * 0.85, 0, 1),
        "w_open": np.clip(w[:, 2] + w[:, 3], 0, 1),
        "detail": ((np.abs(co[:, 0]) <= DETAIL_HALF) & (np.abs(co[:, 1]) <= DETAIL_HALF)).astype(np.float32),
    }
    for k, v in vals.items():
        a = me.attributes.get(k) or me.attributes.new(k, "FLOAT", "POINT")
        a.data.foreach_set("value", v.astype(np.float32))


def sk(coll, name):
    """Socket by display name (5.x name lookup on dynamic sockets is unreliable)."""
    for x in coll:
        if x.name == name and x.enabled:
            return x
    for x in coll:
        if x.name == name:
            return x
    raise KeyError(name)


def branch(nt, geo_in, coll, density, weight_attr, seed, scale_min, scale_max, x0, align=True):
    N, L = nt.nodes, nt.links
    # density factor = detail * weight attribute
    a_d = N.new("GeometryNodeInputNamedAttribute"); a_d.data_type = "FLOAT"; sk(a_d.inputs, "Name").default_value = "detail"
    a_w = N.new("GeometryNodeInputNamedAttribute"); a_w.data_type = "FLOAT"; sk(a_w.inputs, "Name").default_value = weight_attr
    mul = N.new("ShaderNodeMath"); mul.operation = "MULTIPLY"
    L.new(sk(a_d.outputs, "Attribute"), mul.inputs[0]); L.new(sk(a_w.outputs, "Attribute"), mul.inputs[1])
    dist = N.new("GeometryNodeDistributePointsOnFaces")
    dens = N.new("ShaderNodeMath"); dens.operation = "MULTIPLY"; dens.inputs[1].default_value = density
    sk(dist.inputs, "Seed").default_value = seed
    L.new(geo_in, sk(dist.inputs, "Mesh"))
    L.new(mul.outputs[0], dens.inputs[0])
    L.new(dens.outputs[0], sk(dist.inputs, "Density"))  # RANDOM mode: Density is a field
    ci = N.new("GeometryNodeCollectionInfo")
    sk(ci.inputs, "Collection").default_value = bpy.data.collections[coll]
    sk(ci.inputs, "Separate Children").default_value = True
    sk(ci.inputs, "Reset Children").default_value = True
    ci.transform_space = "ORIGINAL"
    rot = N.new("FunctionNodeRandomValue"); rot.data_type = "FLOAT_VECTOR"
    sk(rot.inputs, "Min").default_value = (0, 0, 0); sk(rot.inputs, "Max").default_value = (0.08, 0.08, 6.283)
    sk(rot.inputs, "Seed").default_value = seed + 1
    scl = N.new("FunctionNodeRandomValue"); scl.data_type = "FLOAT"
    sk(scl.inputs, "Min").default_value = scale_min; sk(scl.inputs, "Max").default_value = scale_max
    sk(scl.inputs, "Seed").default_value = seed + 2
    inst = N.new("GeometryNodeInstanceOnPoints")
    sk(inst.inputs, "Pick Instance").default_value = True
    idx = N.new("FunctionNodeRandomValue"); idx.data_type = "INT"
    sk(idx.inputs, "Min").default_value = 0; sk(idx.inputs, "Max").default_value = 100
    sk(idx.inputs, "Seed").default_value = seed + 3
    L.new(sk(dist.outputs, "Points"), sk(inst.inputs, "Points"))
    L.new(ci.outputs[0], sk(inst.inputs, "Instance"))
    L.new(idx.outputs[0], sk(inst.inputs, "Instance Index"))
    L.new(rot.outputs[0], sk(inst.inputs, "Rotation"))
    L.new(scl.outputs[0], sk(inst.inputs, "Scale"))
    for k, nd in enumerate((a_d, a_w, mul, dist, ci, rot, scl, idx, inst)):
        nd.location = (x0 + k * 180, -seed * 3)
    return sk(inst.outputs, "Instances")


def main():
    T = bpy.data.objects["Terrain_Main"]
    set_attrs(T)
    ng = bpy.data.node_groups.get("GN_Scatter")
    if ng:
        bpy.data.node_groups.remove(ng)
    ng = bpy.data.node_groups.new("GN_Scatter", "GeometryNodeTree")
    ng.interface.new_socket("Geometry", in_out="INPUT", socket_type="NodeSocketGeometry")
    ng.interface.new_socket("Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    gi = ng.nodes.new("NodeGroupInput"); go = ng.nodes.new("NodeGroupOutput")
    gi.location = (-400, 0); go.location = (2400, 0)
    join = ng.nodes.new("GeometryNodeJoinGeometry"); join.location = (2200, 0)
    src = gi.outputs[0]
    outs = [
        branch(ng, src, "Assets_Grass", 4.0, "w_grass", 11, 1.0, 2.0, 0),
        branch(ng, src, "Assets_Plants", 0.03, "w_grass", 23, 0.8, 1.2, 0),
        branch(ng, src, "Assets_Mushrooms", 0.03, "w_grass", 37, 0.8, 1.25, 0),
        branch(ng, src, "Assets_Rocks", 0.02, "w_open", 51, 0.6, 1.6, 0),
        branch(ng, src, "Assets_Debris", 0.004, "w_grass", 67, 0.5, 0.9, 0),
    ]
    ng.links.new(src, join.inputs[0])
    for o in outs:
        ng.links.new(o, join.inputs[0])
    ng.links.new(join.outputs[0], go.inputs[0])
    mod = T.modifiers.get("GN_Scatter") or T.modifiers.new("GN_Scatter", "NODES")
    mod.node_group = ng
    # asset lineups are only instancing sources in scene renders
    for c in ("Assets_Plants", "Assets_Mushrooms", "Assets_Rocks", "Assets_Grass", "Assets_Debris"):
        bpy.data.collections[c].hide_render = True
        for o in bpy.data.collections[c].objects:
            o.hide_render = False
    dg = bpy.context.evaluated_depsgraph_get()
    ev = T.evaluated_get(dg)
    n_inst = sum(1 for i in dg.object_instances if i.is_instance and i.parent and i.parent.name == "Terrain_Main")
    bpy.ops.wm.save_as_mainfile(filepath=BLEND)
    return {"instances": n_inst}


result = main()
