extends SceneTree
## GPU integration test. Run after train_mushroom_yolo.py.
## Optional --survey-center=X,Z chooses an existing terrain sector for the test.

var seen := false
var saved_view := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var main := (load("res://scenes/Main.tscn") as PackedScene).instantiate()
	root.add_child(main)
	current_scene = main
	var home: Vector3 = main.drone.global_position
	if main.survey == null:
		var input := InputEventKey.new()
		input.keycode = KEY_F11
		input.pressed = true
		root.push_input(input)
	if main.survey == null or not main.survey.is_active():
		push_error("The survey did not start.")
		quit(1)
		return
	var actual := []
	for entry: Dictionary in main.registry.entries:
		if entry["class"] == "mushroom":
			actual.append(Vector2(entry.position[0], entry.position[2]))
	var evidence := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--survey-evidence="):
			evidence = arg.trim_prefix("--survey-evidence=")
	if not evidence.is_empty():
		main.survey.worker.result_available.connect(func(boxes: Array, _latency: float):
			if saved_view or boxes.is_empty():
				return
			for find: Dictionary in main.survey.finds:
				var p: Vector3 = find.position
				if find.confirmed and _nearest(actual, Vector2(p.x, p.z)) <= 0.35:
					saved_view = true
					_save_view(evidence)
					break)
	var timeout := create_timer(150.0)
	timeout.timeout.connect(func():
		if not seen:
			push_error("Autonomous survey timed out.")
			quit(1))
	main.survey.status_changed.connect(func(status: String):
		if "Tarama bitti" in status or "iniyor" in status:
			print("[survey status] ", status))
	var result: Array = await main.survey.completed
	seen = true
	var report: Dictionary = result[0]
	var report_path: String = result[1]
	var aligned := 0
	var nearest_distances := []
	for find: Dictionary in report.finds:
		if not find.confirmed:
			continue
		var at := Vector2(find.position[0], find.position[2])
		var nearest := _nearest(actual, at)
		nearest_distances.append(nearest)
		if nearest <= 0.35:
			aligned += 1
	var returned: bool = Vector2(home.x, home.z).distance_to(Vector2(main.drone.global_position.x, main.drone.global_position.z)) <= 0.16
	var parked: bool = main.drone.flight_state == SurveyDrone.FlightState.PARKED
	var covered: bool = report.visited_waypoints == report.waypoints
	var ok: bool = report.frames > 0 and aligned > 0 and returned and parked and covered and FileAccess.file_exists(report_path)
	print("[survey_verify] ", JSON.stringify({"pass": ok, "report": report_path, "frames": report.frames,
		"confirmed": report.confirmed, "matched_ground_truth": aligned, "distances_m": nearest_distances,
		"mean_inference_ms": report.mean_inference_ms, "returned": returned, "parked": parked,
		"covered": covered}))
	quit(0 if ok else 1)


func _nearest(positions: Array, at: Vector2) -> float:
	var nearest := INF
	for position: Vector2 in positions:
		nearest = minf(nearest, at.distance_to(position))
	return nearest


func _save_view(path: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(path)
