extends SceneTree
## GPU walkthrough of the final report: short survey -> FİNAL button -> report -> inspect a find.
## godot --path . --rendering-driver metal --audio-driver Dummy -s tests/preview_report.gd -- [--fly=SECONDS] [--setup-seed=N]
## Screenshots go to previews/report_*.png. Fails if the button, the report or the saved verdict is missing.

var fly_seconds := 120.0
var setup_seed := 568018


func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fly="):
			fly_seconds = float(arg.get_slice("=", 1))
		elif arg.begins_with("--setup-seed="):
			setup_seed = int(arg.get_slice("=", 1))
	_run.call_deferred()


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var path := ProjectSettings.globalize_path("res://previews/report_%s.png" % name)
	root.get_texture().get_image().save_png(path)
	print("shot -> ", path)


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _fail(message: String) -> void:
	push_error(message)
	quit(1)


func _run() -> void:
	change_scene_to_file("res://scenes/Main.tscn")
	var main: Node
	var setups: Array[Node] = []
	for i in 600:
		await process_frame
		main = current_scene
		if main:
			setups = main.find_children("*", "WorldSetup", true, false)
		if not setups.is_empty():
			break
	if setups.is_empty():
		return _fail("map window did not open")
	var setup: WorldSetup = setups[0]
	setup.seed_box.value = setup_seed
	setup._confirm()
	while not main.ready_done:
		await process_frame
	await _frames(30)
	if main.survey == null or not main.survey.is_active():
		main._toggle_survey()
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < fly_seconds * 1000.0 and main.survey.is_active():
		await process_frame
	if main.survey.is_active():
		main.survey.cancel()
	while main.survey.is_active():
		await process_frame
	await _frames(20)
	if not main.final_button.visible:
		return _fail("FİNAL button not shown after the survey")
	print("[final] ", main.final_button.text)
	await _shot("1_final_button")
	main.final_button.pressed.emit()
	await _frames(10)
	var screens := main.find_children("*", "SurveyReport", true, false)
	if screens.is_empty():
		return _fail("report screen did not open")
	var screen: SurveyReport = screens[0]
	print("[report] %d confirmed finds" % screen.finds.size())
	await _shot("2_report")
	if not screen.finds.is_empty():
		screen.inspect(0)
		await _frames(20)
		await _shot("3_inspect")
		screen._set_verdict("mantar")
		var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(screen.path))
		if not saved.has("user_review") or saved.user_review.mantar != 1:
			return _fail("verdict not saved to " + screen.path)
		print("[review] saved ", saved.user_review)
		screen.show_report()
		await _frames(5)
		await _shot("4_report_reviewed")
	screen._close()
	await _frames(5)
	if main.report_layer != null or not main.final_button.visible:
		return _fail("report did not close cleanly")
	print("[ok] final report walkthrough passed")
	quit(0)
