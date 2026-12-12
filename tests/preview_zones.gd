extends SceneTree
## GPU walkthrough: map window -> generated zones -> start of the zone-by-zone survey.
## godot --path . --rendering-driver metal --audio-driver Dummy -s tests/preview_zones.gd -- [--fly=SECONDS] [--setup-seed=N]
## Prints every confirmed find as TP/FP against the annotation registry.
## Screenshots go to previews/zones_*.png.

var fly_seconds := 70.0
var setup_seed := -1


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fly="):
			fly_seconds = float(arg.get_slice("=", 1))
		elif arg.begins_with("--setup-seed="):
			setup_seed = int(arg.get_slice("=", 1))
	_run.call_deferred()


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := ProjectSettings.globalize_path("res://previews/zones_%s.png" % name)
	root.get_texture().get_image().save_png(path)
	print("shot -> ", path)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _run() -> void:
	change_scene_to_file("res://scenes/Main.tscn")
	await _frames(30)
	var main := current_scene
	var setup: WorldSetup = main.find_children("*", "WorldSetup", true, false)[0] if main.find_children("*", "WorldSetup", true, false).size() > 0 else null
	if setup == null:
		push_error("map window did not open")
		quit(1)
		return
	await _shot("1_setup")
	if setup_seed >= 0:
		setup.seed_box.value = setup_seed
	setup._confirm()
	while not main.ready_done:
		await process_frame
	await _frames(60)
	await _shot("2_first_zone")
	main._toggle_survey()
	var t0 := Time.get_ticks_msec()
	var took_overview := false
	while Time.get_ticks_msec() - t0 < fly_seconds * 1000.0 and main.survey.is_active():
		await process_frame
		if not took_overview and main.survey.l_kind() == "scan":
			took_overview = true
			await _shot("3_overview_done")
	print("[status] ", main.get_node("HUD/SurveyStatus").text)
	var truth := []
	for e: Dictionary in main.registry.entries:
		if e["class"] == "mushroom":
			truth.append(Vector2(e.position[0], e.position[2]))
	var hits := 0
	var confirmed := 0
	var near := {}
	for f: Dictionary in main.survey.finds:
		if not f.confirmed:
			continue
		confirmed += 1
		var p: Vector3 = f.position
		var best := INF
		var best_i := -1
		for i in truth.size():
			var d: float = truth[i].distance_to(Vector2(p.x, p.z))
			if d < best:
				best = d
				best_i = i
		if best <= 0.35:
			hits += 1
			near[best_i] = true
		var nearest_plant := INF
		var plant_kind := ""
		for e: Dictionary in main.registry.entries:
			if e["class"] == "plant":
				var d := Vector2(e.position[0], e.position[2]).distance_to(Vector2(p.x, p.z))
				if d < nearest_plant:
					nearest_plant = d
					plant_kind = e.variant
		print("[find] %s conf %.2f obs %d · mushroom %.2f m · plant %.2f m (%s)" % ["TP" if best <= 0.35 else "FP", f.confidence, f.observations, best, nearest_plant, plant_kind])
	print("[precision] %d/%d confirmed finds within 0.35 m of a mushroom · %d distinct mushrooms found" % [hits, confirmed, near.size()])
	await _shot("4_scanning")
	if main.survey.is_active():
		main.survey.cancel()
		while main.survey.is_active():
			await process_frame
	quit(0)
