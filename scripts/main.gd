extends Node3D
## ÇAŞIR-AI Phase 1 desktop simulation entry point.
## Hotkeys: F1 help, F3 shadow distance, F4 grass shadows, F5 sound, F8 save annotations JSON,
##          F6 drone camera, F7 mushroom colors, F9 ML capture (SubViewport), F10 Dataset Studio, F11 automatic survey, G final report (after a survey), F12 screenshot.
## Command line (after `--`):
##   --capture      render preset screenshots into previews/ then quit
##   --benchmark    measure FPS / frame time per preset into docs/perf_results.json then quit
##   --seed=N       çaşır/mushroom scatter seed (also the zone layout)
##   --zones=N      çaşır grows in N seeded zones (0 = original map-wide layout)
##   --zone-radius=M, --rarity=Çok nadir|Nadir|Orta|Bol
##   --no-setup     skip the start-up map window (automation flags skip it too)
##   --full-sweep   sweep whole zones instead of only the çaşır stands seen from above
##   --eco-seed=N   Erzurum ecosystem seed
##   --eco-density=0..2, --eco-stones=0..2, --eco-distance=0.45..1.6
##   --eco-capture  capture six field views and species close-ups
##   --eco-benchmark  measure the six field views
##   --eco-view=NAME  limit the ecosystem capture to one view
##   --auto-survey    start the YOLO drone survey when the scene is ready
##   --aerial-survey  start at 25 m and derive the search route from overhead images
##   --survey-center=X,Z  center the survey on a specific terrain location

const MushroomSurvey := preload("res://scripts/autonomy/mushroom_survey.gd")
const MobileBridge := preload("res://scripts/mobile/mobile_bridge.gd")
const AUTOMATION_ARGS := ["capture", "benchmark", "eco-capture", "eco-benchmark", "auto-survey", "aerial-survey", "no-setup", "seed", "zones"]
const DATASET_STUDIO := preload("res://scenes/DatasetStudio.tscn")
const CAMERA_SWITCH_SOUND := preload("res://assets/audio/camera_switch.wav")
const HIGHLIGHT_TOGGLE_SOUND := preload("res://assets/audio/highlight_toggle.wav")
const MUSHROOM_FOUND_SOUND := preload("res://assets/audio/mushroom_found.wav")
const OTHER_MUSHROOM_SOUND := preload("res://assets/audio/other_mushroom.wav")

@onready var terrain: Terrain = $Terrain
@onready var scatter: VegetationScatter = $Vegetation
@onready var ecosystem: ErzurumEcosystem = $ErzurumEcosystem
@onready var cam: FreeCamera = $FreeCamera
@onready var drone: SurveyDrone = $Drone
@onready var registry: AnnotationRegistry = $AnnotationRegistry
@onready var ml_rig: MLCaptureRig = $MLCaptureRig
@onready var sun: DirectionalLight3D = $Environment/Sun
@onready var hud: Label = $HUD/Info
@onready var help: Label = $HUD/Help
@onready var drone_status: Label = $HUD/DroneStatus
@onready var interface_sound: AudioStreamPlayer = $InterfaceSound
var mushroom_sound: AudioStreamPlayer
var other_mushroom_sound: AudioStreamPlayer
@onready var sfx_bus := AudioServer.get_bus_index(&"SFX")

var args := {}
var shadow_steps := [60.0, 120.0, 200.0, 350.0]
var shadow_idx := 2
var frame_times: PackedFloat32Array = []
var recording := false
var last_sample_usec := 0
var ready_done := false
var dataset_studio: Control
var simulation_process_mode: ProcessMode
var simulation_3d_disabled := false
var survey: MushroomSurvey
var mobile_bridge: Node
var restore_mushroom_highlight := false
var minimap: ZoneMap
var setup_layer: CanvasLayer
var final_button: Button
var report_layer: CanvasLayer
var last_report := {}
var last_report_path := ""
var last_report_zones: Array[Dictionary] = []


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=")
		args[kv[0]] = kv[1] if kv.size() > 1 else true
	sun.directional_shadow_max_distance = shadow_steps[shadow_idx]
	cam.apply_preset("ground")
	drone.rotation.y = cam.yaw + PI
	drone.park_at(cam.global_position + drone.global_basis.z * 2.7)
	if AudioServer.get_driver_name() != "Dummy":
		$Wind.play()
	mushroom_sound = _alert_player(MUSHROOM_FOUND_SOUND)
	other_mushroom_sound = _alert_player(OTHER_MUSHROOM_SOUND)
	help.visible = false
	await _configure_world()
	if not scatter.stats.has("generation_ms"):
		scatter.begin()
	if not scatter.stats.has("generation_ms"):
		await scatter.scatter_done
	ecosystem.seed = int(args.get("eco-seed", ecosystem.seed))
	ecosystem.plant_density = clampf(float(args.get("eco-density", ecosystem.plant_density)), 0.0, 2.0)
	ecosystem.stone_density = clampf(float(args.get("eco-stones", ecosystem.stone_density)), 0.0, 2.0)
	ecosystem.draw_distance = clampf(float(args.get("eco-distance", ecosystem.draw_distance)), 0.45, 1.6)
	ecosystem.build(terrain, scatter)
	ready_done = true
	_setup_mobile_bridge()
	_build_minimap()
	_build_final_button()
	if _uses_aerial_start():
		drone.spawn_airborne(MushroomSurvey.DISCOVERY_ALTITUDE)
	else:
		_frame_first_zone()
	$HUD/DatasetStudio.pressed.connect(_open_dataset_studio)
	$HUD/AutonomousSurvey.pressed.connect(_toggle_survey)
	if _uses_aerial_start() or args.has("auto-survey") or (WorldSettings.configured and WorldSettings.auto_survey and not scatter.zones.is_empty()):
		_toggle_survey()
	if args.has("eco-capture"):
		await _run_ecosystem_capture()
	elif args.has("eco-benchmark"):
		await _run_benchmark(true)
	elif args.has("capture"):
		await _run_capture()
	elif args.has("benchmark"):
		await _run_benchmark()


func _process(_delta: float) -> void:
	if recording:
		var current_usec := Time.get_ticks_usec()
		frame_times.append((current_usec - last_sample_usec) / 1000000.0)
		last_sample_usec = current_usec
	if Engine.get_process_frames() % 10 == 0:
		var sound_status := "kapalı" if AudioServer.is_bus_mute(sfx_bus) else "açık"
		drone_status.text = "%s   |   F2 motor   |   R kalkış/iniş   |   F5 ses %s" % [drone.flight_status(), sound_status]
		var p := get_viewport().get_camera_3d().global_position
		var view := "Serbest kamera · %.1f m/s" % cam.base_speed
		if not cam.is_current():
			var camera_name := "Takip kamerası" if drone.chase_camera.is_current() else "Dron kamerası"
			view = "%s · W/S ileri/geri · A/D dönüş · ← → ↑ ↓" % camera_name
		var mushroom_mode := "açık" if scatter.mushrooms_highlighted else "kapalı"
		hud.text = "FPS %d  |  %.1f ms  |  %.1f %.1f %.1f  |  yerden %.2f m  |  %s  |  draw calls %d  |  prims %.2fM  |  F6 kamera  |  F7 mantar %s  |  F1 yardım" % [
			Engine.get_frames_per_second(), 1000.0 / maxf(Engine.get_frames_per_second(), 1.0), p.x, p.y, p.z,
			p.y - terrain.data.get_height(p.x, p.z), view,
			Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME) / 1e6, mushroom_mode]


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_F1:
			help.visible = not help.visible
		KEY_F3:
			shadow_idx = (shadow_idx + 1) % shadow_steps.size()
			sun.directional_shadow_max_distance = shadow_steps[shadow_idx]
		KEY_F4:
			ecosystem.toggle_grass_shadows()
			for holder in scatter.get_children():
				if String(holder.name).begins_with("g_near_"):
					for mmi in holder.get_children():
						mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if mmi.cast_shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		KEY_F5:
			AudioServer.set_bus_mute(sfx_bus, not AudioServer.is_bus_mute(sfx_bus))
			get_viewport().set_input_as_handled()
		KEY_F6:
			if drone.onboard_camera.is_current():
				drone.activate_chase_camera()
			elif drone.chase_camera.is_current():
				cam.make_current()
			else:
				cam.release_mouse()
				drone.onboard_camera.make_current()
			interface_sound.stream = CAMERA_SWITCH_SOUND
			interface_sound.pitch_scale = 1.0
			interface_sound.play()
			get_viewport().set_input_as_handled()
		KEY_F7:
			if survey and survey.is_active():
				return
			scatter.set_mushrooms_highlighted(not scatter.mushrooms_highlighted)
			interface_sound.stream = HIGHLIGHT_TOGGLE_SOUND
			interface_sound.pitch_scale = 1.0 if scatter.mushrooms_highlighted else 0.82
			interface_sound.play()
			get_viewport().set_input_as_handled()
		KEY_F8:
			print("annotations -> ", registry.save_json())
		KEY_F9:
			ml_rig.align_to(get_viewport().get_camera_3d())
			print("ml capture -> ", await ml_rig.capture())
		KEY_F10:
			get_viewport().set_input_as_handled()
			_open_dataset_studio()
		KEY_F11:
			get_viewport().set_input_as_handled()
			_toggle_survey()
		KEY_G:
			get_viewport().set_input_as_handled()
			_open_report()
		KEY_M:
			if minimap:
				minimap.get_parent().visible = not minimap.get_parent().visible
		KEY_N:
			get_viewport().set_input_as_handled()
			_open_world_setup(true)
		KEY_F12:
			_screenshot("res://previews/godot_manual_%d.png" % Time.get_unix_time_from_system())


func _setup_mobile_bridge() -> void:
	if DisplayServer.get_name() == "headless" or args.has("no-mobile"):
		return
	mobile_bridge = MobileBridge.new()
	mobile_bridge.name = "MobileBridge"
	add_child(mobile_bridge)
	mobile_bridge.setup(terrain.data)
	if survey:
		mobile_bridge.attach_survey(survey)


func _toggle_survey() -> void:
	if not ready_done:
		return
	if survey == null:
		survey = MushroomSurvey.new()
		survey.name = "MushroomSurvey"
		add_child(survey)
		survey.setup(drone, $HUD/SurveyPreview)
		survey.status_changed.connect(_on_survey_status)
		survey.completed.connect(_on_survey_complete)
		survey.find_confirmed.connect(_on_mushroom_found)
		survey.other_found.connect(_on_other_mushroom_found)
		if mobile_bridge:
			mobile_bridge.attach_survey(survey)
		if minimap:
			minimap.survey = survey
	if survey.is_active():
		survey.cancel()
		return
	_close_report()
	var center := Vector2.INF
	if args.has("survey-center"):
		var parts := String(args["survey-center"]).split(",")
		if parts.size() != 2 or not parts[0].is_valid_float() or not parts[1].is_valid_float():
			_on_survey_status("Tarama merkezi X,Z biçiminde olmalı.")
			return
		center = Vector2(float(parts[0]), float(parts[1]))
	restore_mushroom_highlight = scatter.mushrooms_highlighted
	survey.targeted = (WorldSettings.targeted or not WorldSettings.configured) and not args.has("full-sweep")
	survey.start(center, scatter.zones, _uses_aerial_start())
	if survey.is_active():
		if minimap:
			minimap.set_zones(survey.zones)
		if restore_mushroom_highlight:
			scatter.set_mushrooms_highlighted(false)
		cam.release_mouse()
		drone.activate_chase_camera()
		$HUD/AutonomousSurvey.text = "Aramayı durdur  ·  F11"
		final_button.hide()


## Separate players (not InterfaceSound) so a find alert can never cut off or be
## cut off by a camera/highlight click; the SFX bus keeps F5 mute in charge.
func _alert_player(stream: AudioStream) -> AudioStreamPlayer:
	var player := AudioStreamPlayer.new()
	player.stream = stream
	player.volume_db = -8.0
	player.bus = &"SFX"
	add_child(player)
	return player


## The survey emits find_confirmed / other_found exactly once per find (on the
## unconfirmed -> confirmed transition), so each mushroom beeps a single time.
func _on_mushroom_found(_position: Vector3, _confidence: float, _zone: int, _observations: int) -> void:
	mushroom_sound.play()


func _on_other_mushroom_found(_position: Vector3, _species: String, _zone: int) -> void:
	other_mushroom_sound.play()


func _uses_aerial_start() -> bool:
	if DisplayServer.get_name() == "headless" or args.has("survey-center") or args.has("full-sweep"):
		return false
	for key in ["capture", "benchmark", "eco-capture", "eco-benchmark"]:
		if args.has(key):
			return false
	return args.has("auto-survey") or get_tree().current_scene == self


## Keep explicit simulation modes available alongside the normal aerial start.
func _configure_world() -> void:
	WorldSettings.load_saved()
	var automated := false
	for key in AUTOMATION_ARGS:
		automated = automated or args.has(key)
	var interactive := get_tree().current_scene == self and not automated and DisplayServer.get_name() != "headless"
	if interactive and not _uses_aerial_start() and not WorldSettings.configured:
		_open_world_setup(false)
		await setup_layer.tree_exited
	if (_uses_aerial_start() and not args.has("auto-survey")) or (WorldSettings.configured and not automated):
		scatter.seed = WorldSettings.seed
		scatter.zone_count = WorldSettings.zone_count
		scatter.zone_radius = WorldSettings.zone_radius
		scatter.mushroom_rarity = WorldSettings.rarity_factor()
		ecosystem.seed = hash([WorldSettings.seed, "ecosystem"]) % 1000000
		ecosystem.plant_density = WorldSettings.eco_density
	if args.has("seed"):
		scatter.seed = int(args["seed"])
	if args.has("zones"):
		scatter.zone_count = clampi(int(args["zones"]), 0, 10)
	if args.has("zone-radius"):
		scatter.zone_radius = clampf(float(args["zone-radius"]), 5.0, 24.0)
	if args.has("rarity"):
		scatter.mushroom_rarity = WorldSettings.RARITY.get(String(args["rarity"]), scatter.mushroom_rarity)


func _open_world_setup(can_cancel: bool) -> void:
	if setup_layer or (survey and survey.is_active()):
		return
	setup_layer = CanvasLayer.new()
	setup_layer.name = "WorldSetupLayer"
	setup_layer.layer = 30
	add_child(setup_layer)
	var window := WorldSetup.new()
	setup_layer.add_child(window)
	window.setup(terrain.data, can_cancel)
	cam.release_mouse()
	window.confirmed.connect(func():
		setup_layer.queue_free()
		setup_layer = null
		if ready_done:
			# a new layout needs fresh multimeshes, colliders and annotations: rebuild the scene
			get_tree().reload_current_scene.call_deferred())
	window.cancelled.connect(func():
		setup_layer.queue_free()
		setup_layer = null)


func _build_minimap() -> void:
	var aerial := _uses_aerial_start()
	if scatter.zones.is_empty() and not aerial:
		return
	var frame := PanelContainer.new()
	frame.name = "Minimap"
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.04, 0.78)
	style.border_color = Color(1, 1, 1, 0.12)
	style.set_border_width_all(1)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(8)
	style.shadow_color = Color(0, 0, 0, 0.35)
	style.shadow_size = 8
	frame.add_theme_stylebox_override("panel", style)
	frame.anchor_top = 1.0
	frame.anchor_bottom = 1.0
	frame.grow_vertical = Control.GROW_DIRECTION_BEGIN
	frame.offset_left = 12.0
	frame.offset_right = 288.0
	frame.offset_bottom = -44.0
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	frame.add_child(box)
	# header: title on the left, seed / mode on the right
	var header := HBoxContainer.new()
	box.add_child(header)
	var title := Label.new()
	title.text = "HARİTA"
	title.add_theme_font_size_override("font_size", 12)
	title.add_theme_color_override("font_color", Color("#9be05a"))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	var info := Label.new()
	info.text = "Havadan keşif" if aerial else "Tohum %d · %d bölge" % [scatter.seed, scatter.zones.size()]
	info.add_theme_font_size_override("font_size", 11)
	info.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	header.add_child(info)
	minimap = ZoneMap.new()
	minimap.custom_minimum_size = Vector2(260, 260)
	minimap.fit_to_zones = true
	minimap.drone = drone
	minimap.world_clicked.connect(_on_minimap_clicked)
	box.add_child(minimap)
	box.add_child(_minimap_legend())
	var hints := Label.new()
	hints.text = ("Tıkla: ışınlan  ·  M gizle  ·  N ayar" if aerial else "Tıkla: ışınlan  ·  M gizle  ·  N yeni harita")
	hints.add_theme_font_size_override("font_size", 10)
	hints.add_theme_color_override("font_color", Color(1, 1, 1, 0.45))
	hints.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(hints)
	$HUD.add_child(frame)
	minimap.setup(terrain.data)
	if not aerial:
		minimap.set_zones(scatter.zones)


## Colour key for the minimap: zone states, finds and the drone.
func _minimap_legend() -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 8)
	flow.add_theme_constant_override("v_separation", 2)
	for item: Array in [["Plan", ZoneMap.STATE_COLORS["plan"]], ["Aktif", ZoneMap.STATE_COLORS["taranıyor"]],
			["Tamam", ZoneMap.STATE_COLORS["tamam"]], ["Mantar", Color("#f6ff5c")], ["Dron", Color("#ff4f9a")]]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var dot := ColorRect.new()
		dot.color = item[1]
		dot.custom_minimum_size = Vector2(7, 7)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(dot)
		var name_label := Label.new()
		name_label.text = item[0]
		name_label.add_theme_font_size_override("font_size", 10)
		name_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.75))
		row.add_child(name_label)
		flow.add_child(row)
	return flow


## Minimap click: teleport the drone to the clicked world spot instantly.
## An active survey is cancelled first (it lands at the new spot instead).
func _on_minimap_clicked(world: Vector2) -> void:
	if survey and survey.is_active():
		survey.cancel()
		$HUD/AutonomousSurvey.text = "Otonom mantar ara  ·  F11"
	if drone.teleport_to(world):
		$HUD/SurveyStatus.text = "Dron ışınlandı → (%.1f, %.1f)" % [world.x, world.y]


## Start the free camera on the edge of the first (northernmost) zone with the drone beside it.
func _frame_first_zone() -> void:
	if scatter.zones.is_empty() or args.has("capture") or args.has("eco-capture") or args.has("benchmark") or args.has("eco-benchmark"):
		return
	var zone: Dictionary = scatter.zones[0]
	var c: Vector2 = zone.center
	var back := Vector2(0, 1) * (float(zone.radius) * float(zone.stretch) + 6.0)
	var from := c + back
	cam.global_position = Vector3(from.x, terrain.data.get_height(from.x, from.y) + 4.5, from.y)
	cam.look_at(Vector3(c.x, terrain.data.get_height(c.x, c.y), c.y))
	cam.yaw = cam.rotation.y
	cam.pitch = cam.rotation.x
	drone.rotation.y = cam.rotation.y + PI
	var park := from + Vector2(1.8, -1.5)
	drone.park_at(Vector3(park.x, 0.0, park.y))
	if minimap:
		minimap.set_zones(scatter.zones)


func _on_survey_status(message: String) -> void:
	$HUD/SurveyStatus.text = message


func _on_survey_complete(report: Dictionary, path: String) -> void:
	if restore_mushroom_highlight:
		scatter.set_mushrooms_highlighted(true)
		restore_mushroom_highlight = false
	$HUD/AutonomousSurvey.text = "Otonom mantar ara  ·  F11"
	if not path.is_empty():
		print("[survey] ", path)
	var has_overviews: bool = report.get("zones", []).any(func(zone: Dictionary) -> bool: return zone.casir_stands >= 0)
	if report.get("frames", 0) > 0 or not report.get("finds", []).is_empty() or has_overviews:
		last_report = report
		last_report_path = path
		last_report_zones = survey.zones.duplicate()
		final_button.text = "FİNAL  ·  Görev raporu ve %d mantar  ·  G" % int(report.get("confirmed", 0))
		final_button.show()
		$HUD/SurveyStatus.text += "\nRapor için FİNAL düğmesi veya G"


## Shown once a survey has finished: opens the final report screen.
func _build_final_button() -> void:
	final_button = Button.new()
	final_button.name = "FinalReport"
	final_button.visible = false
	final_button.focus_mode = Control.FOCUS_NONE
	final_button.anchor_left = 0.5
	final_button.anchor_right = 0.5
	final_button.anchor_top = 1.0
	final_button.anchor_bottom = 1.0
	final_button.offset_left = -210.0
	final_button.offset_right = 210.0
	final_button.offset_top = -100.0
	final_button.offset_bottom = -48.0
	final_button.add_theme_font_size_override("font_size", 19)
	final_button.add_theme_color_override("font_color", Color("#13200a"))
	final_button.add_theme_color_override("font_hover_color", Color("#13200a"))
	final_button.add_theme_color_override("font_pressed_color", Color("#13200a"))
	for state in ["normal", "hover", "pressed"]:
		var style := StyleBoxFlat.new()
		style.bg_color = {"normal": Color("#9be05a"), "hover": Color("#b6f27a"), "pressed": Color("#7cc23f")}[state]
		style.set_corner_radius_all(10)
		style.set_content_margin_all(10)
		style.shadow_color = Color(0, 0, 0, 0.45)
		style.shadow_size = 6
		final_button.add_theme_stylebox_override(state, style)
	final_button.pressed.connect(_open_report)
	$HUD.add_child(final_button)


func _open_report() -> void:
	if last_report.is_empty() or report_layer or (survey and survey.is_active()) or setup_layer:
		return
	report_layer = CanvasLayer.new()
	report_layer.name = "SurveyReportLayer"
	report_layer.layer = 25
	add_child(report_layer)
	var screen := SurveyReport.new()
	report_layer.add_child(screen)
	screen.setup(last_report, last_report_path, cam, terrain.data, last_report_zones, self)
	screen.survey_marks = survey.marks
	screen.closed.connect(_close_report)
	cam.release_mouse()
	final_button.hide()
	$HUD/SurveyPreview.hide()
	if has_node("HUD/Minimap"):
		$HUD/Minimap.hide()


func _close_report() -> void:
	if report_layer == null:
		return
	report_layer.queue_free()
	report_layer = null
	if not last_report.is_empty():
		final_button.show()
	if has_node("HUD/Minimap"):
		$HUD/Minimap.show()


func _open_dataset_studio() -> void:
	if not ready_done or (dataset_studio and dataset_studio.visible):
		return
	if dataset_studio == null:
		var layer := CanvasLayer.new()
		layer.name = "DatasetStudioLayer"
		layer.layer = 20
		layer.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(layer)
		dataset_studio = DATASET_STUDIO.instantiate()
		dataset_studio.in_simulation = true
		dataset_studio.return_requested.connect(_close_dataset_studio)
		layer.add_child(dataset_studio)
	cam.release_mouse()
	simulation_process_mode = process_mode
	simulation_3d_disabled = get_viewport().disable_3d
	process_mode = Node.PROCESS_MODE_DISABLED
	get_viewport().disable_3d = true
	$HUD.hide()
	dataset_studio.show()


func _close_dataset_studio() -> void:
	dataset_studio.hide()
	dataset_studio.release_capture_world()
	get_viewport().disable_3d = simulation_3d_disabled
	process_mode = simulation_process_mode
	$HUD.show()


func _screenshot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(ProjectSettings.globalize_path(path))
	print("screenshot -> ", ProjectSettings.globalize_path(path))


func _nearest(to: Vector3, cls: String, variants: Array) -> Vector3:
	var best := Vector3.INF
	var bd := INF
	for e in registry.entries:
		if e["class"] == cls and e.variant in variants:
			var p := Vector3(e.position[0], e.position[1], e.position[2])
			var d := p.distance_squared_to(to)
			if d < bd:
				bd = d
				best = p
	return best


func _wait_frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func _run_capture() -> void:
	help.visible = false
	for preset in ["ground", "oblique", "topdown", "vista", "closeup", "plant", "stream", "rocks", "trail", "dung", "forest", "poplars"]:
		if preset == "dung":
			var d := _nearest(Vector3(0, 0, 15), "dung", ["cow_dry"])
			cam.global_position = d + Vector3(0.9, 0.0, 0.7)
			cam.global_position.y = terrain.data.get_height(cam.global_position.x, cam.global_position.z) + 0.75
			cam.look_at(d + Vector3(0, 0.05, 0))
			cam.fov = 55.0
		elif preset == "plant":
			var p := _nearest(Vector3(0, 0, 0), "plant", ["casir_flowering", "casir_fruiting"])
			cam.global_position = p + Vector3(1.6, 0.0, 1.6)
			cam.global_position.y = terrain.data.get_height(cam.global_position.x, cam.global_position.z) + 0.9
			cam.look_at(p + Vector3(0, 0.6, 0))
			cam.fov = 55.0
		else:
			cam.apply_preset(preset, _nearest(Vector3(2, 0, 2), "mushroom", ["adult", "cluster", "old"]))
		await _wait_frames(40)
		await _screenshot("res://previews/godot_%s.png" % preset)
	get_tree().quit()


func _eco_views() -> Dictionary:
	var views := {
		"panorama": [Vector3(-38.0, 9.0, 52.0), Vector3(-38.0, 5.0, -125.0), 62.0],
		"ground_1_7m": [Vector3(-12.3, 1.7, -10.8), Vector3(-19.0, 0.35, -21.0), 63.0],
		"vertical_3m": [Vector3(-10.4, 3.0, -12.6), Vector3(-10.4, 0.0, -12.6), 54.0],
		"vertical_5m": [Vector3(-10.4, 5.0, -12.6), Vector3(-10.4, 0.0, -12.6), 56.0],
		"outcrops": [Vector3(-27.0, 1.49, -16.0), Vector3(-38.0, 0.12, -29.0), 58.0],
		"aerial_10m": [Vector3(-22.3, 10.0, -22.0), Vector3(-24.7, 0.0, -24.1), 59.0],
	}
	for group in ["thymus", "rheum", "centaurea", "achillea", "astragalus"]:
		var best := Vector3.INF
		var best_distance := INF
		var model_height := 0.0
		for cell: Dictionary in ecosystem.chunks.values():
			for key: String in cell.batches:
				if not key.begins_with(group + "_") or key.ends_with("_01") or (group == "rheum" and not key.ends_with("_03")):
					continue
				for entry: Array in cell.batches[key].positions:
					var xf: Transform3D = entry[0]
					var d := Vector2(xf.origin.x, xf.origin.z).distance_squared_to(Vector2(-4.0, -5.0))
					if d < best_distance:
						best_distance = d
						best = xf.origin
						model_height = ecosystem.catalog.assets[key].height * xf.basis.x.length()
		if best == Vector3.INF:
			continue
		var offset := maxf(0.43, model_height * 1.43)
		views["close_" + group] = [Vector3(best.x + offset * 0.53, model_height + 0.25, best.z + offset),
			Vector3(best.x, model_height * 0.45, best.z), 44.0]
	var bloom := _nearest(Vector3(-12.0, terrain.data.get_height(-12.0, -12.0), -12.0), "plant", ["casir_flowering"])
	if bloom != Vector3.INF:
		views["close_casir"] = [Vector3(bloom.x + 0.92, 1.32, bloom.z + 0.94),
			Vector3(bloom.x, 0.79, bloom.z), 45.0]
	var fungus := _nearest(Vector3(-11.0, terrain.data.get_height(-11.0, -13.0), -13.0), "mushroom", ["adult", "cluster", "old"])
	if fungus != Vector3.INF:
		views["mushroom_check"] = [Vector3(fungus.x + 0.29, 0.17, fungus.z + 0.20),
			Vector3(fungus.x, 0.05, fungus.z), 49.0]
	return views


func _apply_eco_view(view: Array) -> void:
	var from: Vector3 = view[0]
	var to: Vector3 = view[1]
	from.y += terrain.data.get_height(from.x, from.z)
	to.y += terrain.data.get_height(to.x, to.z)
	cam.global_position = from
	cam.look_at(to, Vector3.FORWARD if absf((to - from).normalized().y) > 0.99 else Vector3.UP)
	cam.fov = view[2]
	ecosystem.refresh(from)


func _run_ecosystem_capture() -> void:
	$HUD.hide()
	var views := _eco_views()
	var cameras := {}
	for name: String in views:
		if args.has("eco-view") and args["eco-view"] != name:
			continue
		_apply_eco_view(views[name])
		var transform := cam.global_transform
		cameras[name] = {
			"location": ecosystem._components(transform.origin), "forward": ecosystem._components(-transform.basis.z),
			"up": ecosystem._components(transform.basis.y), "fov_y": cam.fov,
		}
		if not args.has("eco-layout-only"):
			await _wait_frames(12)
			await _screenshot("res://previews/erzurum/godot_%s.png" % name)
	if args.has("eco-layout"):
		var path: String = args["eco-layout"]
		ecosystem.export_preview(path, cameras, scatter)
		var height_file := FileAccess.open(path + ".r32", FileAccess.WRITE)
		height_file.store_buffer(terrain.data.heights.to_byte_array())
		terrain.data.make_surface_texture().get_image().save_png(path + ".png")
	get_tree().quit()


func _run_benchmark(eco := false) -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var results := {}
	var views := _eco_views() if eco else {}
	var presets := ["panorama", "ground_1_7m", "vertical_3m", "vertical_5m", "aerial_10m", "close_rheum"] if eco else ["ground", "oblique", "topdown", "vista"]
	for preset in presets:
		if eco:
			if not views.has(preset):
				continue
			_apply_eco_view(views[preset])
		else:
			cam.apply_preset(preset)
		hud.visible = not eco
		await _wait_frames(60)
		frame_times.clear()
		last_sample_usec = Time.get_ticks_usec()
		recording = true
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < 5000:
			await get_tree().process_frame
		recording = false
		var arr := Array(frame_times)
		arr.sort()
		var avg := 0.0
		for v in arr:
			avg += v
		avg /= maxf(arr.size(), 1)
		results[preset] = {
			"frames": arr.size(),
			"avg_fps": snappedf(1.0 / avg, 0.1),
			"avg_frame_ms": snappedf(avg * 1000.0, 0.01),
			"p95_frame_ms": snappedf(arr[int(arr.size() * 0.95)] * 1000.0, 0.01),
			"p99_frame_ms": snappedf(arr[int(arr.size() * 0.99)] * 1000.0, 0.01),
			"draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			"primitives": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME),
			"video_mem_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1),
			"static_mem_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.1),
		}
		print("[bench] ", preset, " ", results[preset])
	var out := {
		"renderer": RenderingServer.get_current_rendering_method(),
		"driver": RenderingServer.get_current_rendering_driver_name(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"window": [DisplayServer.window_get_size().x, DisplayServer.window_get_size().y],
		"vsync": "disabled",
		"scatter": scatter.stats,
		"registry": {"mushrooms": registry.count("mushroom"), "plants": registry.count("plant")},
		"presets": results,
	}
	if eco:
		out["ecosystem"] = ecosystem.summary()
		out["eco_settings"] = {"seed": ecosystem.seed, "density": ecosystem.plant_density,
			"stones": ecosystem.stone_density, "distance": ecosystem.draw_distance}
	var f := FileAccess.open("res://docs/erzurum_performance.json" if eco else "res://docs/perf_results.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(out, "  "))
	f.close()
	get_tree().quit()
