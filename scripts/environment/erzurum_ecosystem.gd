class_name ErzurumEcosystem
extends Node3D
## Seeded Palandöken-inspired vegetation. Habitat weights are visual proxies for the
## synthetic terrain. Scatter is generated once; render batches stream by camera distance.

@export var seed := 8261
@export_range(0.0, 2.0, 0.05) var plant_density := 1.0
@export_range(0.0, 2.0, 0.05) var stone_density := 1.0
@export_range(0.45, 1.6, 0.05) var draw_distance := 1.0
@export_range(0.0, 2.0, 0.05) var wind := 0.9
@export var base_altitude_m := 2130.0
@export_range(0.0, 0.7, 0.05) var partial_mushroom_cover := 0.28

const CHUNK := 24.0
const GRID := 0.65
const MUSH_GRID := 1.4
const CATALOG_PATH := "res://assets/erzurum/catalog.json"
const SHADER := preload("res://shaders/erzurum_foliage.gdshader")
# Trials/m², cluster radius (m), shoots per cluster, slope limit (degrees),
# preferred moisture and tolerance, affinities [green, straw, soil, gravel],
# preferred altitude and tolerance (metres), minimum root spacing (m).
const HABITATS := {
	"festuca": [0.160, 1.6, 9, 32.0, 0.41, 0.58, Vector4(1.0, 1.04, 0.36, 0.35), 2185.0, 255.0, 0.16],
	"poa": [0.062, 1.8, 8, 26.0, 0.61, 0.43, Vector4(1.3, 0.57, 0.12, 0.16), 2135.0, 230.0, 0.20],
	"astragalus": [0.013, 2.3, 4, 34.0, 0.27, 0.46, Vector4(0.63, 1.0, 0.71, 0.85), 2170.0, 160.0, 0.40],
	"thymus": [0.024, 1.5, 6, 34.0, 0.26, 0.49, Vector4(0.62, 1.02, 0.82, 0.92), 2155.0, 172.0, 0.25],
	"artemisia": [0.016, 2.1, 5, 32.0, 0.23, 0.48, Vector4(0.41, 1.04, 1.05, 0.83), 2148.0, 195.0, 0.34],
	"acantholimon": [0.013, 2.0, 4, 39.0, 0.21, 0.48, Vector4(0.36, 0.72, 0.72, 1.35), 2200.0, 140.0, 0.30],
	"verbascum": [0.0040, 2.7, 4, 29.0, 0.38, 0.47, Vector4(0.60, 0.78, 1.25, 0.92), 2145.0, 150.0, 0.42],
	"achillea": [0.014, 1.2, 6, 29.0, 0.47, 0.49, Vector4(1.03, 0.87, 0.53, 0.36), 2148.0, 176.0, 0.23],
	"centaurea": [0.009, 1.1, 5, 30.0, 0.34, 0.48, Vector4(0.70, 1.10, 0.93, 0.66), 2170.0, 164.0, 0.25],
	"rheum": [0.0060, 3.1, 4, 41.0, 0.30, 0.48, Vector4(0.19, 0.63, 0.85, 1.54), 2180.0, 132.0, 0.53],
	"trifolium": [0.016, 1.1, 7, 24.0, 0.66, 0.41, Vector4(1.34, 0.57, 0.29, 0.15), 2135.0, 150.0, 0.16],
	"rosa": [0.0015, 3.8, 2, 25.0, 0.55, 0.40, Vector4(1.07, 0.70, 0.54, 0.33), 2127.0, 122.0, 0.58],
	"wild_dry": [0.026, 1.8, 5, 34.0, 0.24, 0.57, Vector4(0.51, 1.35, 0.68, 0.70), 2150.0, 230.0, 0.20],
	"dry_tuft": [0.048, 1.3, 7, 33.0, 0.24, 0.52, Vector4(0.22, 1.30, 0.71, 0.63), 2160.0, 230.0, 0.18],
	"branch": [0.005, 1.0, 2, 30.0, 0.34, 0.56, Vector4(0.62, 1.16, 1.02, 0.65), 2140.0, 220.0, 0.36],
}

var data: TerrainData
var catalog: Dictionary
var meshes := {}
var chunks := {}
var stats := {}
var occupied := {}
var mushrooms := {}
var protected_plants := {}
var wet_noise := FastNoiseLite.new()
var patch_noise := FastNoiseLite.new()
var species_noise := FastNoiseLite.new()
var foliage := ShaderMaterial.new()
var dry_foliage := ShaderMaterial.new()
var collision_body: StaticBody3D
var rock_shapes := {}
var refresh_time := 0.0
var active_nodes := 0
var last_camera := Vector3.INF
var last_range := -1.0
var grass_shadows := false


func build(terrain: Terrain, legacy: VegetationScatter) -> void:
	data = terrain.data
	var started := Time.get_ticks_msec()
	var file := FileAccess.open(CATALOG_PATH, FileAccess.READ)
	catalog = JSON.parse_string(file.get_as_text())
	for lod in 3:
		var library := (load("res://assets/erzurum/erzurum_lod%d.glb" % lod) as PackedScene).instantiate()
		for object in library.find_children("*", "MeshInstance3D", true, false):
			var key: String = String(object.name).get_slice("_LOD", 0)
			if not meshes.has(key):
				meshes[key] = [null, null, null]
			meshes[key][lod] = object.mesh
		library.free()
	assert(meshes.size() == catalog.assets.size())
	foliage.shader = SHADER
	foliage.set_shader_parameter("albedo_mask", load("res://assets/erzurum/leaf_albedo_mask.png"))
	foliage.set_shader_parameter("normal_tex", load("res://assets/erzurum/leaf_normal.png"))
	foliage.set_shader_parameter("roughness_tex", load("res://assets/erzurum/leaf_roughness.png"))
	foliage.set_shader_parameter("wind_strength", wind)
	dry_foliage = foliage.duplicate()
	dry_foliage.set_shader_parameter("wind_strength", 0.0)

	wet_noise.seed = seed + 29
	wet_noise.frequency = 0.012
	patch_noise.seed = seed + 301
	patch_noise.frequency = 0.059
	species_noise.frequency = 0.038
	species_noise.fractal_octaves = 2
	for p in legacy.mushroom_sites:
		_store_point(mushrooms, Vector2(p.x, p.z), MUSH_GRID)
	if legacy.registry:
		for entry in legacy.registry.entries:
			if entry["class"] == "plant" or entry["class"] == "dung":
				_store_point(protected_plants, Vector2(entry.position[0], entry.position[2]), MUSH_GRID)
	collision_body = StaticBody3D.new()
	collision_body.name = "BoulderColliders"
	collision_body.collision_layer = 2
	collision_body.collision_mask = 0
	add_child(collision_body)

	for group in ["rock_2", "rock_3"]:
		var mesh: Mesh = legacy.meshes[group]
		for items: Array in legacy.buckets.get(group, {}).values():
			for item: Array in items:
				var xf: Transform3D = item[0]
				var size := mesh.get_aabb().size * xf.basis.get_scale()
				if size.y < 0.46 or maxf(size.x, size.z) < 0.76:
					continue
				_add_collider(group, mesh, xf)
				_reserve_rock(Vector2(xf.origin.x, xf.origin.z), maxf(size.x, size.z))
	_scatter_minerals()
	for group in HABITATS:
		var density := stone_density if group == "branch" else plant_density
		_scatter_species(group, density)
	_add_partial_cover()
	stats["variants"] = stats.get("used_variants", {}).size()
	stats["chunks"] = chunks.size()
	stats["colliders"] = collision_body.get_child_count()
	stats["generation_ms"] = Time.get_ticks_msec() - started
	print("[erzurum] ", summary())
	var camera := get_viewport().get_camera_3d()
	if camera:
		refresh(camera.global_position)


func summary() -> Dictionary:
	var out := stats.duplicate()
	out.erase("used_variants")
	out["active_batches"] = active_nodes
	return out


func _index(point: Vector2, size: float) -> Vector2i:
	return Vector2i(floori(point.x / size), floori(point.y / size))


func _store_point(grid: Dictionary, at: Vector2, size: float) -> void:
	var key := _index(at, size)
	if not grid.has(key):
		grid[key] = []
	grid[key].append(at)


func _clearance(grid: Dictionary, p: Vector2, grid_size: float, max_range: float) -> float:
	var key := _index(p, grid_size)
	var limit := ceili(max_range / grid_size)
	var best := max_range * max_range
	for y in range(key.y - limit, key.y + limit + 1):
		for x in range(key.x - limit, key.x + limit + 1):
			var list: Array = grid.get(Vector2i(x, y), [])
			for q: Vector2 in list:
				best = minf(best, p.distance_squared_to(q))
	return sqrt(best)


func _sample(p: Vector2) -> Dictionary:
	var surface := data.get_surface(p.x, p.y)
	var feature := data.get_feature(p.x, p.y)
	var n := data.get_normal(p.x, p.y)
	var h := data.get_height(p.x, p.y)
	var moisture := clampf(0.35 + 0.35 * surface.x - 0.20 * surface.y + feature.y * 0.58
		+ wet_noise.get_noise_2dv(p) * 0.33 - (h - 20.0) * 0.003, 0.0, 1.0)
	return {"surface": surface, "feature": feature, "normal": n, "height": h, "wet": moisture,
		"slope": rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))}


func _habitat(bio: Dictionary, cfg: Array) -> float:
	var substrate: float = bio.surface.dot(cfg[6])
	var dampness := 1.0 - absf(bio.wet - cfg[4]) / float(cfg[5])
	var altitude := 1.0 - absf(base_altitude_m + bio.height - cfg[7]) / float(cfg[8])
	return substrate * maxf(dampness, 0.0) * maxf(altitude, 0.0) 		* (1.0 - smoothstep(cfg[3] * 0.62, cfg[3], bio.slope))


func _rand_point(rng: RandomNumberGenerator) -> Vector2:
	return data.origin + data.size_m() * Vector2(rng.randf(), rng.randf())


func _scatter_species(group: String, density: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, group, "habitat"])
	species_noise.seed = hash(group) % 1000003 + seed
	var cfg: Array = HABITATS[group]
	var variants: Array = catalog.groups[group]
	var area := data.size_m()
	for trial in int(area.x * area.y * cfg[0] * density):
		var center := _rand_point(rng)
		if data.in_water(center.x, center.y, 0.35):
			continue
		var patch := smoothstep(-0.36, 0.66, patch_noise.get_noise_2dv(center) * 0.65
			+ species_noise.get_noise_2dv(center) * 0.76)
		var regional := _habitat(_sample(center), cfg) * patch
		if rng.randf() > regional * (1.15 if center.length() < 74.0 else 0.72):
			continue
		var dominant := rng.randi_range(0, variants.size() - 1)
		# Pale pink cushions and tall flowering spikes are sparse at the seasonal boundary.
		if group in ["acantholimon", "verbascum", "rosa", "rheum"] and rng.randf() < 0.60:
			dominant = rng.randi_range(0, variants.size() - 2)
		for i in rng.randi_range(2, cfg[2]):
			var p := center + Vector2.from_angle(rng.randf() * TAU) * sqrt(rng.randf()) * float(cfg[1])
			if not data.contains(p.x, p.y) or data.in_water(p.x, p.y, 0.29):
				continue
			# animal trail: bare trampled tread, only the odd survivor
			if rng.randf() < data.get_trail(p.x, p.y) * 0.95:
				continue
			# trees: keep trunks / shrub bases clear, sparse understorey on needle litter
			if not data.tree_free(p.x, p.y, 0.25) or rng.randf() < data.get_litter(p.x, p.y) * 0.85:
				continue
			var substrate := _sample(p)
			if rng.randf() > minf(1.0, _habitat(substrate, cfg) * 2.1) or substrate.feature.x > 0.71:
				continue
			var key: String = variants[dominant if rng.randf() < 0.82 else rng.randi_range(0, variants.size() - 1)]
			var sc := rng.randf_range(0.73, 1.17)
			var width: float = catalog.assets[key].width * sc
			var clearance := clampf(width * 0.58 + 0.20, 0.29, 1.10)
			if _clearance(mushrooms, p, MUSH_GRID, clearance) < clearance:
				continue
			if _clearance(protected_plants, p, MUSH_GRID, maxf(0.26, width * 0.5)) < maxf(0.26, width * 0.5):
				continue
			var spacing: float = cfg[9]
			if _clearance(occupied, p, GRID, spacing) < spacing:
				continue
			_store_point(occupied, p, GRID)
			_place(key, p, substrate, rng.randf() * TAU, sc, 0.64 if group in ["thymus", "branch", "festuca"] else 0.39)


func _scatter_minerals() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "geology"])
	var area := data.size_m()
	for group: String in ["rock", "stone"]:
		var large: bool = group == "rock"
		var variants: Array = catalog.groups[group]
		for i in int(area.x * area.y * (0.012 if large else 0.26) * stone_density):
			var p := _rand_point(rng)
			if data.in_water(p.x, p.y, 0.2 if large else -0.18):
				continue
			if large and data.get_trail(p.x, p.y) > 0.25:
				continue
			if not data.tree_free(p.x, p.y, 0.6 if large else 0.12):
				continue
			var s := _sample(p)
			var w: Vector4 = s.surface
			var ridge := smoothstep(11.0, 30.0, s.slope)
			var talus := smoothstep(-0.15, 0.60, patch_noise.get_noise_2dv(p * 1.8 + Vector2(14, 8)))
			var chance: float = (w.w * 0.68 + w.z * 0.22 + ridge*0.24 + s.feature.x*1.10 + s.feature.y*0.17) * (0.15 + 0.89 * talus)
			if not large:
				chance += s.feature.y * 0.10 + w.y*talus*0.058
			if rng.randf() >= chance:
				continue
			var key: String = variants[rng.randi_range(0, variants.size() - 1)]
			var scale := rng.randf_range(0.48, 1.37) if large else rng.randf_range(0.53, 1.22)
			var width: float = catalog.assets[key].width * scale
			var gap := clampf(width * 0.55 + 0.14, 0.2, 1.55)
			if _clearance(mushrooms, p, MUSH_GRID, gap) < gap or _clearance(protected_plants, p, MUSH_GRID, gap) < gap:
				continue
			var minimum := clampf(width * 0.65, 0.08, 1.6)
			if _clearance(occupied, p, GRID, minimum) < minimum:
				continue
			if large:
				_reserve_rock(p, width)
			else:
				_store_point(occupied, p, GRID)
			_place(key, p, s, rng.randf() * TAU, scale, 0.86)


func _reserve_rock(at: Vector2, width: float) -> void:
	_store_point(occupied, at, GRID)
	if width > 0.4:
		for j in 8:
			_store_point(occupied, at + Vector2.from_angle(TAU * j / 8) * width * 0.37, GRID)


func _add_collider(key: String, mesh: Mesh, xf: Transform3D) -> void:
	if not rock_shapes.has(key):
		rock_shapes[key] = mesh.create_convex_shape(true, true)
	var collider := CollisionShape3D.new()
	collider.shape = rock_shapes[key]
	collider.transform = xf
	collision_body.add_child(collider)


func _add_partial_cover() -> void:
	if plant_density == 0.0 or partial_mushroom_cover == 0.0:
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([seed, "partial cover"])
	var variant: String = catalog.groups.festuca[0]
	for points: Array in mushrooms.values():
		for center: Vector2 in points:
			if rng.randf() > partial_mushroom_cover * minf(plant_density, 1.0):
				continue
			var at := center + Vector2.from_angle(rng.randf() * TAU) * rng.randf_range(0.09, 0.15)
			if not data.contains(at.x, at.y) or data.in_water(at.x, at.y, 0.2):
				continue
			if _clearance(mushrooms, at, MUSH_GRID, 0.085) < 0.085 or _clearance(occupied, at, GRID, 0.16) < 0.16:
				continue
			_store_point(occupied, at, GRID)
			_place(variant, at, _sample(at), rng.randf() * TAU, rng.randf_range(0.33, 0.53), 0.65)
			stats["partial_cover"] = stats.get("partial_cover", 0) + 1


func _place(key: String, at: Vector2, s: Dictionary, yaw: float, scale: float, alignment: float) -> void:
	var group: String = catalog.assets[key].group
	var mineral := group in ["rock", "stone"]
	var height: float = catalog.assets[key].height * scale
	var sink := height * 0.22 if mineral else 0.016
	var normal := Vector3.UP.lerp(s.normal, alignment).normalized()
	var basis := Basis(Quaternion(Vector3.UP, normal)) * Basis(Vector3.UP, yaw)
	var transform := Transform3D(basis.scaled(Vector3.ONE * scale), Vector3(at.x, s.height - sink, at.y))
	if group == "rock" and height > 0.46 and catalog.assets[key].width * scale > 0.76:
		_add_collider(key, meshes[key][2], transform)
	var id := _index(at, CHUNK)
	if not chunks.has(id):
		chunks[id] = {"center": Vector2(id) * CHUNK + Vector2.ONE * CHUNK * 0.5, "batches": {}}
	var batches: Dictionary = chunks[id].batches
	if not batches.has(key):
		batches[key] = {"positions": [], "node": null, "lod": -1, "group": group,
			"bounds": AABB(transform.origin, Vector3.ZERO)}
	var batch: Dictionary = batches[key]
	batch.bounds = batch.bounds.expand(transform.origin)
	batch.positions.append([transform, clampf(0.63 - s.wet + s.surface.y * 0.25, 0.0, 0.75)])
	stats[group] = stats.get(group, 0) + 1
	if not stats.has("used_variants"):
		stats["used_variants"] = {}
	stats.used_variants[key] = true


func _render_distances(group: String) -> Vector3:
	match group:
		"rock": return Vector3(23.0, 72.0, 230.0) * draw_distance
		"stone", "branch": return Vector3(8.0, 21.0, 37.0) * draw_distance
		"festuca", "poa", "dry_tuft", "wild_dry": return Vector3(8.0, 18.0, 48.0) * draw_distance
		"rheum", "rosa", "verbascum", "astragalus": return Vector3(9.0, 21.0, 86.0) * draw_distance
		_: return Vector3(9.0, 21.0, 62.0) * draw_distance


func _process(delta: float) -> void:
	refresh_time += delta
	if refresh_time < 0.22 or chunks.is_empty():
		return
	refresh_time = 0.0
	var camera := get_viewport().get_camera_3d()
	if camera and (camera.global_position.distance_squared_to(last_camera) >= 4.0 or last_range != draw_distance):
		refresh(camera.global_position)


func refresh(camera: Vector3) -> void:
	last_camera = camera
	last_range = draw_distance
	var ground_camera := Vector2(camera.x, camera.z)
	active_nodes = 0
	for id: Vector2i in chunks:
		var cell: Dictionary = chunks[id]
		var ground_gap := maxf(0.0, ground_camera.distance_to(cell.center) - CHUNK * 0.71)
		if ground_gap > 230.0 * draw_distance + 6.0 and not cell.get("active", false):
			continue
		cell.active = false
		for key: String in cell.batches:
			var batch: Dictionary = cell.batches[key]
			var distances := _render_distances(batch.group)
			var bounds: AABB = batch.bounds
			var center := bounds.get_center()
			var nearest := camera.clamp(bounds.position, bounds.end)
			# Partial distance-to-center contribution limits LOD0 in broad batches
			# while retaining detailed small groups beside the camera.
			var distance := camera.distance_to(nearest) * 0.65 + camera.distance_to(center) * 0.35
			var node: MultiMeshInstance3D = batch.node
			if distance > distances.z + (6.0 if node else 0.0):
				if node:
					remove_child(node)
					node.queue_free()
					batch.node = null
					batch.lod = -1
				continue
			active_nodes += 1
			cell.active = true
			var want := 0 if distance < distances.x else (1 if distance < distances.y else 2)
			# A small dead band keeps mesh switches stable at chunk boundaries.
			if batch.lod == 0 and want == 1 and distance < distances.x + 1.8:
				want = 0
			elif batch.lod == 1 and want == 2 and distance < distances.y + 1.8:
				want = 1
			elif batch.lod == 1 and want == 0 and distance > distances.x - 1.8:
				want = 1
			elif batch.lod == 2 and want == 1 and distance > distances.y - 1.8:
				want = 2
			if node == null:
				node = _make_batch(id, key, batch, want)
				batch.node = node
			if want != batch.lod:
				node.multimesh.mesh = meshes[key][want]
				batch.lod = want
				_update_shadow(batch)



func toggle_grass_shadows() -> void:
	grass_shadows = not grass_shadows
	for cell: Dictionary in chunks.values():
		for batch: Dictionary in cell.batches.values():
			if batch.node and batch.group in ["festuca", "poa", "dry_tuft", "wild_dry"]:
				_update_shadow(batch)


func _update_shadow(batch: Dictionary) -> void:
	var tall_plant: bool = batch.group in ["astragalus", "rheum", "rosa", "verbascum"]
	var grass: bool = batch.group in ["festuca", "poa", "dry_tuft", "wild_dry"]
	var cast: bool = batch.group == "rock" or (batch.lod == 0 and (tall_plant or (grass and grass_shadows)))
	batch.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _make_batch(id: Vector2i, key: String, batch: Dictionary, lod: int) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = batch.group not in ["rock", "stone"]
	mm.mesh = meshes[key][lod]
	mm.instance_count = batch.positions.size()
	var origin := Vector3(id.x * CHUNK, 0.0, id.y * CHUNK)
	var bounds := AABB()
	for i in batch.positions.size():
		var entry: Array = batch.positions[i]
		var at: Transform3D = entry[0]
		at.origin -= origin
		mm.set_instance_transform(i, at)
		if mm.use_custom_data:
			mm.set_instance_custom_data(i, Color(entry[1], 0.0, 0.0, 1.0))
		var item_bounds: AABB = at * (meshes[key][0] as Mesh).get_aabb()
		bounds = item_bounds if i == 0 else bounds.merge(item_bounds)
	mm.custom_aabb = bounds.grow(0.14)
	var node := MultiMeshInstance3D.new()
	node.name = "%s_%d_%d" % [key, id.x, id.y]
	node.multimesh = mm
	node.position = origin
	if mm.use_custom_data:
		node.material_override = dry_foliage if batch.group == "branch" else foliage
	add_child(node)
	return node


func export_preview(path: String, cameras: Dictionary, legacy: VegetationScatter) -> void:
	var out := {"instances": {}, "cameras": cameras}
	for cell: Dictionary in chunks.values():
		for key: String in cell.batches:
			var batch: Dictionary = cell.batches[key]
			if not out.instances.has(key):
				out.instances[key] = []
			for entry: Array in batch.positions:
				var xf: Transform3D = entry[0]
				var distance := INF
				for shot: Dictionary in cameras.values():
					var location := Vector3(shot.location[0], shot.location[1], shot.location[2])
					distance = minf(distance, xf.origin.distance_to(location))
				if distance > (240.0 if batch.group == "rock" else 50.0):
					continue
				out.instances[key].append([_components(xf.origin), _components(xf.basis.x), _components(xf.basis.y),
					_components(xf.basis.z), 0 if distance < 15.0 else (1 if distance < 28.0 else 2)])
	for key in legacy.PLANTS.keys() + legacy.MUSHROOMS.keys() + legacy.ROCKS.keys():
		var items_near := []
		var radius := 110.0 if key.begins_with("rock_") else 47.0
		for items: Array in legacy.buckets.get(key, {}).values():
			for item: Array in items:
				var xf: Transform3D = item[0]
				for shot: Dictionary in cameras.values():
					var location := Vector3(shot.location[0], shot.location[1], shot.location[2])
					if xf.origin.distance_squared_to(location) < radius * radius:
						items_near.append([_components(xf.origin), _components(xf.basis.x), _components(xf.basis.y), _components(xf.basis.z), 0])
						break
		out.instances[key] = items_near
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(out))


func _components(v: Vector3) -> Array:
	return [v.x, v.y, v.z]
