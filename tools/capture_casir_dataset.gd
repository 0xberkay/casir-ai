extends SceneTree
## Export RGB nadir frames and binary masks of visible çaşır crowns for MLX training.

const Spotter := preload("res://scripts/autonomy/casir_spotter.gd")
const Main := preload("res://scenes/Main.tscn")
const LIVE_VARIANTS := ["casir_young_rosette", "casir_flowering", "casir_fruiting"]
const SEEDS := [1907, 4242, 568018, 6211, 7597, 8831, 9151, 10243, 13681, 23911, 39419, 62731]

var destination := "res://datasets/casir-aerial"
var frames := 0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--output="):
			destination = arg.get_slice("=", 1)
	_run.call_deferred()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Dataset export needs a GPU renderer.")
		quit(1)
		return
	for i in SEEDS.size():
		var split := "train" if i < 8 else ("val" if i < 10 else "test")
		if not await _capture_seed(SEEDS[i], split):
			quit(1)
			return
	print("[casir dataset] %d frames in %s" % [frames, ProjectSettings.globalize_path(destination)])
	quit(0)


func _capture_seed(seed_value: int, split: String) -> bool:
	var main := Main.instantiate()
	var scatter: VegetationScatter = main.get_node("Vegetation")
	scatter.seed = seed_value
	scatter.zone_count = 4
	scatter.zone_radius = 9.0
	root.add_child(main)
	while not main.ready_done:
		await process_frame
	var viewport := SubViewport.new()
	viewport.size = Vector2i(Spotter.FRAME, Spotter.FRAME)
	viewport.world_3d = main.get_world_3d()
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = Spotter.FOV
	camera.far = 280.0
	camera.cull_mask = ((1 << 20) - 1) & ~SurveyDrone.AIRFRAME_LAYER
	viewport.add_child(camera)
	camera.make_current()
	var views: Array[Vector3] = []
	for zone: Dictionary in scatter.zones:
		var center: Vector2 = zone.center
		views.append(Vector3(center.x, 25.0, center.y))
		var shift := Vector2.from_angle(float(zone.angle)) * 10.0
		views.append(Vector3(center.x + shift.x, 21.0, center.y + shift.y))
		views.append(Vector3(center.x - shift.y, 29.0, center.y + shift.x))
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for i in 4:
		var at: Vector2 = main.terrain.data.origin + main.terrain.data.size_m() * Vector2(
			rng.randf_range(0.18, 0.82), rng.randf_range(0.18, 0.82))
		views.append(Vector3(at.x, 25.0, at.y))
	var directory := ProjectSettings.globalize_path(destination.path_join(split))
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return false
	for i in views.size():
		var at := views[i]
		at.y += main.terrain.data.get_height(at.x, at.z)
		camera.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), at)
		main.cam.global_transform = camera.global_transform
		main.ecosystem.refresh(at)
		await process_frame
		viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		await RenderingServer.frame_post_draw
		var rgb := viewport.get_texture().get_image()
		var mask := _rasterize(camera, main.registry.entries)
		var stem := directory.path_join("%d_%02d" % [seed_value, i])
		if rgb.save_jpg(stem + ".jpg", 0.96) != OK or mask.save_png(stem + "_mask.png") != OK:
			push_error("Could not write dataset frame " + stem)
			return false
		frames += 1
	print("[casir dataset] %s seed %d, %d frames" % [split, seed_value, views.size()])
	viewport.queue_free()
	main.queue_free()
	await process_frame
	return true


func _rasterize(camera: Camera3D, entries: Array[Dictionary]) -> Image:
	const SIZE := 256
	var mask := Image.create_empty(SIZE, SIZE, false, Image.FORMAT_L8)
	for entry in entries:
		if entry["class"] != "plant" or entry.variant not in LIVE_VARIANTS:
			continue
		var position := Vector3(entry.position[0], entry.position[1] + 0.15, entry.position[2])
		if camera.is_position_behind(position):
			continue
		var center := Vector2i(camera.unproject_position(position) * (float(SIZE) / Spotter.FRAME))
		var edge := camera.unproject_position(position + Vector3.RIGHT * 0.28 * clampf(entry.basis_scale, 0.7, 1.5))
		var radius := maxi(1, roundi(absf(edge.x - camera.unproject_position(position).x) * SIZE / Spotter.FRAME))
		for y in range(maxi(0, center.y - radius), mini(SIZE, center.y + radius + 1)):
			for x in range(maxi(0, center.x - radius), mini(SIZE, center.x + radius + 1)):
				if Vector2i(x, y).distance_squared_to(center) <= radius * radius:
					mask.set_pixel(x, y, Color.WHITE)
	return mask
