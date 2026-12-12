extends SceneTree
## Run with Godot --headless --path . -s tests/verify_erzurum.gd.
## Ecosystem CLI settings after -- work here as well.

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var scene := (load("res://scenes/Main.tscn") as PackedScene).instantiate()
	if "--legacy-cover-reference" in OS.get_cmdline_user_args():
		scene.get_node("Vegetation").legacy_terrain_cover = true
	root.add_child(scene)
	var ecosystem: ErzurumEcosystem = scene.get_node("ErzurumEcosystem")
	var registry: AnnotationRegistry = scene.get_node("AnnotationRegistry")
	var terrain: Terrain = scene.get_node("Terrain")
	var result := ecosystem.summary()
	var catalog_counts := {}
	var decreasing := true
	for key: String in ecosystem.meshes:
		var group: String = ecosystem.catalog.assets[key].group
		catalog_counts[group] = catalog_counts.get(group, 0) + 1
		var last_indices := INF
		for mesh: Mesh in ecosystem.meshes[key]:
			var indices: int = mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size()
			decreasing = decreasing and indices > 0 and indices < last_indices
			last_indices = indices

	var snapshot := HashingContext.new()
	snapshot.start(HashingContext.HASH_SHA256)
	var submerged := 0
	var floating := 0
	var plant_count := 0
	for cell: Dictionary in ecosystem.chunks.values():
		for key: String in cell.batches:
			var batch: Dictionary = cell.batches[key]
			for point: Array in batch.positions:
				var transform: Transform3D = point[0]
				var p := transform.origin
				snapshot.update(var_to_bytes([key, transform]))
				if batch.group in ["stone", "rock"]:
					continue
				plant_count += 1
				if terrain.data.in_water(p.x, p.z, 0.0):
					submerged += 1
				if p.y > terrain.data.get_height(p.x, p.z) or p.y < terrain.data.get_height(p.x, p.z) - 0.03:
					floating += 1

	ecosystem.refresh(Vector3(-10.4, terrain.data.get_height(-10.4, -12.6) + 3, -12.6))
	var active_lods := [0, 0, 0]
	for cell: Dictionary in ecosystem.chunks.values():
		for batch: Dictionary in cell.batches.values():
			if batch.lod >= 0:
				active_lods[batch.lod] += 1

	await physics_frame
	await physics_frame
	var collider := ecosystem.collision_body
	var collision_hit := false
	for shape: CollisionShape3D in collider.get_children():
		var p := shape.global_position
		var ray := PhysicsRayQueryParameters3D.create(p + Vector3.UP * 3, p - Vector3.UP * 2, 2)
		var hit := root.world_3d.direct_space_state.intersect_ray(ray)
		if hit and hit.collider == collider:
			collision_hit = true
			break

	result["catalog"] = catalog_counts
	result["protected_layout_sha256"] = JSON.stringify(registry.entries).sha256_text()
	result["ecosystem_layout_sha256"] = snapshot.finish().hex_encode()
	result["protected_instances"] = {"casir": registry.count("plant"), "mushroom": registry.count("mushroom")}
	result["plant_and_debris_roots_checked"] = plant_count
	result["root_errors"] = floating
	result["underwater_plants"] = submerged
	result["smaller_successive_lods"] = decreasing
	result["active_batches"] = ecosystem.active_nodes
	result["active_batches_by_lod"] = active_lods
	result["boulder_raycast"] = collision_hit
	var roots_ok := floating == 0 and submerged == 0
	var catalog_ok := decreasing and ecosystem.meshes.size() == 77
	var legacy_ok := registry.count("plant") > 0 and registry.count("mushroom") > 0
	result["PASS"] = roots_ok and catalog_ok and legacy_ok and collision_hit
	if ecosystem.plant_density > 0.7 and ecosystem.stone_density > 0.7:
		for group: String in catalog_counts:
			result.PASS = result.PASS and result.get(group, 0) > 0
		var lods_active: bool = active_lods[0] > 0 and active_lods[1] > 0 and active_lods[2] > 0
		result.PASS = result.PASS and ecosystem.stats.partial_cover > 0 and lods_active
		if ecosystem.seed == 8261 and is_equal_approx(ecosystem.plant_density, 1.0) and is_equal_approx(ecosystem.stone_density, 1.0):
			result.PASS = result.PASS and ecosystem.stats.variants == 77
	if ecosystem.plant_density == 0.0:
		result.PASS = result.PASS and not result.has("festuca") and not result.has("partial_cover")
	print("[erzurum_verify] ", JSON.stringify(result))
	quit(0 if result.PASS else 1)
