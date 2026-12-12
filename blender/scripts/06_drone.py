"""Build the drone asset and its studio preview with Blender in background mode."""

from math import atan2, pi, radians, tau
from pathlib import Path

import bpy
from mathutils import Vector


ROOT = Path(__file__).resolve().parents[2]
REFERENCE = "https://www.dji.com/mini-4-pro"
FPS = 24
CLIPS = {
    "Hover": (0, 0, 0),
    "MoveRight": (0.72, 0, 0),
    "MoveLeft": (-0.72, 0, 0),
    "MoveUp": (0, 0, 0.46),
    "MoveDown": (0, 0, -0.40),
}
DURATION = 48

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.fps = FPS
scene.unit_settings.system = "METRIC"


def material(name, color, roughness, metal=0.0, emission=0.0):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*color, 1.0)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = mat.diffuse_color
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metal
    bsdf.inputs["Emission Color"].default_value = mat.diffuse_color
    bsdf.inputs["Emission Strength"].default_value = emission
    return mat


shell = material("Warm grey polymer", (0.49, 0.52, 0.53), 0.32, 0.12)
panel = material("Satin upper shell", (0.67, 0.69, 0.68), 0.39)
frame = material("Graphite chassis", (0.064, 0.075, 0.085), 0.4, 0.15)
rubber = material("Rubber feet", (0.023, 0.027, 0.032), 0.65)
rotor_mat = material("Carbon propellers", (0.034, 0.045, 0.052), 0.31)
amber = material("Safety orange", (0.98, 0.28, 0.045), 0.4)
alloy = material("Machined alloy", (0.29, 0.34, 0.37), 0.25, 0.75)
glass = material("Coated optics", (0.023, 0.13, 0.16), 0.12, 0.5)
sensor = material("Sensor glass", (0.019, 0.037, 0.043), 0.21, 0.35)
green = material("Status green", (0.19, 1.0, 0.53), 0.25, emission=1.4)


def empty(name, parent=None, position=(0, 0, 0)):
    obj = bpy.data.objects.new(name, None)
    scene.collection.objects.link(obj)
    obj.parent = parent
    obj.location = position
    obj.empty_display_size = 0.035
    return obj


def finish(obj, name, mat, parent, bevel):
    obj.name = name
    obj.parent = parent
    obj.data.materials.append(mat)
    if bevel:
        modifier = obj.modifiers.new("Rounded edges", "BEVEL")
        modifier.width = bevel
        modifier.segments = 3
        modifier = obj.modifiers.new("Face normals", "WEIGHTED_NORMAL")
        modifier.keep_sharp = True
    return obj


def box(name, parent, position, size, mat, bevel=0.004):
    bpy.ops.mesh.primitive_cube_add(size=1)
    obj = bpy.context.object
    for vert in obj.data.vertices:
        for axis in range(3):
            vert.co[axis] *= size[axis]
    obj.location = position
    return finish(obj, name, mat, parent, bevel)


def cylinder(name, parent, position, radius, depth, mat, front=False):
    bpy.ops.mesh.primitive_cylinder_add(vertices=24, radius=radius, depth=depth)
    obj = bpy.context.object
    obj.location = position
    if front:
        obj.rotation_euler.x = pi / 2
    for polygon in obj.data.polygons:
        polygon.use_smooth = len(polygon.vertices) == 4
    return finish(obj, name, mat, parent, 0.001)


def housing(name, parent, top, bottom, mat, bevel):
    vertices = bottom + top
    count = len(bottom)
    faces = [tuple(reversed(range(count))), tuple(range(count, 2 * count))]
    faces.extend((i, (i + 1) % count, (i + 1) % count + count, i + count) for i in range(count))
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    scene.collection.objects.link(obj)
    return finish(obj, name, mat, parent, bevel)


def outline(points, height, scale=1.0):
    return [(x * scale, y * scale, height) for x, y in points]


def arm(name, parent, base, tip):
    delta = Vector(tip) - Vector(base)
    angle = atan2(delta.y, delta.x)
    length = delta.xy.length
    points = [
        (0, -0.017, -0.011), (length, -0.012, delta.z - 0.007),
        (length, 0.012, delta.z - 0.007), (0, 0.017, -0.011),
    ]
    top = [(x, y, z + 0.022) for x, y, z in points]
    obj = housing(name, parent, top, points, shell, 0.005)
    obj.location = base
    obj.rotation_euler.z = angle


def blade(name, parent, mirrored, phase):
    points = [
        (0.008, -0.006), (0.026, -0.010), (0.060, -0.012),
        (0.078, -0.009), (0.082, -0.005), (0.076, 0.003),
        (0.060, 0.005), (0.038, 0.004), (0.008, 0.006),
    ]
    if mirrored:
        points = [(x, -y) for x, y in reversed(points)]
    vertices = [
        (x, y, y * 0.23 + height)
        for height in (-0.0011, 0.0011)
        for x, y in points
    ]
    obj = housing(name, parent, vertices[9:], vertices[:9], rotor_mat, 0.0006)
    # Apply colored tips with a fitted transverse stripe on each blade surface.
    stripe = [(0.067, -0.0098), (0.073, -0.0090), (0.073, 0.0034), (0.067, 0.0041)]
    if mirrored:
        stripe = [(x, -y) for x, y in reversed(stripe)]
    housing(
        name + " stripe", obj,
        [(x, y, y * 0.23 + 0.00145) for x, y in stripe],
        [(x, y, y * 0.23 + 0.00105) for x, y in stripe],
        amber, 0,
    )
    obj.rotation_euler.z = phase


motion = empty("Flight")
motion["visual_reference"] = REFERENCE
body = empty("Airframe", motion)
profile = [(-0.038, -0.091), (0.038, -0.091), (0.057, -0.063),
           (0.053, 0.066), (0.034, 0.094), (-0.034, 0.094),
           (-0.053, 0.066), (-0.057, -0.063)]
housing("Lower chassis", body, outline(profile, 0.005), outline(profile, -0.026, 0.91), frame, 0.007)
housing("Upper shell", body, outline(profile, 0.039, 0.88), outline(profile, 0.003), shell, 0.008)
upper = [(-0.030, -0.062), (0.030, -0.062), (0.040, -0.044),
         (0.035, 0.057), (0.022, 0.071), (-0.022, 0.071),
         (-0.035, 0.057), (-0.040, -0.044)]
housing("Top battery cover", body, outline(upper, 0.0425, 0.97), outline(upper, 0.036), panel, 0.002)
for y in (0.021, 0.029, 0.037, 0.045):
    box("Cooling slot", body, (0, y, 0.0426), (0.043, 0.002, 0.0015), frame, 0.0005)
for x in (-0.012, -0.004, 0.004, 0.012):
    box("Battery indicator", body, (x, 0.058, 0.0426), (0.004, 0.002, 0.0013), green, 0.0005)

box("Gimbal bracket", body, (0, -0.072, -0.025), (0.059, 0.031, 0.019), rubber)
camera = empty("Camera gimbal", body, (0, -0.088, -0.037))
box("Camera block", camera, (0, 0, 0), (0.049, 0.036, 0.033), frame, 0.007)
cylinder("Lens bezel", camera, (0, -0.019, 0), 0.014, 0.005, alloy, front=True)
cylinder("Lens glass", camera, (0, -0.022, 0), 0.011, 0.002, glass, front=True)
for x in (-0.027, 0.027):
    cylinder("Forward sensor bezel", body, (x, -0.089, 0.020), 0.009, 0.006, frame, front=True)
    cylinder("Forward sensor", body, (x, -0.093, 0.020), 0.006, 0.002, sensor, front=True)

rotors = []
for index, (side, fore) in enumerate(((1, 1), (-1, 1), (1, -1), (-1, -1))):
    label = f"Motor {index + 1}"
    front = fore == 1
    x, y, z = side * (0.157 if front else 0.133), -fore * 0.128, 0.005 if front else 0.014
    arm(label + " arm", body, (side * 0.038, -fore * 0.048, 0), (x, y, z))
    cylinder(label + " pod", body, (x, y, z), 0.020, 0.026, shell)
    cylinder(label + " bell", body, (x, y, z + 0.015), 0.014, 0.013, alloy)
    box(label + " foot", body, (x, y, z - 0.024), (0.016, 0.022, 0.030), frame)
    box(label + " sole", body, (x, y, z - 0.039), (0.019, 0.026, 0.007), rubber, 0.003)
    box(label + " light", body, (x, y - fore * 0.017, z - 0.005), (0.016, 0.006, 0.005),
        amber if front else green, 0.001)
    rotor = empty(label + " rotor", body, (x, y, z + 0.023))
    cylinder(label + " cap", rotor, (0, 0, 0), 0.012, 0.005, frame)
    direction = side * fore
    for part, phase in enumerate((0, pi)):
        blade(f"{label} blade {part + 1}", rotor, direction < 0, phase)
    rotors.append((rotor, direction, index * 0.29))


def key(obj, path, frame_number, value):
    setattr(obj, path, value)
    obj.keyframe_insert(data_path=path, frame=frame_number)


def stash(obj, name, start, interpolation):
    data = obj.animation_data
    action = data.action
    action.name = name + " | " + obj.name
    slot = data.action_slot
    for layer in action.layers:
        for strip in layer.strips:
            for curve in strip.channelbag(slot).fcurves:
                for point in curve.keyframe_points:
                    point.interpolation = interpolation
                    point.handle_left_type = point.handle_right_type = "AUTO_CLAMPED"
    track = data.nla_tracks.new()
    track.name = name
    strip = track.strips.new(name, start, action)
    strip.action_slot = slot
    strip.extrapolation = "NOTHING"
    data.action = None


for clip, offset in CLIPS.items():
    # Each clip returns to the center so it can be replayed from the same pose.
    for frame_number, weight in ((1, 0), (20, 1), (28, 1), (49, 0)):
        bob = 0.009 * weight if clip == "Hover" else 0.0
        key(motion, "location", frame_number, (offset[0] * weight, 0, offset[2] * weight + bob))
    stash(motion, clip, 1, "BEZIER")
    lean = -radians(13) if offset[0] > 0 else radians(13) if offset[0] < 0 else 0
    key(body, "rotation_euler", 1, (0, 0, 0))
    key(body, "rotation_euler", 11, (0, lean, 0))
    key(body, "rotation_euler", 23, (0, 0, 0))
    key(body, "rotation_euler", 35, (0, -lean * 0.7, 0))
    key(body, "rotation_euler", 49, (0, 0, 0))
    stash(body, clip, 1, "BEZIER")
    for rotor, direction, phase in rotors:
        key(rotor, "rotation_euler", 1, (0, 0, phase))
        key(rotor, "rotation_euler", 49, (0, 0, phase + direction * tau * 16))
        stash(rotor, clip, 1, "LINEAR")

scene.frame_start = 1
scene.frame_end = 49
scene.frame_set(1)
bpy.ops.export_scene.gltf(
    filepath=str(ROOT / "assets/drone/casir_drone.glb"),
    export_format="GLB",
    export_apply=True,
    export_extras=True,
    export_animation_mode="NLA_TRACKS",
    export_force_sampling=True,
)

# Arrange the original animation tracks in sequence for Blender playback.
scene.frame_end = 1 + len(CLIPS) * DURATION
for index, name in enumerate(CLIPS):
    start = 1 + index * DURATION
    scene.timeline_markers.new(name, frame=start)
    for obj in [motion, body, *(rotor for rotor, _, _ in rotors)]:
        track = obj.animation_data.nla_tracks[name]
        old_strip = track.strips[0]
        action, slot = old_strip.action, old_strip.action_slot
        track.strips.remove(old_strip)
        strip = track.strips.new(name, start, action)
        strip.action_slot = slot
        strip.extrapolation = "NOTHING"

# The studio is separate from the exported GLB.
studio = bpy.data.collections.new("Studio")
scene.collection.children.link(studio)


def in_studio(obj):
    for collection in list(obj.users_collection):
        collection.objects.unlink(obj)
    studio.objects.link(obj)
    return obj


floor = material("Studio backdrop", (0.041, 0.059, 0.075), 0.58)
in_studio(box("Studio floor", None, (0, 0, -0.60), (200, 200, 0.1), floor, 0))
scene.world = bpy.data.worlds.new("Studio ambient")
scene.world.use_nodes = True
scene.world.node_tree.nodes["Background"].inputs[0].default_value = (0.20, 0.28, 0.36, 1)
scene.world.node_tree.nodes["Background"].inputs[1].default_value = 0.45


def aim(obj, target):
    obj.rotation_euler = (Vector(target) - obj.location).to_track_quat("-Z", "Y").to_euler()


def area(name, position, power, size, color):
    data = bpy.data.lights.new(name, "AREA")
    data.energy, data.shape, data.size, data.color = power, "DISK", size, color
    obj = bpy.data.objects.new(name, data)
    studio.objects.link(obj)
    obj.location = position
    aim(obj, (0, 0, 0))


area("Warm key", (0.05, -0.62, 0.68), 37, 0.53, (1, 0.89, 0.77))
area("Cool fill", (-0.62, -0.07, 0.28), 18, 0.46, (0.64, 0.82, 1))
area("Edge light", (0.3, 0.5, 0.61), 48, 0.41, (0.74, 0.87, 1))
cam = bpy.data.objects.new("Studio camera", bpy.data.cameras.new("Studio camera"))
studio.objects.link(cam)
cam.location = (0.52, -0.86, 0.55)
cam.data.lens = 61
aim(cam, (0, 0, -0.019))
scene.camera = cam

scene.render.engine = "CYCLES"
scene.cycles.samples = 32
scene.cycles.use_denoising = True
scene.render.resolution_x, scene.render.resolution_y = 1160, 870
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.filepath = str(ROOT / "previews/blender_drone.png")
scene.frame_set(1)
bpy.ops.object.select_all(action="DESELECT")
for screen in bpy.data.screens:
    for area_space in screen.areas:
        if area_space.type == "VIEW_3D":
            space = area_space.spaces.active
            space.region_3d.view_rotation = cam.rotation_euler.to_quaternion()
            space.region_3d.view_distance = 2.15
            space.overlay.show_overlays = False
            space.shading.color_type = "MATERIAL"
bpy.context.preferences.filepaths.save_version = 0
bpy.ops.wm.save_as_mainfile(filepath=str(ROOT / "blender/drone.blend"))
bpy.ops.render.render(write_still=True)
