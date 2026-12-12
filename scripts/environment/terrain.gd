class_name Terrain
extends Node3D
## Loads the Blender-made terrain chunks + backdrop, applies the PBR blend shader
## and builds a HeightMapShape3D collider (raycast-queryable, layer 1).
## Terrain features (rocky areas, stream) edit the heightmap at load; the chunk meshes are
## re-fitted to the edited heights and the stream gets a water-surface mesh.

signal terrain_ready

const CHUNKS_GLB := "res://assets/terrain/terrain_chunks.glb"
const BACKDROP_GLB := "res://assets/terrain/terrain_backdrop.glb"
const SHADER := preload("res://shaders/terrain.gdshader")
const WATER_SHADER := preload("res://shaders/water.gdshader")
const STREAM_SOUND := preload("res://assets/audio/stream_water.wav")
const STREAM_EMITTER_SPACING := 16.0

var data := TerrainData.new()
var material: ShaderMaterial
var backdrop_material: ShaderMaterial
var water: MeshInstance3D


func _ready() -> void:
	if not data.load_data():
		push_error("Terrain data failed to load")
		return
	material = _make_material(false)
	backdrop_material = _make_material(true)
	var chunks := _spawn(CHUNKS_GLB, material, true)
	_spawn(BACKDROP_GLB, backdrop_material, false)
	if data.features:
		_refit_chunks(chunks)
		_build_water()
	_build_collision()
	terrain_ready.emit()


func _exit_tree() -> void:
	if data.features:
		data.features.data = null


func _make_material(is_backdrop: bool) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.set_shader_parameter("albedo_arr", load("res://assets/materials/terrain/terrain_albedo_array.png"))
	m.set_shader_parameter("normal_arr", load("res://assets/materials/terrain/terrain_normal_array.png"))
	m.set_shader_parameter("rad_arr", load("res://assets/materials/terrain/terrain_rad_array.png"))
	m.set_shader_parameter("surface_map", data.make_surface_texture())
	if not is_backdrop:  # backdrop never samples the map-space textures
		m.set_shader_parameter("feature_map", data.make_feature_texture())
		m.set_shader_parameter("trail_map", data.make_trail_texture())
	m.set_shader_parameter("map_origin", data.origin)
	m.set_shader_parameter("map_size", Vector2(data.width, data.depth) * data.spacing)
	m.set_shader_parameter("use_surface_map", not is_backdrop)
	if is_backdrop:
		m.set_shader_parameter("tile_mult", 6.0)
		m.set_shader_parameter("blend_sharpness", 0.9)
		m.set_shader_parameter("macro_strength", 0.25)
	return m


func _spawn(path: String, mat: Material, shadows: bool) -> Node:
	var scene: PackedScene = load(path)
	var inst := scene.instantiate()
	add_child(inst)
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		m.material_override = mat
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return inst


## Moves chunk vertices onto the feature-edited heightmap (only near edited cells, so the
## Blender normals elsewhere are kept) and rebuilds normals/tangents there.
func _refit_chunks(root: Node) -> void:
	var w := data.width
	var dpt := data.depth
	var near := PackedByteArray()
	near.resize(w * dpt)
	var r := 2
	for j in dpt:
		for i in w:
			if data.height_edited[j * w + i] == 0:
				continue
			for dj in range(-r, r + 1):
				for di in range(-r, r + 1):
					var ii := i + di
					var jj := j + dj
					if ii >= 0 and jj >= 0 and ii < w and jj < dpt:
						near[jj * w + ii] = 1
	var refit := 0
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var inst := mi as MeshInstance3D
		var mesh := inst.mesh
		var xf := inst.global_transform
		var inv := xf.affine_inverse()
		var out := ArrayMesh.new()
		var changed := false
		for sidx in mesh.get_surface_count():
			var arr := mesh.surface_get_arrays(sidx)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			var tans: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT] if arr[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
			for v in verts.size():
				var wp := xf * verts[v]
				var i := clampi(int(round((wp.x - data.origin.x) / data.spacing)), 0, w - 1)
				var j := clampi(int(round((wp.z - data.origin.y) / data.spacing)), 0, dpt - 1)
				if near[j * w + i] == 0:
					continue
				wp.y = data.get_height(wp.x, wp.z)
				verts[v] = inv * wp
				var n := (inv.basis * data.get_normal(wp.x, wp.z)).normalized()
				norms[v] = n
				if tans.size() >= (v + 1) * 4:
					var t := Vector3(1, 0, 0)
					t = (t - n * n.dot(t)).normalized()
					tans[v * 4] = t.x
					tans[v * 4 + 1] = t.y
					tans[v * 4 + 2] = t.z
				changed = true
				refit += 1
			arr[Mesh.ARRAY_VERTEX] = verts
			arr[Mesh.ARRAY_NORMAL] = norms
			if not tans.is_empty():
				arr[Mesh.ARRAY_TANGENT] = tans
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		if changed:
			inst.mesh = out
	print("[terrain] features applied, refit vertices: ", refit)


func _build_water() -> void:
	var mesh := data.features.build_water_mesh()
	if mesh == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = WATER_SHADER
	water = MeshInstance3D.new()
	water.name = "StreamWater"
	water.mesh = mesh
	water.material_override = mat
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)
	if AudioServer.get_driver_name() != "Dummy":
		_add_stream_audio()


func _add_stream_audio() -> void:
	var features := data.features
	var stride := roundi(STREAM_EMITTER_SPACING / TerrainFeatures.STEP)
	for index in range(roundi(stride * 0.5), features.line.size(), stride):
		var point := features.line[index]
		var emitter := AudioStreamPlayer3D.new()
		emitter.stream = STREAM_SOUND
		emitter.bus = &"SFX"
		emitter.position = Vector3(point.x, features.line_ws[index], point.y)
		emitter.volume_db = -11.0
		emitter.unit_size = 4.0
		emitter.max_db = -8.0
		emitter.max_distance = 25.0
		water.add_child(emitter)
		emitter.play(fmod(features.line_s[index] * 0.37, STREAM_SOUND.get_length()))


func _build_collision() -> void:
	var body := StaticBody3D.new()
	body.name = "TerrainCollider"
	body.collision_layer = 1
	body.collision_mask = 0
	var cs := CollisionShape3D.new()
	cs.shape = data.make_collision_shape()
	# HeightMapShape3D is centred on its node; the map spans origin..origin+size.
	var s := data.size_m()
	cs.position = Vector3(data.origin.x + s.x * 0.5, 0.0, data.origin.y + s.y * 0.5)
	body.add_child(cs)
	add_child(body)


## Physics raycast straight down; falls back to the heightmap outside physics frames.
func raycast_height(x: float, z: float) -> float:
	var space := get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(Vector3(x, 1000.0, z), Vector3(x, -1000.0, z), 1)
	var hit := space.intersect_ray(q)
	return hit.position.y if hit else data.get_height(x, z)
