extends SceneTree
## Headless acceptance checks for Phase 1:
##   godot --headless --path . -s tests/verify_phase1.gd
## Verifies terrain data, physics raycast vs heightmap, camera ground clamp,
## scatter classes/counts, annotation registry and mushroom size range. Writes docs/verify_results.json.

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var res := {}
	var ok := true
	var main: Node3D = (load("res://scenes/Main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var scatter: VegetationScatter = main.get_node("Vegetation")
	if not scatter.stats.has("generation_ms"):
		await scatter.scatter_done
	for i in 5:
		await physics_frame
	var terrain: Terrain = main.get_node("Terrain")
	var d := terrain.data
	res["terrain"] = {"width": d.width, "depth": d.depth, "h_min": d.meta.h_min, "h_max": d.meta.h_max, "slope_max_deg": d.meta.slope_max_deg}
	# raycast vs heightmap
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var max_err := 0.0
	var hits := 0
	var space := main.get_world_3d().direct_space_state
	for k in 200:
		var x := rng.randf_range(-249.0, 249.0)
		var z := rng.randf_range(-249.0, 249.0)
		var q := PhysicsRayQueryParameters3D.create(Vector3(x, 500, z), Vector3(x, -500, z), 1)
		var hit := space.intersect_ray(q)
		if hit:
			hits += 1
			max_err = maxf(max_err, absf(hit.position.y - d.get_height(x, z)))
	res["raycast"] = {"samples": 200, "hits": hits, "max_abs_error_m": snappedf(max_err, 0.0001)}
	ok = ok and hits == 200 and max_err < 0.05
	# camera clamp
	var cam: FreeCamera = main.get_node("FreeCamera")
	cam.global_position = Vector3(10, -50, 10)
	cam._clamp_above_ground()
	var clear := cam.global_position.y - d.get_height(10, 10)
	res["camera_clamp_clearance_m"] = snappedf(clear, 0.001)
	ok = ok and clear >= cam.min_clearance - 0.001
	for p in ["ground", "oblique", "topdown", "vista"]:
		cam.apply_preset(p)
		var above := cam.global_position.y - d.get_height(cam.global_position.x, cam.global_position.z)
		res["preset_" + p + "_above_ground_m"] = snappedf(above, 0.01)
		ok = ok and above > 0.1
	# scatter & registry
	var reg: AnnotationRegistry = main.get_node("AnnotationRegistry")
	var variants := {}
	var cap_min := INF
	var cap_max := 0.0
	for e in reg.entries:
		var key: String = e["class"] + ":" + e.variant
		variants[key] = variants.get(key, 0) + 1
		if e["class"] == "mushroom":
			cap_min = minf(cap_min, e.cap_diameter_cm_approx)
			cap_max = maxf(cap_max, e.cap_diameter_cm_approx)
	res["registry_counts"] = variants
	res["mushroom_cap_cm_range"] = [cap_min, cap_max]
	res["scatter_stats"] = scatter.stats
	var mush_variants := variants.keys().filter(func(k): return k.begins_with("mushroom:")).size()
	var plant_variants := variants.keys().filter(func(k): return k.begins_with("plant:")).size()
	ok = ok and mush_variants >= 5 and plant_variants >= 5 and cap_min >= 3.0 and cap_max <= 20.0
	# no physics bodies on vegetation
	res["physics_bodies_under_vegetation"] = scatter.find_children("*", "PhysicsBody3D", true, false).size()
	ok = ok and res["physics_bodies_under_vegetation"] == 0
	# terrain features: stream carved below its banks, water level monotonic, nothing planted in water
	var feats := d.features
	if feats:
		var mono := true
		for k in range(1, feats.line_ws.size()):
			if feats.line_ws[k] > feats.line_ws[k - 1] + 1e-4:
				mono = false
		var planted_in_water := 0
		for e in reg.entries:
			if d.in_water(e.position[0], e.position[2], 0.0):
				planted_in_water += 1
		var mid := feats.line[feats.line.size() / 2]
		var bed := d.get_height(mid.x, mid.y)
		var ws: float = feats.line_ws[feats.line.size() / 2]
		var rock_cells := 0
		for k in range(0, d.feature.size(), 4):
			if d.feature[k] > 128:
				rock_cells += 1
		res["features"] = {"stream_length_m": snappedf(feats.length, 0.1), "water_level_monotonic": mono,
			"mid_bed_below_water_m": snappedf(ws - bed, 0.01), "registry_items_in_water": planted_in_water,
			"rock_outcrop_cells": rock_cells, "rocky_boulders": scatter.stats.get("rocky_boulders", 0),
			"stream_stones": scatter.stats.get("stream_stones", 0)}
		ok = ok and mono and ws - bed > 0.15 and planted_in_water == 0 and rock_cells > 100
		# animal trail: dung present, mushrooms concentrated around dung vs the map-wide average
		var dung := reg.entries.filter(func(e): return e["class"] == "dung")
		var mush := reg.entries.filter(func(e): return e["class"] == "mushroom")
		var near_dung := mush.filter(func(e): return e.has("near_dung")).size()
		var ring_area := 0.0
		var in_ring := 0
		var mh := {}
		for m in mush:
			var key := Vector2i(floori(m.position[0]), floori(m.position[2]))
			if not mh.has(key):
				mh[key] = []
			mh[key].append(Vector2(m.position[0], m.position[2]))
		for e in dung:
			var c := Vector2(e.position[0], e.position[2])
			ring_area += PI * 1.2 * 1.2
			for dj in range(-2, 3):
				for di in range(-2, 3):
					for q in mh.get(Vector2i(floori(c.x) + di, floori(c.y) + dj), []):
						if q.distance_to(c) <= 1.2:
							in_ring += 1
		var map_density := mush.size() / (d.size_m().x * d.size_m().y)
		var ring_density := in_ring / maxf(ring_area, 1e-3)
		var trail_cells := 0
		for v in d.trail:
			if v > 128:
				trail_cells += 1
		res["trail"] = {"trails": feats.trails.size(), "trail_texels_bare": trail_cells, "dung": dung.size(),
			"mushrooms_from_dung": near_dung,
			"mushroom_density_near_dung_vs_map": snappedf(ring_density / maxf(map_density, 1e-9), 0.1)}
		ok = ok and dung.size() > 10 and near_dung > 10 and ring_density > map_density * 5.0 and trail_cells > 1000
		# trees: planned stands present, none in the water or on the trail tread, registry in sync
		var by_sp := {}
		var tree_bad := 0
		for t in d.trees:
			by_sp[t.sp] = by_sp.get(t.sp, 0) + 1
			if d.in_water(t.pos.x, t.pos.z, 0.3) or d.get_trail(t.pos.x, t.pos.z) > 0.15:
				tree_bad += 1
		var reg_trees := reg.entries.filter(func(e): return e["class"] == "tree").size()
		res["trees"] = {"by_species": by_sp, "in_water_or_on_trail": tree_bad, "registry": reg_trees}
		ok = ok and d.trees.size() > 500 and by_sp.size() >= 5 and tree_bad == 0 and reg_trees == d.trees.size()
	# determinism: same seed -> same first mushroom
	res["first_mushroom"] = reg.entries.filter(func(e): return e["class"] == "mushroom")[0].position
	res["PASS"] = ok
	var f := FileAccess.open("res://docs/verify_results.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(res, "  "))
	f.close()
	print("[verify] PASS=", ok)
	print(JSON.stringify(res))
	quit(0 if ok else 1)
