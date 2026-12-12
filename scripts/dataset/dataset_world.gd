extends Node

const Mask := preload("res://scripts/dataset/dataset_mask.gd")
const ENVIRONMENT := preload("res://scenes/Environment.tscn")
const MUSHROOM_PARTS := 4
const FOLIAGE_KEYS := [
	"festuca_01", "festuca_02", "festuca_03", "poa_01", "poa_02",
	"dry_tuft_01", "wild_dry_01", "thymus_01", "astragalus_01", "achillea_01",
	"artemisia_01", "verbascum_01",
]
const NEAR_RADIUS := 11.0

var rgb := SubViewport.new()
var mask := SubViewport.new()
var rgb_camera := Camera3D.new()
var mask_camera := Camera3D.new()
var terrain := Terrain.new()
var scatter := VegetationScatter.new()
var masks := Mask.new()
var occluders := Node3D.new()
var targets := Node3D.new()
var sun: DirectionalLight3D
var mushroom_meshes := {}
var other_meshes := {}  # [species, variant] -> Mesh (YOLO "other_mushroom" distractors)
var vegetation := {}


func initialize(resolution: Vector2i) -> bool:
	_configure_view(rgb, rgb_camera, resolution, 1)
	rgb.world_3d = World3D.new()
	_configure_view(mask, mask_camera, resolution, Mask.LAYER)
	mask.world_3d = rgb.world_3d
	mask_camera.environment = Environment.new()
	mask_camera.environment.background_mode = Environment.BG_COLOR
	mask_camera.environment.background_color = Color.BLACK
	var environment := ENVIRONMENT.instantiate()
	var world_environment := environment.get_node("WorldEnvironment") as WorldEnvironment
	world_environment.environment = world_environment.environment.duplicate()
	world_environment.environment.ssao_enabled = false
	world_environment.environment.glow_enabled = false
	sun = environment.get_node("Sun")
	sun.light_cull_mask = 1
	sun.directional_shadow_max_distance = 24.0
	rgb.add_child(environment)

	terrain.name = "Terrain"
	rgb.add_child(terrain)
	if terrain.data.heights.is_empty():
		return false
	rgb.add_child(occluders)
	rgb.add_child(targets)
	if terrain.water:
		var water_material: ShaderMaterial = terrain.water.material_override.duplicate()
		var still := Shader.new()
		still.code = water_material.shader.code.replace("TIME", "0.0")
		water_material.shader = still
		terrain.water.material_override = water_material
	_mirror_static(terrain)

	scatter.terrain_path = ^"../Terrain"
	scatter.legacy_terrain_cover = false
	scatter.mushroom_density = 0.0
	scatter.other_mushroom_density = 0.0  # spawned and labelled per sample below instead
	rgb.add_child(scatter)
	_mirror_static(scatter)

	var forest := Forest.new()
	forest.shadows = false
	rgb.add_child(forest)
	_mirror_static(forest)

	for variant: String in VegetationScatter.MUSHROOMS:
		var mesh: ArrayMesh = scatter.meshes[variant]
		mushroom_meshes[variant] = _cluster_parts(mesh) if variant == "mushroom_cluster" else [mesh]
	if mushroom_meshes["mushroom_cluster"].size() != MUSHROOM_PARTS:
		push_error("Cluster asset could not be partitioned into individual mushrooms")
		return false
	for m: Array in OtherMushrooms.models():
		other_meshes[m] = scatter.meshes[OtherMushrooms.group_key(m[0], m[1])]
	_load_vegetation()
	return not vegetation.is_empty()


func _configure_view(view: SubViewport, camera: Camera3D, resolution: Vector2i, layers: int) -> void:
	view.size = resolution
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	view.use_taa = false
	view.use_debanding = false
	view.positional_shadow_atlas_size = 0
	add_child(view)
	camera.cull_mask = layers
	camera.near = 0.035
	camera.far = 500.0
	view.add_child(camera)
	camera.make_current()


func _mirror_static(root: Node3D) -> void:
	for node: GeometryInstance3D in root.find_children("*", "GeometryInstance3D", true, false):
		# Fade introduces partially covered color pixels. Choose the same hard LOD
		# range in both views. Forest materials are created per Forest node.
		node.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
		node.visibility_range_begin_margin = 0.0
		node.visibility_range_end_margin = 0.0
		if node is MultiMeshInstance3D:
			var mesh: Mesh = node.multimesh.mesh
			for i in mesh.get_surface_count():
				var material := mesh.surface_get_material(i) as ShaderMaterial
				if material and material.shader.resource_path.get_file() in ["tree_bark.gdshader", "tree_foliage.gdshader"]:
					material.set_shader_parameter("wind_strength", 0.0)
		masks.mirror(node, occluders)


func _cluster_parts(cluster: ArrayMesh) -> Array:
	# The existing Blender exporter appends each fruiting body in order, with
	# identical topology. Verify that the four index runs share no vertices.
	var parts := []
	for part in MUSHROOM_PARTS:
		parts.append(ArrayMesh.new())
	for surface in cluster.get_surface_count():
		var arrays := cluster.surface_get_arrays(surface)
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		@warning_ignore("integer_division")
		var stride := indices.size() / MUSHROOM_PARTS
		if stride == 0 or indices.size() != stride * MUSHROOM_PARTS or stride % 3 != 0:
			return []
		var owner := {}
		for part in MUSHROOM_PARTS:
			var selected := indices.slice(part * stride, (part + 1) * stride)
			for vertex in selected:
				if owner.has(vertex) and owner[vertex] != part:
					return []
				owner[vertex] = part
			# Deindexing only the selected triangles preserves all existing
			# positions, normals, UVs and tangents without the unused vertices.
			var source := SurfaceTool.new()
			var subset: Array = arrays.duplicate()
			subset[Mesh.ARRAY_INDEX] = selected
			var temporary := ArrayMesh.new()
			temporary.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, subset)
			source.create_from(temporary, 0)
			source.deindex()
			source.set_material(cluster.surface_get_material(surface))
			source.commit(parts[part])
	return parts


func _load_vegetation() -> void:
	var material := ShaderMaterial.new()
	material.shader = ErzurumEcosystem.SHADER
	material.set_shader_parameter("albedo_mask", load("res://assets/erzurum/leaf_albedo_mask.png"))
	material.set_shader_parameter("normal_tex", load("res://assets/erzurum/leaf_normal.png"))
	material.set_shader_parameter("roughness_tex", load("res://assets/erzurum/leaf_roughness.png"))
	material.set_shader_parameter("wind_strength", 0.0)
	var library := (load("res://assets/erzurum/erzurum_lod1.glb") as PackedScene).instantiate()
	for object: MeshInstance3D in library.find_children("*", "MeshInstance3D", true, false):
		var key := String(object.name).get_slice("_LOD", 0)
		if key in FOLIAGE_KEYS:
			_add_batch(key, object.mesh, material, 288)
	library.free()
	for key: String in VegetationScatter.PLANTS:
		_add_batch(key, scatter.meshes[key], null, 18)
	for key in ["rock_4", "rock_1", "dung_cow_dry"]:
		_add_batch(key, scatter.meshes[key], null, 24)


func _add_batch(key: String, mesh: Mesh, material: Material, capacity: int) -> void:
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_custom_data = material != null
	multi.mesh = mesh
	multi.instance_count = capacity
	multi.visible_instance_count = 0
	multi.custom_aabb = AABB(Vector3(-14, -10, -14), Vector3(28, 25, 28))
	var node := MultiMeshInstance3D.new()
	node.multimesh = multi
	node.material_override = material
	if capacity > 24:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rgb.add_child(node)
	var twin := masks.mirror(node, occluders) as MultiMeshInstance3D
	vegetation[key] = {"rgb": node, "mask": twin, "capacity": capacity, "count": 0}


func compose(seed_value: int, negative: bool, attempt: int, config: Dictionary) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value * 127 + attempt
	var center := _choose_center(rng)
	var anchor := _ground(center)
	var heading := rng.randf_range(-PI, PI)
	var height := rng.randf_range(config.height_min, config.height_max)
	var tilt := rng.randf_range(config.tilt_min, config.tilt_max)
	var distance := minf(height / tan(deg_to_rad(tilt)), 7.0)
	var along := Vector2(cos(heading), sin(heading))
	var eye := _ground(center + along * distance) + Vector3.UP * height
	rgb_camera.position = eye
	rgb_camera.look_at(anchor + Vector3.UP * 0.035)
	var roll := rng.randf_range(-0.07, 0.07)
	rgb_camera.fov = rng.randf_range(44.0, 65.0)
	var framing := deg_to_rad(rgb_camera.fov) * 0.21
	rgb_camera.rotate_object_local(Vector3.UP, rng.randf_range(-framing, framing))
	rgb_camera.rotate_object_local(Vector3.RIGHT, rng.randf_range(-framing, framing))
	var angles := rgb_camera.rotation_degrees
	angles.x = clampf(angles.x, -float(config.tilt_max), -float(config.tilt_min))
	rgb_camera.rotation_degrees = angles
	rgb_camera.rotate_object_local(Vector3.BACK, roll)
	mask_camera.transform = rgb_camera.transform
	mask_camera.fov = rgb_camera.fov
	sun.rotation_degrees = Vector3(-rng.randf_range(21.0, 76.0), rng.randf_range(-180.0, 180.0), 0)
	sun.light_energy = rng.randf_range(0.78, 1.65)
	sun.light_color = Color(1.0, rng.randf_range(0.86, 1.0), rng.randf_range(0.73, 0.99))

	for child in targets.get_children():
		child.free()
	var ids := {}
	var roots: Array[Vector2] = []
	if not negative:
		var mushroom_rng := RandomNumberGenerator.new()
		mushroom_rng.seed = seed_value * 131 + attempt
		_spawn_targets(mushroom_rng, center, height, ids, roots)
	# Non-target species in positives and negatives (hard negatives for çaşır).
	# Own RNG: the çaşır targets and foreground cover keep their seeded layout.
	var other_rng := RandomNumberGenerator.new()
	other_rng.seed = seed_value * 137 + attempt + 7
	_spawn_others(other_rng, center, height, ids, roots, config)
	var density := rng.randf_range(config.density_min, config.density_max)
	_scatter_foreground(rng, anchor, density, roots)
	return {"instances": ids, "camera": _vector(eye), "target": _vector(anchor),
		"height_m": height, "angle_deg": rad_to_deg(asin(clampf(-rgb_camera.global_basis.z.dot(Vector3.DOWN), -1.0, 1.0))),
		"fov_deg": rgb_camera.fov, "sun_rotation": _vector(sun.rotation_degrees),
		"sun_energy": sun.light_energy, "sun_rgb": [sun.light_color.r, sun.light_color.g, sun.light_color.b],
		"plant_density": density}


func _choose_center(rng: RandomNumberGenerator) -> Vector2:
	for attempt in 200:
		var center := Vector2(rng.randf_range(-178.0, 178.0), rng.randf_range(-164.0, 174.0))
		if terrain.data.get_stream_edge(center.x, center.y) > 5.5 and terrain.data.get_slope_deg(center.x, center.y) < 26.0:
			return center
	return Vector2.ZERO


func _ground(at: Vector2) -> Vector3:
	return Vector3(at.x, terrain.data.get_height(at.x, at.y), at.y)


func _spawn_targets(rng: RandomNumberGenerator, center: Vector2, height: float, ids: Dictionary, roots: Array[Vector2]) -> void:
	var variants := mushroom_meshes.keys()
	var amount := rng.randi_range(1, 7)
	var spread := clampf(height * 0.34, 0.34, 1.6)
	for index in amount:
		var offset := Vector2.from_angle(rng.randf_range(-PI, PI)) * rng.randf_range(0.14, spread)
		var at := center + (offset if index else Vector2.ZERO)
		if roots.any(func(root: Vector2): return root.distance_to(at) < 0.16):
			continue
		var variant: String = variants[rng.randi_range(0, variants.size() - 1)]
		var position := _ground(at)
		position.y = terrain.raycast_height(at.x, at.y) - rng.randf_range(0.001, 0.010)
		var up := Vector3.UP.lerp(terrain.data.get_normal(at.x, at.y), 0.52).normalized()
		var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, rng.randf_range(-PI, PI))
		var transform := Transform3D(basis.scaled(Vector3.ONE * rng.randf_range(0.83, 1.55)), position)
		roots.append(at)
		var part := 0
		for mesh: Mesh in mushroom_meshes[variant]:
			var id := ids.size() + 1
			var instance := MeshInstance3D.new()
			instance.mesh = mesh
			instance.transform = transform
			targets.add_child(instance)
			var silhouette := MeshInstance3D.new()
			silhouette.mesh = mesh
			silhouette.transform = transform
			silhouette.layers = Mask.LAYER
			silhouette.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			masks.apply_target(silhouette, id)
			targets.add_child(silhouette)
			ids[id] = {"variant": variant, "part": part, "position": _vector(position),
				"class": "mushroom", "yolo_class_id": 0}
			part += 1


func _spawn_others(rng: RandomNumberGenerator, center: Vector2, height: float, ids: Dictionary, roots: Array[Vector2], config := {}) -> void:
	if rng.randf() >= float(config.get("others_chance", 0.55)):
		return
	var models := other_meshes.keys()
	var spread := clampf(height * 0.4, 0.4, 1.8)
	var taken: Array[Vector2] = roots.duplicate()
	for index in rng.randi_range(1, maxi(1, int(config.get("others_max", 4.0)))):
		var at := center + Vector2.from_angle(rng.randf_range(-PI, PI)) * rng.randf_range(0.12, spread)
		if taken.any(func(root: Vector2): return root.distance_to(at) < 0.16) or terrain.data.in_water(at.x, at.y, 0.2):
			continue
		taken.append(at)
		var model: Array = models[rng.randi_range(0, models.size() - 1)]
		var mesh: Mesh = other_meshes[model]
		var position := _ground(at)
		position.y = terrain.raycast_height(at.x, at.y) - rng.randf_range(0.001, 0.006)
		var up := Vector3.UP.lerp(terrain.data.get_normal(at.x, at.y), 0.52).normalized()
		var basis := Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, rng.randf_range(-PI, PI))
		var transform := Transform3D(basis.scaled(Vector3.ONE * rng.randf_range(0.85, 1.2)), position)
		var id := ids.size() + 1
		var instance := MeshInstance3D.new()
		instance.mesh = mesh
		instance.transform = transform
		targets.add_child(instance)
		var silhouette := MeshInstance3D.new()
		silhouette.mesh = mesh
		silhouette.transform = transform
		silhouette.layers = Mask.LAYER
		silhouette.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		masks.apply_target(silhouette, id)
		targets.add_child(silhouette)
		var meta := OtherMushrooms.metadata(model[0], model[1], "", transform.basis.get_scale().x)
		meta.erase("instance_id")  # dataset_job sets the per-frame instance id
		meta.merge({"variant": model[1], "part": 0, "position": _vector(position), "class": OtherMushrooms.REGISTRY_CLASS})
		ids[id] = meta


func _scatter_foreground(rng: RandomNumberGenerator, anchor: Vector3, density: float, roots: Array[Vector2]) -> void:
	var center := Vector2(anchor.x, anchor.z)
	var herbs := []
	for key: String in FOLIAGE_KEYS:
		if vegetation.has(key):
			herbs.append(key)
	for batch: Dictionary in vegetation.values():
		batch.count = 0
		batch.rgb.position = anchor
		batch.mask.position = anchor
	for trial in roundi(580 * density):
		var radius := NEAR_RADIUS * sqrt(rng.randf())
		var at := center + Vector2.from_angle(rng.randf_range(-PI, PI)) * radius
		if terrain.data.in_water(at.x, at.y, 0.2):
			continue
		var roll := rng.randf()
		var key: String
		var scale := rng.randf_range(0.61, 1.4)
		if roll < 0.045:
			key = VegetationScatter.PLANTS.keys()[rng.randi_range(0, VegetationScatter.PLANTS.size() - 1)]
		elif roll < 0.08:
			key = ["rock_4", "rock_4", "rock_1", "dung_cow_dry"][rng.randi_range(0, 3)]
		else:
			key = herbs[rng.randi_range(0, herbs.size() - 1)]
		_place_cover(rng, anchor, at, key, scale)
	for root: Vector2 in roots:
		if rng.randf() < minf(0.44 * density, 0.72):
			var at := root + Vector2.from_angle(rng.randf_range(-PI, PI)) * rng.randf_range(0.05, 0.19)
			_place_cover(rng, anchor, at, "festuca_01", rng.randf_range(0.48, 0.9))
	for batch: Dictionary in vegetation.values():
		batch.rgb.multimesh.visible_instance_count = batch.count
		batch.mask.multimesh.visible_instance_count = batch.count


func _place_cover(rng: RandomNumberGenerator, anchor: Vector3, at: Vector2, key: String, scale: float) -> void:
	var batch: Dictionary = vegetation[key]
	if batch.count >= batch.capacity:
		return
	var position := _ground(at) - anchor - Vector3.UP * 0.015
	var basis := Basis(Vector3.UP, rng.randf_range(-PI, PI)).scaled(Vector3.ONE * scale)
	var transform := Transform3D(basis, position)
	var multi: MultiMesh = batch.rgb.multimesh
	var twin: MultiMesh = batch.mask.multimesh
	multi.set_instance_transform(batch.count, transform)
	if twin != multi:
		twin.set_instance_transform(batch.count, transform)
	if multi.use_custom_data:
		multi.set_instance_custom_data(batch.count, Color(rng.randf_range(0.1, 0.65), 0, 0))
	batch.count += 1


func capture_mask() -> Image:
	# Sample visibility first. A rejected positive never incurs RGB readback.
	mask.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	return mask.get_texture().get_image()


func capture_rgb() -> Image:
	rgb.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	return rgb.get_texture().get_image()


static func _vector(value: Vector3) -> Array:
	return [value.x, value.y, value.z]
