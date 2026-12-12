extends SceneTree
## GPU check of the non-target grassland mushrooms (OtherMushrooms, YOLO "other_mushroom").
## godot --path . --rendering-driver metal --audio-driver Dummy -s tests/preview_other_mushrooms.gd
##  1. imports every GLB, checks its glTF extras (species_id, class_id, model_variant ...)
##  2. runs the real VegetationScatter on the terrain, checks per-instance metadata
##     (species_id, instance_id, class_id, model_variant) and that the çaşır layout is unchanged
##  3. renders a studio lineup and in-field close-ups -> previews/other_mushrooms_godot_*.png

const ENVIRONMENT := preload("res://scenes/Environment.tscn")
const REQUIRED := ["species_id", "instance_id", "class_id", "model_variant", "yolo_class_id"]

var failures := 0
var camera := Camera3D.new()


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		push_error("FAIL: " + what)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _shot(name: String) -> void:
	await _frames(20)
	await RenderingServer.frame_post_draw
	var path := ProjectSettings.globalize_path("res://previews/other_mushrooms_godot_%s.png" % name)
	root.get_texture().get_image().save_png(path)
	print("shot -> ", path)


func _look(from: Vector3, at: Vector3, fov := 40.0) -> void:
	camera.position = from
	camera.look_at(at)
	camera.fov = fov


func _run() -> void:
	DisplayServer.window_set_size(Vector2i(1600, 900))
	var env := ENVIRONMENT.instantiate()
	root.add_child(env)
	camera.near = 0.01
	camera.far = 600.0
	root.add_child(camera)
	camera.make_current()

	# ---- 1. assets + glTF extras
	var studio := Node3D.new()
	studio.position = Vector3(0, 260, 0)
	root.add_child(studio)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(3, 3)
	ground.mesh = plane
	var soil := StandardMaterial3D.new()
	soil.albedo_color = Color(0.24, 0.2, 0.15)
	soil.roughness = 0.95
	ground.material_override = soil
	ground.position = Vector3(0.45, 0, 0.3)
	studio.add_child(ground)
	var row := 0
	var widest := 0.0
	var rows: Array[Array] = []
	const ROW := 0.24
	for species: String in OtherMushrooms.SPECIES:
		var x := 0.0
		rows.append([])
		for variant: String in OtherMushrooms.SPECIES[species].variants:
			var scene := load(OtherMushrooms.model_path(species, variant)) as PackedScene
			_check(scene != null, "load %s %s" % [species, variant])
			if scene == null:
				continue
			var inst := scene.instantiate() as Node3D
			var mi := inst.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
			var extras: Dictionary = mi.get_meta("extras", {})
			_check(extras.get("species_id") == species and extras.get("model_variant") == variant
				and int(extras.get("class_id", -1)) == AnnotationRegistry.CLASS_IDS["other_mushroom"]
				and int(extras.get("yolo_class_id", -1)) == OtherMushrooms.YOLO_CLASS_ID,
				"glTF extras on %s_%s: %s" % [species, variant, extras])
			var size := mi.get_aabb().size
			inst.position = Vector3(x + size.x * 0.5, 0, row * ROW)
			inst.rotation.y = 0.6
			x += size.x + 0.015
			studio.add_child(inst)
			rows[row].append(inst)
		widest = maxf(widest, x)
		row += 1
	var mid := Vector3(widest * 0.5, 0.0, (row - 1) * ROW * 0.5)
	_look(studio.position + mid + Vector3(0.0, 0.62, 0.78), studio.position + mid + Vector3(0, 0, 0.04), 40.0)
	await _shot("lineup")
	for i in OtherMushrooms.SPECIES.size():
		for j in rows.size():
			for n: Node3D in rows[j]:
				n.visible = j == i
		var c := Vector3(widest * 0.5, 0.035, i * ROW)
		_look(studio.position + c + Vector3(0.0, 0.07, 0.36), studio.position + c, 50.0)
		await _shot("studio_%s" % OtherMushrooms.SPECIES.keys()[i])
	studio.queue_free()

	# ---- 2. procedural placement in the field
	var terrain := Terrain.new()
	terrain.name = "Terrain"
	root.add_child(terrain)
	var registry := AnnotationRegistry.new()
	registry.name = "AnnotationRegistry"
	root.add_child(registry)
	var baseline := await _scatter(0.0, registry)
	var casir_before := _casir_layout(registry)
	baseline.queue_free()
	await process_frame
	var scatter := await _scatter(0.0015, registry)
	_check(_casir_layout(registry) == casir_before, "çaşır mushrooms and plants keep their layout")
	var others := registry.entries.filter(func(e): return e["class"] == "other_mushroom")
	print("[other] placed: ", others.size(), " ", scatter.stats.get("other_mushroom_species"))
	_check(others.size() > 50, "enough other mushrooms placed (%d)" % others.size())
	var ids := {}
	var models := {}
	var habitat := {}
	for e: Dictionary in others:
		for k: String in REQUIRED:
			_check(e.has(k), "registry entry %d has %s" % [e.id, k])
		_check(not ids.has(e.instance_id), "unique instance_id " + str(e.get("instance_id")))
		ids[e.instance_id] = true
		models["%s_%s" % [e.species_id, e.model_variant]] = true
		var h: Dictionary = habitat.get(e.species_id, {"n": 0, "moisture": 0.0, "nitrogen": 0.0, "vegetation": 0.0})
		h.n += 1
		for k in ["moisture", "nitrogen", "vegetation"]:
			h[k] += float(e.habitat[k])
		habitat[e.species_id] = h
	for sp: String in habitat:
		var h: Dictionary = habitat[sp]
		print("[habitat] %-22s n=%4d moisture=%.2f nitrogen=%.2f vegetation=%.2f" % [sp, h.n,
			h.moisture / h.n, h.nitrogen / h.n, h.vegetation / h.n])
	_check(models.size() == OtherMushrooms.models().size(), "all %d models placed (%d)" % [OtherMushrooms.models().size(), models.size()])
	print("[other] sample entry: ", others[0] if not others.is_empty() else {})

	# ---- 3. field close-ups: one per species, at the densest small group
	for species: String in OtherMushrooms.SPECIES:
		var best: Dictionary = {}
		var best_n := -1
		for e: Dictionary in others:
			if e.species_id != species:
				continue
			var p := Vector3(e.position[0], e.position[1], e.position[2])
			var n := registry.in_radius("other_mushroom", p, 0.5).size()
			if n > best_n:
				best_n = n
				best = e
		if best.is_empty():
			continue
		var at := Vector3(best.position[0], best.position[1], best.position[2])
		var reach := 0.75 if species == "clitocybe_rivulosa" else 0.45
		_look(at + Vector3(reach * 0.7, reach * 0.55, reach * 0.7), at + Vector3.UP * 0.03, 45.0)
		await _shot("field_%s" % species)
	# a drone-like oblique view from 2.5 m over the largest ring
	var ring := others.filter(func(e): return e.species_id == "clitocybe_rivulosa")
	if not ring.is_empty():
		var e: Dictionary = ring[ring.size() / 2]
		var at := Vector3(e.position[0], e.position[1], e.position[2])
		_look(at + Vector3(1.2, 2.5, 1.2), at, 50.0)
		await _shot("drone_view")
	print("[result] ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


func _scatter(density: float, registry: AnnotationRegistry) -> VegetationScatter:
	var scatter := VegetationScatter.new()
	scatter.name = "Scatter%d" % int(density * 10000)
	scatter.terrain_path = ^"../Terrain"
	scatter.registry_path = ^"../AnnotationRegistry"
	scatter.other_mushroom_density = density
	scatter.auto_generate = false
	root.add_child(scatter)
	scatter.begin.call_deferred()  # begin() may finish synchronously; listen first
	await scatter.scatter_done
	return scatter


func _casir_layout(registry: AnnotationRegistry) -> int:
	var parts := []
	for e: Dictionary in registry.entries:
		if e["class"] in ["mushroom", "plant", "dung"]:
			parts.append([e["class"], e.variant, e.position])
	return hash(parts)
