extends SceneTree
## GPU check of the çaşır spotting from above. For every zone it renders the survey's straight-down
## overview, runs casir_spotter.gd and compares the targeted sweep with the full-zone sweep:
## share of zone mushrooms still inside the sweep, swept area and row length.
## godot --path . --rendering-driver metal --audio-driver Dummy -s tests/verify_casir_spotting.gd -- \
##   [--seeds=1907,4242] [--save=res://previews/overview]
## --save also writes each overview, its çaşır overlay and the ground-truth pixels (for re-tuning).

const Spotter := preload("res://scripts/autonomy/casir_spotter.gd")
const Survey := preload("res://scripts/autonomy/mushroom_survey.gd")

var seeds: Array[int] = [1907, 4242]
var save_dir := ""


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--seeds="):
			seeds.clear()
			for v in arg.get_slice("=", 1).split(","):
				seeds.append(int(v))
		elif arg.begins_with("--save="):
			save_dir = arg.get_slice("=", 1)
	_run.call_deferred()


func _row_length(rows: Array[Vector2]) -> float:
	var total := 0.0
	for i in range(1, rows.size()):
		total += rows[i - 1].distance_to(rows[i])
	return total


func _run() -> void:
	var totals := {"mushrooms": 0, "covered": 0, "full_m": 0.0, "targeted_m": 0.0, "full_m2": 0.0, "targeted_m2": 0.0}
	var report := []
	for seed_value in seeds:
		var main := (load("res://scenes/Main.tscn") as PackedScene).instantiate()
		var scatter: VegetationScatter = main.get_node("Vegetation")
		scatter.zone_count = 4
		scatter.zone_radius = 9.0
		scatter.seed = seed_value
		root.add_child(main)
		while not main.ready_done:
			await process_frame
		var view := SubViewport.new()
		view.size = Vector2i(Spotter.FRAME, Spotter.FRAME)
		view.world_3d = main.get_world_3d()
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(view)
		var camera := Camera3D.new()
		camera.far = 400.0
		camera.fov = Spotter.FOV
		view.add_child(camera)
		camera.make_current()
		var data: TerrainData = main.terrain.data
		for zone: Dictionary in scatter.zones:
			var pose := Spotter.overview_pose(zone, data)
			camera.global_transform = pose
			main.cam.global_position = pose.origin
			main.ecosystem.refresh(pose.origin)
			for i in 20:
				await process_frame
			await RenderingServer.frame_post_draw
			var image := view.get_texture().get_image()
			var overlay := image.duplicate() as Image
			var t0 := Time.get_ticks_usec()
			var found := Spotter.detect(image, pose.origin, zone, data, overlay)
			var spot_ms := (Time.get_ticks_usec() - t0) / 1000.0
			var mushrooms := 0
			var covered := 0
			var truth := []
			for e: Dictionary in main.registry.entries:
				if e["class"] != "plant" and e["class"] != "mushroom":
					continue
				var p := Vector3(e.position[0], e.position[1], e.position[2])
				if save_dir and not camera.is_position_behind(p):
					var px := camera.unproject_position(p)
					truth.append({"class": e["class"], "variant": e.variant, "px": [px.x, px.y], "xz": [p.x, p.z]})
				if e["class"] == "mushroom" and FieldZones.distance(zone, Vector2(p.x, p.z)) <= Spotter.REGION:
					mushrooms += 1
					if found.fallback or found.mask.has(Spotter.cell_of(Vector2(p.x, p.z))):
						covered += 1
			var full := Survey.zone_rows(zone, data)
			var targeted := full if found.fallback else Survey.zone_rows(zone, data, found.mask)
			var entry := {"seed": seed_value, "zone": zone.name, "stands": found.stands, "fallback": found.fallback,
				"mushrooms": mushrooms, "covered": covered, "spot_ms": snappedf(spot_ms, 0.1),
				"area_m2": [found.area_m2, found.zone_area_m2],
				"rows_m": [snappedf(_row_length(targeted), 0.1), snappedf(_row_length(full), 0.1)]}
			report.append(entry)
			print(entry)
			totals.mushrooms += mushrooms
			totals.covered += covered
			totals.full_m += _row_length(full)
			totals.targeted_m += _row_length(targeted)
			totals.full_m2 += found.zone_area_m2
			totals.targeted_m2 += found.area_m2
			if save_dir:
				DirAccess.make_dir_recursive_absolute(save_dir)
				var name := "s%d_zone_%d" % [seed_value, zone.index + 1]
				image.save_png(ProjectSettings.globalize_path(save_dir.path_join(name + ".png")))
				overlay.save_png(ProjectSettings.globalize_path(save_dir.path_join(name + "_casir.png")))
				var f := FileAccess.open(save_dir.path_join(name + ".json"), FileAccess.WRITE)
				f.store_string(JSON.stringify({"center": [zone.center.x, zone.center.y], "radius": zone.radius,
					"stretch": zone.stretch, "angle": zone.angle, "pose": [pose.origin.x, pose.origin.y, pose.origin.z],
					"altitude": pose.origin.y - data.get_height(pose.origin.x, pose.origin.z), "truth": truth}))
		view.queue_free()
		main.queue_free()
		await process_frame
		await process_frame
	var coverage := float(totals.covered) / maxi(totals.mushrooms, 1)
	var length_ratio: float = totals.targeted_m / maxf(totals.full_m, 1.0)
	var area_ratio: float = totals.targeted_m2 / maxf(totals.full_m2, 1.0)
	var passed := coverage >= 0.95 and length_ratio < 0.8
	print("[spotting] mushrooms covered %d/%d (%.0f%%) · sweep rows %.0f%% of full · area %.0f%% · PASS=%s" % [
		totals.covered, totals.mushrooms, coverage * 100.0, length_ratio * 100.0, area_ratio * 100.0, passed])
	var out := FileAccess.open("res://docs/casir_spotting.json", FileAccess.WRITE)
	out.store_string(JSON.stringify({"zones": report, "mushroom_coverage": coverage, "row_length_ratio": length_ratio,
		"area_ratio": area_ratio, "PASS": passed}, "  "))
	quit(0 if passed else 1)
