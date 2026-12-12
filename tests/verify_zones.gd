extends SceneTree
## Headless check of the seeded çaşır zones, the zone-by-zone survey plan and the map window.
## godot --headless --path . -s tests/verify_zones.gd

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  ok  " if ok else "  FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	var main := (load("res://scenes/Main.tscn") as PackedScene).instantiate()
	var scatter: VegetationScatter = main.get_node("Vegetation")
	scatter.zone_count = 4
	scatter.zone_radius = 9.0
	scatter.mushroom_rarity = 0.6
	var t0 := Time.get_ticks_msec()
	root.add_child(main)
	if not scatter.stats.has("generation_ms"):
		await scatter.scatter_done
	print("scene ready in %d ms" % (Time.get_ticks_msec() - t0))
	var data: TerrainData = main.terrain.data
	var zones := scatter.zones
	_check(zones.size() == 4, "4 zones planned (got %d)" % zones.size())
	for i in range(1, zones.size()):
		_check(zones[i - 1].center.y <= zones[i].center.y, "zones ordered north to south")
	print("zones: ", scatter.stats.get("zones"))
	for z in zones:
		_check(FieldZones.trees_near(data, z.center, float(z.radius) * float(z.stretch) * 1.15 + 1.0) == 0, "no trees inside %s" % z.name)
	var crowded := 0
	for test_seed in [568018, 1, 2, 3, 77, 4242]:
		for z in FieldZones.plan(data, test_seed, 6, 12.0):
			crowded += FieldZones.trees_near(data, z.center, float(z.radius) * float(z.stretch) * 1.15 + 1.0)
	_check(crowded == 0, "other seeds keep zones out of the forests (%d trees inside)" % crowded)

	var inside := 0
	var plants := 0
	var mushrooms := 0
	var mushrooms_inside := 0
	for e: Dictionary in main.registry.entries:
		var p := Vector2(e.position[0], e.position[2])
		var w: float = FieldZones.weight_at(zones, p).weight
		if e["class"] == "plant":
			plants += 1
			if w > 0.0:
				inside += 1
		elif e["class"] == "mushroom":
			mushrooms += 1
			if w > 0.0:
				mushrooms_inside += 1
	print("plants %d (%d in zones) · mushrooms %d (%d in zones)" % [plants, inside, mushrooms, mushrooms_inside])
	_check(plants > 100 and float(inside) / plants > 0.75, "most çaşır plants sit inside the zones")
	_check(mushrooms > 0 and mushrooms < plants * 0.4, "mushrooms are present but rarer than plants")

	# same seed -> same layout, other seed -> other layout
	var again := FieldZones.plan(data, scatter.seed, 4, 9.0)
	_check(again.size() == zones.size() and again[0].center.is_equal_approx(zones[0].center), "zone layout is deterministic")
	var other := FieldZones.plan(data, scatter.seed + 1, 4, 9.0)
	_check(not other[0].center.is_equal_approx(zones[0].center), "another seed moves the zones")

	var Survey := load("res://scripts/autonomy/mushroom_survey.gd")
	var home := Vector2(main.drone.global_position.x, main.drone.global_position.z)
	var legs: Array[Dictionary] = Survey.plan_legs(home, home, zones, data)
	var scan := 0
	var length := 0.0
	var prev := home
	var order := []
	for l: Dictionary in legs:
		length += prev.distance_to(l.at)
		prev = l.at
		if l.kind == "scan":
			scan += 1
		if l.kind == "overview":
			order.append(l.zone)
	print("legs %d · scan legs %d · path %.0f m" % [legs.size(), scan, length])
	_check(order == range(zones.size()), "every zone gets an overview, in order")
	_check(legs.back().kind == "home", "the plan ends at home")
	var legacy: Array[Dictionary] = Survey.plan_legs(home, home, [] as Array[Dictionary], data)
	_check(legacy.size() > 10 and legacy.back().kind == "home", "legacy grid plan still works")

	var t1 := Time.get_ticks_msec()
	var setup := WorldSetup.new()
	root.add_child(setup)
	setup.setup(data)
	print("map window built in %d ms" % (Time.get_ticks_msec() - t1))
	_check(setup.map.zones.size() > 0, "map window previews zones")
	setup.queue_free()
	print("FAILURES: %d" % failures)
	quit(1 if failures else 0)
