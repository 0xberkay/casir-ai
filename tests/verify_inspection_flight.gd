extends SceneTree
## GPU end-to-end check of the close-range classification flight.
##   godot --path . --rendering-driver metal --audio-driver Dummy -s tests/verify_inspection_flight.gd \
##       -- --no-setup --survey-center=0,0 --seed=1907 --zones=0 [--fly=240]
## Picks a spot where çaşır and non-target mushrooms grow together, flies the 9 x 9 sweep there,
## lets the drone drop onto each candidate, then scores every reported find against the
## annotation registry (çaşır vs other_mushroom, and species). Screenshots: previews/inspect_*.png.

var fly_seconds := 300.0


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fly="):
			fly_seconds = float(arg.get_slice("=", 1))
	_run.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _shot(name: String, image: Image = null) -> void:
	if image == null:
		await RenderingServer.frame_post_draw
		image = root.get_texture().get_image()
	var path := ProjectSettings.globalize_path("res://previews/inspect_%s.png" % name)
	image.save_png(path)
	print("shot -> ", path)


func _run() -> void:
	change_scene_to_file("res://scenes/Main.tscn")
	await _frames(10)
	var main := current_scene
	while not main.ready_done:
		await process_frame
	var reg: AnnotationRegistry = main.registry
	var centre := _pick_centre(reg)
	print("[inspect] sweep centre ", centre)
	main.args["survey-center"] = "%f,%f" % [centre.x, centre.y]
	main._toggle_survey()
	var survey: Node = main.survey
	var t0 := Time.get_ticks_msec()
	var shots := 0
	var saved := {"frames": 0}  # lambdas capture locals by value; use a dictionary
	survey.frame_ready.connect(func(frame: Image):
		if survey.l_kind() == "inspect" and survey.hold > 0.5 and saved.frames < 3:
			saved.frames += 1
			_shot("drone_frame_%d" % saved.frames, frame))
	while Time.get_ticks_msec() - t0 < fly_seconds * 1000.0 and survey.is_active():
		await process_frame
		if survey.l_kind() == "inspect" and shots < 2 and survey.hold > 0.6:
			shots += 1
			await _shot("chase_%d" % shots)
	if survey.is_active():
		await _shot("overview")  # before the report screen opens (it stops redrawing the 3D view)
		survey.cancel()
		var stop_wait := Time.get_ticks_msec()
		while survey.is_active() and Time.get_ticks_msec() - stop_wait < 60000:
			await process_frame
	var report: Dictionary = main.last_report if not main.last_report.is_empty() else {}
	_score(survey, reg, report)
	quit(0)


## A sweep centre (9 x 9 grid, ~7 m) with both çaşır and non-target mushrooms nearby.
func _pick_centre(reg: AnnotationRegistry) -> Vector2:
	var best := Vector2.ZERO
	var best_score := -1
	for e: Dictionary in reg.entries:
		if e["class"] != "other_mushroom":
			continue
		var p := Vector3(e.position[0], e.position[1], e.position[2])
		var casir := reg.in_radius("mushroom", p, 3.0).size()
		var other := reg.in_radius("other_mushroom", p, 3.0).size()
		var score := mini(casir, 6) * 3 + mini(other, 6) * 4 if casir > 0 else -1
		if score > best_score:
			best_score = score
			best = Vector2(p.x, p.z)
	return best


func _score(survey: Node, reg: AnnotationRegistry, report: Dictionary) -> void:
	var truth := reg.entries.filter(func(e): return e["class"] in ["mushroom", "other_mushroom"])
	var tally := {"casir_ok": 0, "casir_wrong": 0, "other_ok": 0, "other_wrong": 0, "species_ok": 0,
		"species_checked": 0, "unmatched": 0, "close_looked": 0}
	for f: Dictionary in survey.finds:
		if not f.confirmed and not f.get("other", false):
			continue
		if f.close_looks > 0:
			tally.close_looked += 1
		var p: Vector3 = f.position
		var nearest: Dictionary = {}
		var best := 0.5
		for e: Dictionary in truth:
			var d := Vector2(e.position[0], e.position[2]).distance_to(Vector2(p.x, p.z))
			if d < best:
				best = d
				nearest = e
		if nearest.is_empty():
			tally.unmatched += 1
			print("  find %s %-20s truth -  (no mushroom within 0.5 m) close=%d" % [
				"ÇAŞIR" if f.confirmed else "diğer", f.species, f.close_looks])
			continue
		var is_casir: bool = nearest["class"] == "mushroom"
		if f.confirmed:
			tally["casir_ok" if is_casir else "casir_wrong"] += 1
		else:
			tally["other_ok" if not is_casir else "other_wrong"] += 1
		if not f.species.is_empty() and not is_casir:
			tally.species_checked += 1
			if f.species == nearest.species_id:
				tally.species_ok += 1
		print("  find %s %-20s truth %-22s close=%d" % ["ÇAŞIR" if f.confirmed else "diğer",
			f.species, "çaşır" if is_casir else nearest.species_id, f.close_looks])
	tally["inspections"] = survey.inspections
	tally["report_other"] = report.get("other_mushrooms", -1)
	tally["report_confirmed"] = report.get("confirmed", -1)
	print("[inspect] ", JSON.stringify(tally))
