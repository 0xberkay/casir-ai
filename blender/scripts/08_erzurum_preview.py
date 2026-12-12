"""Build a separate Blender landscape using the Godot field layout and Geometry Nodes.

Run on the original terrain.blend and supply LAYOUT (from Godot --eco-layout).
RENDER_VIEW optionally renders a single camera in the saved preview file.
"""
import json
import math
import runpy
from pathlib import Path

import bpy
import numpy as np
from mathutils import Matrix, Vector

ROOT = Path(globals().get("PROJECT", Path.home() / "casir-ai"))
OUT = ROOT / "previews/erzurum"
COORDINATES = Matrix(((1, 0, 0), (0, 0, -1), (0, 1, 0)))


def coord(v):
    return COORDINATES @ Vector(v)


def add_collection(name):
    coll = bpy.data.collections.new(name)
    bpy.context.scene.collection.children.link(coll)
    return coll


def socket(sockets, name):
    return next(s for s in sockets if s.name == name and s.enabled)


def instance_node_tree():
    tree = bpy.data.node_groups.new("Erzurum | terrain-aligned variant instances", "GeometryNodeTree")
    tree.interface.new_socket(name="Geometry", in_out="INPUT", socket_type="NodeSocketGeometry")
    tree.interface.new_socket(name="Variant", in_out="INPUT", socket_type="NodeSocketObject")
    tree.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    nodes, links = tree.nodes, tree.links
    incoming = nodes.new("NodeGroupInput")
    incoming.location = (-650, 220)
    outgoing = nodes.new("NodeGroupOutput")
    outgoing.location = (350, 180)
    src = nodes.new("GeometryNodeObjectInfo")
    src.transform_space = "ORIGINAL"
    src.location = (-410, 50)
    src.inputs["As Instance"].default_value = True
    euler = nodes.new("FunctionNodeEulerToRotation")
    euler.location = (-105, -130)
    instances = nodes.new("GeometryNodeInstanceOnPoints")
    instances.location = (130, 180)
    links.new(incoming.outputs["Variant"], src.inputs["Object"])
    links.new(incoming.outputs["Geometry"], instances.inputs["Points"])
    links.new(src.outputs["Geometry"], instances.inputs["Instance"])
    for name, y in (("euler", -140), ("scale", -330)):
        attr = nodes.new("GeometryNodeInputNamedAttribute")
        attr.data_type = "FLOAT_VECTOR"
        attr.location = (-410, y)
        attr.inputs["Name"].default_value = name
        destination = euler.inputs[0] if name == "euler" else instances.inputs["Scale"]
        links.new(socket(attr.outputs, "Attribute"), destination)
    links.new(euler.outputs[0], instances.inputs["Rotation"])
    links.new(instances.outputs["Instances"], outgoing.inputs["Geometry"])
    return tree


def instance_points(name, transforms, source, coll, group):
    positions, scales, rotations = [], [], []
    axes = COORDINATES.inverted()
    for p, x, y, z, _lod in transforms:
        godot_basis = Matrix((x, y, z)).transposed()
        scale = godot_basis.to_scale()
        blender_rot = COORDINATES @ godot_basis.normalized() @ axes
        positions.append(coord(p))
        scales.append((scale.x, scale.z, scale.y))
        rotations.append(blender_rot.to_euler())
    mesh = bpy.data.meshes.new(name + " points")
    mesh.from_pydata(positions, [], [])
    for attr, values in (("euler", rotations), ("scale", scales)):
        data = mesh.attributes.new(attr, "FLOAT_VECTOR", "POINT").data
        data.foreach_set("vector", [v for xyz in values for v in xyz])
    obj = bpy.data.objects.new(name, mesh)
    coll.objects.link(obj)
    modifier = obj.modifiers.new("Terrain points → variant", "NODES")
    wrapper = bpy.data.node_groups.new(name + " layout", "GeometryNodeTree")
    wrapper.interface.new_socket(name="Geometry", in_out="INPUT", socket_type="NodeSocketGeometry")
    wrapper.interface.new_socket(name="Geometry", in_out="OUTPUT", socket_type="NodeSocketGeometry")
    incoming = wrapper.nodes.new("NodeGroupInput")
    outgoing = wrapper.nodes.new("NodeGroupOutput")
    instance = wrapper.nodes.new("GeometryNodeGroup")
    instance.node_tree = group
    instance.inputs["Variant"].default_value = source
    incoming.location = (-260, 0)
    outgoing.location = (240, 0)
    wrapper.links.new(incoming.outputs["Geometry"], instance.inputs["Geometry"])
    wrapper.links.new(instance.outputs["Geometry"], outgoing.inputs["Geometry"])
    modifier.node_group = wrapper


def ground_relief(tree, weight_map):
    nodes, links = tree.nodes, tree.links
    bs = nodes.get("Principled BSDF")
    pos = nodes.new("ShaderNodeNewGeometry")
    noise = nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 13.0
    noise.inputs["Detail"].default_value = 2.0
    distort = nodes.new("ShaderNodeVectorMath")
    distort.operation = "SCALE"
    distort.inputs["Scale"].default_value = .032
    position = nodes.new("ShaderNodeVectorMath")
    position.operation = "ADD"
    cracks = nodes.new("ShaderNodeTexVoronoi")
    cracks.feature = "DISTANCE_TO_EDGE"
    cracks.inputs["Scale"].default_value = 6.2
    profile = nodes.new("ShaderNodeMapRange")
    profile.inputs["From Max"].default_value = .084
    profile.inputs["To Min"].default_value = -1.0
    profile.inputs["To Max"].default_value = 0.0
    sep = nodes.new("ShaderNodeSeparateColor")
    mask = nodes.new("ShaderNodeMath")
    mask.operation = "MULTIPLY"
    bump = nodes.new("ShaderNodeBump")
    bump.inputs["Distance"].default_value = .020
    links.new(pos.outputs["Position"],noise.inputs["Vector"])
    links.new(noise.outputs["Color"],distort.inputs[0])
    links.new(pos.outputs["Position"],position.inputs[0])
    links.new(distort.outputs[0],position.inputs[1])
    links.new(position.outputs[0],cracks.inputs["Vector"])
    links.new(cracks.outputs["Distance"],profile.inputs[0])
    links.new(weight_map.outputs["Color"],sep.inputs[0])
    links.new(profile.outputs[0],mask.inputs[0])
    links.new(sep.outputs["Blue"],mask.inputs[1])
    links.new(mask.outputs[0],bump.inputs["Height"])
    links.new(bs.inputs["Normal"].links[0].from_socket,bump.inputs["Normal"])
    links.new(bump.outputs[0],bs.inputs["Normal"])


def update_terrain(layout):
    terrain = bpy.data.objects["Terrain_Main"]
    terrain.modifiers["GN_Scatter"].show_render = False
    terrain.modifiers["GN_Scatter"].show_viewport = False
    mesh = terrain.data
    h = np.fromfile(str(layout) + ".r32", dtype="<f4").reshape(501, 501)
    xyz = np.zeros(len(mesh.vertices) * 3, dtype=np.float32)
    mesh.vertices.foreach_get("co", xyz)
    xyz = xyz.reshape(-1, 3)
    x = np.clip(np.rint(xyz[:, 0] + 250).astype(int), 0, 500)
    z = np.clip(np.rint(-xyz[:, 1] + 250).astype(int), 0, 500)
    xyz[:, 2] = h[z, x]
    mesh.vertices.foreach_set("co", xyz.ravel())
    mesh.update()
    terrain.data.materials[0] = terrain.data.materials[0].copy()
    tree = terrain.data.materials[0].node_tree
    map_node = next(n for n in tree.nodes if n.type == "TEX_IMAGE" and n.image and "surface" in n.image.name.lower())
    map_node.image = bpy.data.images.load(str(layout) + ".png")
    map_node.image.colorspace_settings.name = "Non-Color"
    map_node.image.name = "Erzurum terrain weights"
    map_node.image.pack()
    ground_relief(tree, map_node)
    # Refit smooth normals to the stream-cut heights.
    if mesh.has_custom_normals:
        dx = np.gradient(h, axis=1)
        dz = np.gradient(h, axis=0)
        normals = np.stack((-dx[z,x],dz[z,x],np.ones_like(x,dtype=float)),axis=-1)
        normals /= np.linalg.norm(normals,axis=1,keepdims=True)
        mesh.normals_split_custom_set_from_vertices(normals.tolist())


def update_backdrop():
    material = bpy.data.materials.new("Erzurum distant slopes")
    material.use_nodes = True
    tree = material.node_tree
    nodes, links = tree.nodes, tree.links
    bs = nodes.get("Principled BSDF")
    bs.inputs["Roughness"].default_value = .91
    geometry = nodes.new("ShaderNodeNewGeometry")
    macro = nodes.new("ShaderNodeTexNoise")
    macro.inputs["Scale"].default_value = .008
    macro.inputs["Detail"].default_value = 3.4
    links.new(geometry.outputs["Position"], macro.inputs["Vector"])
    normal = nodes.new("ShaderNodeSeparateXYZ")
    links.new(geometry.outputs["Normal"], normal.inputs[0])
    slope = nodes.new("ShaderNodeMapRange")
    slope.clamp = True
    slope.inputs["From Min"].default_value = .48
    slope.inputs["From Max"].default_value = .91
    links.new(normal.outputs["Z"],slope.inputs[0])
    pasture = nodes.new("ShaderNodeMixRGB")
    links.new(macro.outputs["Fac"],pasture.inputs[0])
    pasture.inputs[1].default_value = (.18,.164,.111,1)
    pasture.inputs[2].default_value = (.235,.218,.157,1)
    strata = nodes.new("ShaderNodeMixRGB")
    links.new(slope.outputs[0],strata.inputs[0])
    strata.inputs[1].default_value = (.22,.201,.169,1)
    links.new(pasture.outputs[0],strata.inputs[2])
    eye = nodes.new("ShaderNodeCameraData")
    haze = nodes.new("ShaderNodeMapRange")
    haze.clamp = True
    haze.inputs["From Min"].default_value = 175
    haze.inputs["From Max"].default_value = 1920
    haze.inputs["To Max"].default_value = .68
    links.new(eye.outputs["View Distance"],haze.inputs[0])
    atmosphere = nodes.new("ShaderNodeMixRGB")
    links.new(haze.outputs[0],atmosphere.inputs[0])
    links.new(strata.outputs[0],atmosphere.inputs[1])
    atmosphere.inputs[2].default_value = (.28,.312,.35,1)
    links.new(atmosphere.outputs[0],bs.inputs["Base Color"])
    bpy.data.objects["Terrain_Backdrop"].data.materials[0] = material


def make_camera(name, config, collection):
    data = bpy.data.cameras.new(name)
    obj = bpy.data.objects.new(name, data)
    collection.objects.link(obj)
    obj.location = coord(config["location"])
    z = -coord(config["forward"]).normalized()
    y = coord(config["up"]).normalized()
    obj.rotation_euler = Matrix((y.cross(z).normalized(), y, z)).transposed().to_euler()
    data.sensor_fit = "VERTICAL"
    data.lens = data.sensor_height / (2 * math.tan(math.radians(config["fov_y"])*.5))
    data.clip_start, data.clip_end = .02, 9000
    return obj


def lighting(scene):
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x, scene.render.resolution_y = 1280, 720
    scene.render.resolution_percentage = 100
    scene.eevee.taa_render_samples = 24
    scene.view_settings.view_transform = "AgX"
    scene.view_settings.exposure = -.15
    scene.render.image_settings.file_format = "PNG"
    world = bpy.data.worlds.new("Erzurum daylight")
    world.use_nodes = True
    hdr = world.node_tree.nodes.new("ShaderNodeTexEnvironment")
    hdr.image = bpy.data.images.load(str(ROOT / "assets/materials/sky/kloofendal_48d_partly_cloudy_puresky_2k.hdr"), check_existing=True)
    world.node_tree.links.new(hdr.outputs["Color"], world.node_tree.nodes.get("Background").inputs["Color"])
    world.node_tree.nodes.get("Background").inputs["Strength"].default_value = .67
    scene.world = world
    sun = bpy.data.objects.get("Sun")
    if sun is not None:
        sun.hide_render = True
    data = bpy.data.lights.new("Erzurum Sun", "SUN")
    obj = bpy.data.objects.new("Erzurum Sun", data)
    scene.collection.objects.link(obj)
    data.energy = 2.4
    data.angle = math.radians(1.7)
    data.color = (1.0, .958, .89)
    direction = Vector((-.57, .48, .64)).normalized()
    obj.rotation_euler = (-direction).to_track_quat("-Z", "Y").to_euler()


def build_scene(layout):
    layout = Path(layout)
    scatter = json.loads(layout.read_text())
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    available = {o.name: o for o in scene.objects}
    for coll in list(scene.collection.children):
        coll.hide_render = coll.name != "Terrain"
        coll.hide_viewport = coll.name != "Terrain"
    update_terrain(layout)
    update_backdrop()
    sources = add_collection("Erzurum variant sources")
    matrices = add_collection("Erzurum habitat points")
    cameras = add_collection("Erzurum field cameras")
    group = instance_node_tree()
    loaded = []
    with bpy.data.libraries.load(str(ROOT / "blender/erzurum_library.blend"), link=False) as (src, dst):
        names = {f"{key}_LOD{t[-1]}" for key, values in scatter["instances"].items() if key not in available for t in values}
        dst.objects = sorted(names.intersection(src.objects))
        loaded = dst.objects
    available.update({obj.name:obj for obj in loaded})
    bloom_mesh = runpy.run_path(str(ROOT / "blender/scripts/09_casir_bloom.py"))["bloom_mesh"]
    yellow_bloom = bloom_mesh(available["casir_flowering"].data)
    for key, rows in scatter["instances"].items():
        for lod in sorted({t[-1] for t in rows}):
            name = f"{key}_LOD{lod}"
            asset = available.get(name) or available[key]
            source = bpy.data.objects.new("Source " + name, yellow_bloom if key == "casir_flowering" else asset.data)
            sources.objects.link(source)
            source.hide_render = True
            source.hide_set(True)
            instance_points(name + " field", [t for t in rows if t[-1] == lod], source,
                            matrices, group)
    for name, config in scatter["cameras"].items():
        make_camera("Eco " + name, config, cameras)
    scene.camera = bpy.data.objects["Eco panorama"]
    lighting(scene)
    for area in bpy.context.screen.areas if bpy.context.screen else []:
        if area.type == "VIEW_3D":
            area.spaces.active.region_3d.view_perspective = "CAMERA"
    bpy.ops.file.pack_all()
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(ROOT / "blender/erzurum_landscape.blend"), compress=True)
    return {"batches":len(matrices.objects), "shots":len(cameras.objects)}


def render(view):
    scene = bpy.context.scene
    scene.camera = bpy.data.objects["Eco " + view]
    scene.render.filepath = str(OUT / ("blender_" + view + ".png"))
    bpy.ops.render.render(write_still=True)
    return {"render":scene.render.filepath}


if "RENDER_VIEWS" in globals():
    result = [render(view) for view in RENDER_VIEWS]
elif "RENDER_VIEW" in globals():
    result = render(RENDER_VIEW)
else:
    result = build_scene(LAYOUT)
