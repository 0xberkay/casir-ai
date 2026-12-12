extends SceneTree
## Minimap click -> drone teleport checks:
##   godot --headless --path . -s tests/verify_minimap_teleport.gd

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main: Node3D = (load("res://scenes/Main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	var scatter: VegetationScatter = main.get_node("Vegetation")
	if not scatter.stats.has("generation_ms"):
		await scatter.scatter_done
	for i in 5:
		await physics_frame
	var ok := true
	var drone: SurveyDrone = main.get_node("Drone")
	var terrain: Terrain = main.get_node("Terrain")
	var minimap: ZoneMap = main.get("minimap")
	if minimap == null:  # headless run without zones: main skips the minimap
		minimap = ZoneMap.new()
		root.add_child(minimap)
		minimap.setup(terrain.data)
		minimap.set_zones(scatter.zones)
	# pixel <-> world round-trip
	minimap.size = Vector2(272, 260)
	var world := Vector2(12.5, -34.25)
	var px := minimap.to_map(world)
	var back := minimap.from_map(px)
	ok = ok and back.distance_to(world) < 0.05
	# teleport: parked drone keeps ground clearance at the new spot
	ok = ok and drone.teleport_to(world)
	ok = ok and Vector2(drone.global_position.x, drone.global_position.z).distance_to(world) < 0.01
	var clearance := drone.global_position.y - terrain.data.get_height(world.x, world.y)
	ok = ok and clearance >= SurveyDrone.PARKED_CLEARANCE - 0.001 and clearance < 0.5
	# outside the terrain is rejected and does not move the drone
	var before := drone.global_position
	ok = ok and not drone.teleport_to(Vector2(99999.0, 99999.0))
	ok = ok and drone.global_position == before
	# simulated left click on the minimap emits world_clicked near its centre
	var clicked: Array = []
	minimap.world_clicked.connect(func(w: Vector2): clicked.append(w))
	var ev := InputEventMouseButton.new()
	ev.pressed = true
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.position = minimap.size * 0.5
	minimap._gui_input(ev)
	ok = ok and clicked.size() == 1 and (clicked[0] as Vector2).distance_to(minimap.view.get_center()) < 0.05
	print("[verify-minimap-teleport] PASS=", ok, " clicked=", clicked)
	quit(0 if ok else 1)
