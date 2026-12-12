extends SceneTree
## Captures drone close-look frames in the real survey world (terrain, vegetation scatter and the
## Erzurum ecosystem: flowers, herbs, stones that Dataset Studio's world does not contain).
##   godot --path . --rendering-driver metal --audio-driver Dummy -s tools/capture_survey_frames.gd -- \
##       <out_dir> --count=600 --seed=1907 [--zones=6]
## Writes <out>/<seed>_<n>.jpg (640x640, survey camera: FOV 58, looking down 72-90 deg from
## 0.55-1.35 m) and a .json with every registry mushroom projected into the frame:
##   {"camera": [...], "mushrooms": [{"uv": [x, y], "class": "mushroom"|"other_mushroom",
##    "species": "casir_mantari"|<species_id>, "radius_px": r, "distance": d}]}
## tools/mine_survey_crops.py runs the detector on these frames and turns its boxes into
## classifier crops (true species, or "background" for false positives).

const FRAME := Vector2i(640, 640)
const MARKER_LAYER := 4     # MushroomSurvey.MARKER_LAYER
const AIRFRAME_LAYER := 8   # SurveyDrone.AIRFRAME_LAYER

var out_dir := ""
var count := 600
var world_seed := 1907


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--count="):
			count = int(arg.get_slice("=", 1))
		elif arg.begins_with("--seed="):
			world_seed = int(arg.get_slice("=", 1))
		elif not arg.begins_with("--"):
			out_dir = arg
	if out_dir.is_empty():
		push_error("usage: -- <out_dir> [--count=N] [--seed=N]")
		quit(2)
		return
	_run.call_deferred()


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(out_dir)
	change_scene_to_file("res://scenes/Main.tscn")
	await process_frame
	await process_frame
	var main := current_scene
	while not main.ready_done:
		await process_frame
	# Main starts the aerial survey on its own when it is the current scene: no drone, no markers here
	if main.survey and main.survey.is_active():
		main.survey.cancel()
	main.drone.visible = false
	if main.scatter.mushrooms_highlighted:
		main.scatter.set_mushrooms_highlighted(false)
	var reg: AnnotationRegistry = main.registry
	var terrain: Terrain = main.terrain
	var view := SubViewport.new()
	view.size = FRAME
	view.world_3d = main.get_world_3d()
	view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	view.msaa_3d = Viewport.MSAA_DISABLED
	view.positional_shadow_atlas_size = 0
	root.add_child(view)
	var camera := Camera3D.new()
	camera.fov = 58.0
	camera.near = 0.06
	camera.far = 280.0
	camera.cull_mask = ((1 << 20) - 1) & ~(MARKER_LAYER | AIRFRAME_LAYER)
	view.add_child(camera)
	camera.make_current()

	var targets := reg.entries.filter(func(e): return e["class"] in ["mushroom", "other_mushroom"])
	var rng := RandomNumberGenerator.new()
	rng.seed = world_seed * 7919 + 17
	var lo: Vector2 = terrain.data.origin + Vector2.ONE * 30.0
	var hi: Vector2 = terrain.data.origin + Vector2(terrain.data.width, terrain.data.depth) * terrain.data.spacing - Vector2.ONE * 30.0
	var saved := 0
	while saved < count:
		# 55 % of frames over a mushroom, 45 % anywhere (flowers, stones, dung: hard negatives)
		var at := Vector2.ZERO
		if rng.randf() < 0.55 and not targets.is_empty():
			var e: Dictionary = targets[rng.randi_range(0, targets.size() - 1)]
			at = Vector2(e.position[0], e.position[2]) + Vector2.from_angle(rng.randf_range(-PI, PI)) * rng.randf_range(0.0, 0.5)
		else:
			at = Vector2(rng.randf_range(lo.x, hi.x), rng.randf_range(lo.y, hi.y))
		if terrain.data.in_water(at.x, at.y, 0.3):
			continue
		var ground := terrain.raycast_height(at.x, at.y)
		# skip spots under tree crowns: the survey flies above them, never inside
		var space := main.get_world_3d().direct_space_state
		var up := PhysicsRayQueryParameters3D.create(Vector3(at.x, ground + 0.2, at.y), Vector3(at.x, ground + 6.0, at.y))
		if not space.intersect_ray(up).is_empty():
			continue
		var height := rng.randf_range(0.55, 1.35)
		var pitch := deg_to_rad(rng.randf_range(72.0, 90.0))
		var yaw := rng.randf_range(-PI, PI)
		# look point is `at`; back the camera off along its heading for oblique views
		var back := height / tan(pitch)
		var eye := Vector3(at.x, ground + height, at.y) + Vector3(sin(yaw), 0, cos(yaw)) * back
		camera.global_position = eye
		camera.global_basis = Basis.from_euler(Vector3(-pitch, yaw, 0.0))
		main.cam.global_position = eye + Vector3.UP * 0.3
		main.ecosystem.refresh(eye)
		for i in 3:
			view.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
		var image := view.get_texture().get_image()
		var items := []
		for e: Dictionary in reg.in_radius("mushroom", eye, 4.0) + reg.in_radius("other_mushroom", eye, 4.0):
			var p := Vector3(e.position[0], e.position[1], e.position[2])
			var cap_cm := float(e.get("cap_diameter_cm", e.get("cap_diameter_cm_approx", 5.0)))
			var centre := p + Vector3.UP * cap_cm * 0.004
			if camera.is_position_behind(centre):
				continue
			var uv := camera.unproject_position(centre)
			if uv.x < 0 or uv.y < 0 or uv.x >= FRAME.x or uv.y >= FRAME.y:
				continue
			var edge := camera.unproject_position(centre + camera.global_basis.x * cap_cm * 0.005)
			items.append({"uv": [uv.x, uv.y], "radius_px": uv.distance_to(edge), "class": e["class"],
				"species": "casir_mantari" if e["class"] == "mushroom" else e.get("species_id", ""),
				"distance": eye.distance_to(centre)})
		var stem := "%d_%05d" % [world_seed, saved]
		image.save_jpg(out_dir.path_join(stem + ".jpg"), 0.92)
		var meta := {"camera": [eye.x, eye.y, eye.z], "pitch_deg": rad_to_deg(pitch), "height": height,
			"seed": world_seed, "mushrooms": items}
		var f := FileAccess.open(out_dir.path_join(stem + ".json"), FileAccess.WRITE)
		f.store_string(JSON.stringify(meta))
		f.close()
		saved += 1
		if saved % 50 == 0:
			print("[capture] %d/%d" % [saved, count])
	print("[capture] finished %d" % saved)
	quit(0)
