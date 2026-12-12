extends Node
## Aerial discovery builds low mushroom scan paths from overhead images near the starting point.
## With preset çaşır zones the drone works zone by zone, starting with the
## northernmost one: it climbs, flies over the zone, looks at it from above, descends and sweeps it
## in parallel rows while YOLO checks every frame, then climbs to the next zone and finally lands at home.
## With `targeted` on, the overview frame is checked for çaşır stands (casir_spotter.gd) and the low
## sweep is limited to the ground around them; a zone with no visible stands is swept in full.
## Without zones (or with an explicit center) it sweeps a small 9 x 9 grid like the first version.
## Close-range classification: when the sweep sees a candidate, the drone drops to INSPECT_ALTITUDE
## over it and holds for a few frames. Boxes big enough there are cropped and classified by the
## species model (çaşır mantarı or one of five non-target species, YOLO class "other_mushroom").
## Only çaşır finds are "confirmed"; non-target ones are reported as "other" with their species.

signal status_changed(message: String)
signal completed(report: Dictionary, path: String)
signal find_confirmed(position: Vector3, confidence: float, zone: int, observations: int)
signal find_closeup(position: Vector3, image: Image)
signal other_found(position: Vector3, species: String, zone: int)
## A confirmed çaşır find turned out to be something else at the close look.
signal find_withdrawn(index: int)
signal frame_ready(frame: Image)

enum Stage { IDLE, LOADING, SEARCHING, RETURNING, LANDING }

const Worker := preload("res://scripts/autonomy/yolo_worker.gd")
const Spotter := preload("res://scripts/autonomy/casir_spotter.gd")
const CASIR_MLX_WEIGHTS := "res://models/casir-mlx/best.safetensors"
const CASIR_MLX_SCRIPT := "res://tools/serve_casir_mlx.py"
const FRAME_SIZE := Vector2i(640, 640)
const GRID_SIDE := 9
const ROW_SPACING := 0.90
const ROW_SAMPLE := 0.45
const VERTICAL_TOLERANCE := 0.12
const ARRIVAL_DISTANCE := 0.12
const OBSERVATION_INTERVAL := 0.29
const MERGE_DISTANCE := 0.24
const REQUIRED_OBSERVATIONS := 2
## Raised from 0.65: in three 150 s flights over çaşır stands every false find scored <= 0.86 and every
## true one >= 0.87 (tests/preview_zones.gd prints each find as TP/FP).
const CONFIRMATION_SCORE := 0.87
const MARKER_LAYER := 4
const TRANSIT_ALTITUDE := 8.0
const TRANSIT_SPEED := 8.0
const DISCOVERY_ALTITUDE := 25.0
const DISCOVERY_RADIUS := 12.0
const DISCOVERY_SPACING := 20.0
const DISCOVERY_OFFSETS := [Vector2.ZERO, Vector2.UP, Vector2(1, -1), Vector2.RIGHT,
	Vector2(1, 1), Vector2.DOWN, Vector2(-1, 1), Vector2.LEFT, Vector2(-1, -1)]
const OVERVIEW_HOLD := 1.6
const MAX_OBSTACLES_PER_ZONE := 12
const HOP_HEIGHT := 1.6         # extra height to clear a boulder on a sweep leg
const INSPECT_ALTITUDE := 0.72   # close look height over a candidate
const INSPECT_SPEED := 1.2
const INSPECT_HOLD := 1.3        # seconds of frames at the close-look point
const INSPECT_TRIGGER := 0.35    # YOLO score that sends the drone down for a close look
const MAX_INSPECTIONS_PER_ZONE := 14
const OTHER_SCORE := 0.5         # YOLO-only (no close look) score to report a non-target mushroom
const SPECIES_NAMES := {
	"casir_mantari": "Çaşır mantarı",
	"melanoleuca_cognata": "Melanoleuca cognata",
	"lycoperdon_pratense": "Lycoperdon pratense",
	"entoloma_sericeum": "Entoloma sericeum",
	"hygrocybe_conica": "Hygrocybe conica",
	"clitocybe_rivulosa": "Clitocybe rivulosa",
}

var drone: SurveyDrone
var preview: TextureRect
var capture_view := SubViewport.new()
var camera := Camera3D.new()
var worker := Worker.new()
var casir_worker := Worker.new()
var casir_mlx_available := false
var pending_overview := {}
var stage := Stage.IDLE
var home := Vector2.ZERO
var center := Vector2.ZERO
var zones: Array[Dictionary] = []
## Each leg: {at: Vector2, alt: float, speed: float, kind: transit|overview|scan|home, zone: int}
var legs: Array[Dictionary] = []
var leg := 0
var zone_info: Array[Dictionary] = []
var current_zone := -1
var hold := 0.0
var overview_pending := false
## Limit each zone's sweep to the çaşır stands seen from above.
var targeted := true
var discovering := false
var obstacle_cooldown := 0.0
var capture_pending := false
var capture_wait := 0.0
var time_in_flight := 0.0
var image: Image
var accepted_frames := 0
var boxed_frames := 0
var latency_total := 0.0
var outcome := ""
var run_folder := ""
var finds: Array[Dictionary] = []
var marks := Node3D.new()
var markers := {}  # find index -> Label3D
## Fly down to every new candidate for a species check (needs the species model for species names;
## without it the close look still lets the two-class YOLO decide çaşır vs other).
var inspect_close := true
## Species classifier available (MLX server gets --species): candidates wait for their close look.
var species_model := false
var inspect_queue: Array[int] = []
var inspections := 0
## Find indices that already got their dedicated close-up photo this run.
var detail_done := {}


func setup(aircraft: SurveyDrone, preview_control: TextureRect) -> void:
	drone = aircraft
	preview = preview_control
	capture_view.world_3d = drone.get_world_3d()
	capture_view.size = FRAME_SIZE
	capture_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	capture_view.msaa_3d = Viewport.MSAA_DISABLED
	capture_view.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	capture_view.use_taa = false
	capture_view.positional_shadow_atlas_size = 0
	add_child(capture_view)
	camera.fov = 58.0
	camera.near = 0.06
	camera.far = 280.0
	camera.cull_mask = ((1 << 20) - 1) & ~(MARKER_LAYER | SurveyDrone.AIRFRAME_LAYER)
	capture_view.add_child(camera)
	camera.make_current()
	add_child(marks)
	add_child(worker)
	worker.ready_to_detect.connect(_take_off)
	worker.result_available.connect(_record_result)
	worker.failed.connect(_worker_failed)
	add_child(casir_worker)
	casir_worker.ready_to_detect.connect(_request_casir_mask)
	casir_worker.result_available.connect(_receive_casir_mask)
	casir_worker.failed.connect(_casir_worker_failed)
	drone.survey_obstacle.connect(_avoid_obstacle)


func is_active() -> bool:
	return stage != Stage.IDLE


## search_center: Vector2.INF uses the zones (or the start point when there are none).
func start(search_center := Vector2.INF, field_zones: Array[Dictionary] = [], aerial_discovery := false) -> void:
	if is_active():
		return
	if DisplayServer.get_name() == "headless":
		status_changed.emit("Otonom arama için GPU destekli Godot oturumu gerekli.")
		return
	home = _position()
	center = home if search_center == Vector2.INF else search_center
	discovering = aerial_discovery and search_center == Vector2.INF
	if discovering:
		_plan_discovery()
	else:
		zones = field_zones if search_center == Vector2.INF else ([] as Array[Dictionary])
		legs = plan_legs(home, center, zones, drone.terrain.data)
	zone_info.clear()
	for zone in zones:
		zone_info.append({"name": zone.name, "index": zone.index, "state": "bekliyor", "scan_legs": 0,
			"scanned": 0, "frames": 0, "obstacles": 0, "seconds": 0.0, "stands": -1, "scan_area_m2": 0.0,
			"zone_area_m2": 0.0, "targeted": false})
	if zones.is_empty():
		zone_info.append({"name": "Başlangıç çevresi", "index": 0, "state": "bekliyor", "scan_legs": 0,
			"scanned": 0, "frames": 0, "obstacles": 0, "seconds": 0.0, "stands": -1, "scan_area_m2": 0.0,
			"zone_area_m2": 0.0, "targeted": false})
	var scan_total := 0
	for l in legs:
		if l.kind == "scan":
			zone_info[l.zone].scan_legs += 1
			scan_total += 1
	if scan_total == 0 and not discovering:
		status_changed.emit("Bu bölgede taranabilecek arazi bulunamadı.")
		return
	leg = 0
	current_zone = -1
	accepted_frames = 0
	boxed_frames = 0
	latency_total = 0.0
	time_in_flight = 0.0
	capture_wait = 0.0
	hold = 0.0
	overview_pending = false
	casir_mlx_available = FileAccess.file_exists(CASIR_MLX_WEIGHTS)
	pending_overview.clear()
	outcome = ""
	finds.clear()
	markers.clear()
	inspect_queue.clear()
	inspections = 0
	species_model = inspect_close and FileAccess.file_exists(Worker.SPECIES_WEIGHTS)
	detail_done.clear()
	for marker in marks.get_children():
		marker.queue_free()
	run_folder = "user://survey_reports/run_%d" % int(Time.get_unix_time_from_system())
	DirAccess.make_dir_recursive_absolute(run_folder)
	preview.texture = null
	preview.hide()
	stage = Stage.LOADING
	if discovering:
		_take_off()
	else:
		status_changed.emit("YOLO modeli yükleniyor…")
		worker.launch()


func cancel() -> void:
	if stage == Stage.LOADING:
		if drone.survey_controlled:
			_land("Arama durduruldu.")
		else:
			worker.stop()
			_complete("Başlatma iptal edildi.")
	elif stage == Stage.SEARCHING or stage == Stage.RETURNING:
		_land("Arama durduruldu.")


## Share of scan legs already flown, 0..1.
func progress() -> float:
	var total := 0
	var done := 0
	for z in zone_info:
		total += z.scan_legs
		done += z.scanned
	return float(done) / maxi(total, 1)


func _take_off() -> void:
	if stage != Stage.LOADING:
		return
	if not drone.start_survey():
		_worker_failed("Dron şu anda görevi devralamıyor.")
		return
	stage = Stage.SEARCHING
	_apply_leg()


func _apply_leg() -> void:
	var l: Dictionary = legs[leg]
	if discovering and l.kind == "scan" and worker.port == 0:
		stage = Stage.LOADING
		status_changed.emit("Çaşır çevresinde tarama için YOLO modeli yükleniyor…")
		worker.launch()
		return
	drone.survey_target = l.at
	drone.survey_altitude = l.alt
	drone.survey_speed = l.speed
	if l.zone != current_zone and l.zone >= 0:
		if current_zone >= 0 and zone_info[current_zone].state != "atlandı":
			zone_info[current_zone].state = "tamam"
		current_zone = l.zone
	if l.kind == "home":
		stage = Stage.RETURNING
		if current_zone >= 0 and zone_info[current_zone].state != "atlandı":
			zone_info[current_zone].state = "tamam"
		current_zone = -1
	elif l.zone >= 0:
		zone_info[current_zone].state = {"scan": "taranıyor", "inspect": "yakından bakılıyor"}.get(l.kind, "inceleniyor")
	_update_status()


func _next_leg() -> void:
	if l_kind() == "scan" and current_zone >= 0:
		zone_info[current_zone].scanned += 1
	if l_kind() == "inspect":
		hold = 0.0
		var looked: int = legs[leg].get("find", -1)
		if looked >= 0:
			# nothing classifiable up close: fall back to the YOLO class votes
			finds[looked]["no_close"] = finds[looked].close_looks == 0
			_classify(looked)
		legs.remove_at(leg)  # the interrupted leg moves back to `leg`
		_queue_inspection()
		if leg >= legs.size():
			_land("Arama tamamlandı.")
		else:
			_apply_leg()
		return
	leg += 1
	if leg >= legs.size():
		_land("Arama tamamlandı.")
		return
	_apply_leg()


func l_kind() -> String:
	return legs[leg].kind if leg < legs.size() else ""


func _process(delta: float) -> void:
	obstacle_cooldown = maxf(obstacle_cooldown - delta, 0.0)
	match stage:
		Stage.LOADING:
			if discovering and not drone.survey_controlled:
				worker.stop()
				_complete("Manuel uçuşa geçildi.")
		Stage.SEARCHING, Stage.RETURNING:
			time_in_flight += delta
			if current_zone >= 0:
				zone_info[current_zone].seconds += delta
			if not drone.survey_controlled:
				worker.stop()
				_complete("Manuel uçuşa geçildi.")
				return
			if drone.flight_state != SurveyDrone.FlightState.FLYING:
				return
			var current := _position()
			var l: Dictionary = legs[leg]
			var height := drone.global_position.y - drone.terrain.data.get_height(current.x, current.y)
			var low_enough: bool = height >= l.alt - VERTICAL_TOLERANCE
			if l.kind in ["scan", "inspect"] and not l.get("hop", false) and low_enough and height <= l.alt + 0.5:
				capture_wait -= delta
				if capture_wait <= 0.0 and not capture_pending and not worker.in_flight:
					capture_wait = OBSERVATION_INTERVAL
					_capture(false)
			var arrived: bool = current.distance_to(l.at) <= ARRIVAL_DISTANCE and absf(height - l.alt) <= 0.25
			if not arrived:
				return
			if l.kind == "overview":
				if hold == 0.0:
					overview_pending = true
					_capture(true)
				hold += delta
				if hold < OVERVIEW_HOLD or overview_pending:
					return
				hold = 0.0
			if l.kind == "inspect":
				hold += delta
				if hold < INSPECT_HOLD or capture_pending or worker.in_flight:
					return
			if l.kind == "home":
				_land("Arama tamamlandı.")
				return
			if leg + 1 < legs.size() and legs[leg + 1].kind == "home" and (capture_pending or worker.in_flight):
				return  # let the last frame finish before leaving the field
			if leg + 1 < legs.size() and legs[leg + 1].kind == "home":
				worker.stop()
			_next_leg()
		Stage.LANDING:
			if drone.flight_state not in [SurveyDrone.FlightState.LANDING, SurveyDrone.FlightState.TAKING_OFF]:
				_complete(outcome)


func _capture(overview: bool) -> void:
	capture_pending = true
	var zone := current_zone
	var eye := drone.onboard_camera.global_position
	if overview:
		# gimbal points straight down with north up, as casir_spotter.gd expects
		camera.fov = Spotter.FOV
		camera.global_transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), eye)
		capture_view.size = Vector2i(Spotter.FRAME, Spotter.FRAME)
	else:
		var basis := Basis(Vector3.UP, drone.global_rotation.y + PI) * Basis(Vector3.RIGHT, deg_to_rad(-84.0))
		camera.fov = 58.0
		camera.global_transform = Transform3D(basis, eye)
	capture_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	capture_pending = false
	var frame := capture_view.get_texture().get_image()
	if overview:
		capture_view.size = FRAME_SIZE
	if stage != Stage.SEARCHING:
		overview_pending = false
		return
	if frame == null or frame.is_empty():
		overview_pending = false
		_worker_failed("Dron kamerası okunamadı.")
		return
	if overview:
		pending_overview = {"frame": frame, "eye": eye, "zone": zone}
		if casir_mlx_available and (targeted or discovering):
			if casir_worker.port > 0:
				_request_casir_mask()
			else:
				casir_worker.launch(ProjectSettings.globalize_path(CASIR_MLX_WEIGHTS),
					ProjectSettings.globalize_path(CASIR_MLX_SCRIPT), OS.get_environment("CASIR_MLX_PYTHON"))
		else:
			_finish_overview()
		return
	image = frame
	worker.predict(image)


func _request_casir_mask() -> void:
	if not pending_overview.is_empty() and stage == Stage.SEARCHING:
		casir_worker.predict(pending_overview.frame)


func _receive_casir_mask(detections: Array, inference_ms: float) -> void:
	var mask := Image.new()
	if detections.size() != 1 or detections[0] is not Dictionary:
		_casir_worker_failed("MLX geçersiz bir çaşır maskesi döndürdü.")
		return
	var bytes := Marshalls.base64_to_raw(str(detections[0].get("mask_png", "")))
	if mask.load_png_from_buffer(bytes) != OK or mask.get_size() != Vector2i(256, 256):
		_casir_worker_failed("MLX çaşır maskesi okunamadı.")
		return
	_finish_overview(mask, inference_ms)


func _casir_worker_failed(message: String) -> void:
	casir_worker.stop()
	casir_mlx_available = false
	push_warning("Çaşır MLX: " + message)
	_finish_overview()


func _finish_overview(mask: Image = null, inference_ms := 0.0) -> void:
	if not pending_overview.is_empty() and stage == Stage.SEARCHING:
		var overview := pending_overview.duplicate()
		pending_overview.clear()
		_survey_from_above(overview.frame, overview.eye, overview.zone, mask, inference_ms)
	overview_pending = false


func _survey_from_above(frame: Image, eye: Vector3, zone_index: int, mask: Image = null, inference_ms := 0.0) -> void:
	if zone_index < 0 or zone_index >= zones.size():
		preview.texture = ImageTexture.create_from_image(frame)
		preview.show()
		frame_ready.emit(frame)
		return
	var zone: Dictionary = zones[zone_index]
	var info: Dictionary = zone_info[zone_index]
	var folder := ProjectSettings.globalize_path(run_folder)
	frame.save_png(folder.path_join("bolge_%d_ustten.png" % (zone_index + 1)))
	if not targeted and not discovering:
		preview.texture = ImageTexture.create_from_image(frame)
		preview.show()
		frame_ready.emit(frame)
		return
	var overlay := frame.duplicate() as Image
	var t0 := Time.get_ticks_usec()
	var found := Spotter.detect(frame, eye, zone, drone.terrain.data, overlay, mask)
	info.spot_ms = inference_ms + (Time.get_ticks_usec() - t0) / 1000.0
	info.spotter = "mlx" if mask != null else "color"
	overlay.save_png(folder.path_join("bolge_%d_casir.png" % (zone_index + 1)))
	preview.texture = ImageTexture.create_from_image(overlay)
	preview.show()
	frame_ready.emit(overlay)
	info.stands = found.stands
	info.zone_area_m2 = found.zone_area_m2
	info.scan_area_m2 = found.area_m2
	info.targeted = not found.fallback
	if discovering:
		_add_discovered_scan(zone, found)
		return
	if found.fallback:
		return
	# replace this zone's remaining legs with rows over the çaşır stands only
	var end := leg + 1
	while end < legs.size() and legs[end].zone == zone_index:
		end += 1
	var rows := zone_rows(zone, drone.terrain.data, found.mask)
	var updated: Array[Dictionary] = []
	updated.append_array(legs.slice(0, leg + 1))
	if not rows.is_empty():
		var here := _position()
		if here.distance_to(rows.back()) < here.distance_to(rows.front()):
			rows.reverse()
		updated.append(_leg(rows[0], TRANSIT_ALTITUDE, TRANSIT_SPEED, "transit", zone_index))
		for p in rows:
			updated.append(_leg(p, SurveyDrone.SURVEY_HEIGHT, SurveyDrone.SURVEY_SPEED, "scan", zone_index))
	updated.append_array(legs.slice(end))
	legs = updated
	info.scan_legs = rows.size()


func _add_discovered_scan(zone: Dictionary, found: Dictionary) -> void:
	var info := zone_info[int(zone.index)]
	var rows: Array[Vector2] = []
	if not found.fallback:
		rows = zone_rows(zone, drone.terrain.data, found.mask)
	if rows.is_empty():
		info.scan_area_m2 = 0.0
		info.state = "atlandı"
		return
	var here := _position()
	if here.distance_to(rows.back()) < here.distance_to(rows.front()):
		rows.reverse()
	var next := leg + 1
	legs.insert(next, _leg(rows[0], DISCOVERY_ALTITUDE, TRANSIT_SPEED, "transit", zone.index))
	next += 1
	for point in rows:
		legs.insert(next, _leg(point, SurveyDrone.SURVEY_HEIGHT, SurveyDrone.SURVEY_SPEED, "scan", zone.index))
		next += 1
	info.scan_legs = rows.size()


func _record_result(detections: Array, inference_ms: float) -> void:
	if stage != Stage.SEARCHING or image == null:
		return
	accepted_frames += 1
	latency_total += inference_ms
	if current_zone >= 0:
		zone_info[current_zone].frames += 1
	if not detections.is_empty():
		boxed_frames += 1
	var observed := {}
	var close := l_kind() == "inspect"
	var best_box := Rect2()
	var best_rank := -1.0
	var best_index := -1
	for detection: Dictionary in detections:
		var coords: Array = detection.bbox
		var top := Vector2(coords[0], coords[1]).clamp(Vector2.ZERO, Vector2(FRAME_SIZE - Vector2i.ONE))
		var bottom := Vector2(coords[2], coords[3]).clamp(top, Vector2(FRAME_SIZE - Vector2i.ONE))
		if bottom.x - top.x < 2.0 or bottom.y - top.y < 2.0:
			continue
		_draw_box(Rect2i(Vector2i(top), Vector2i(bottom - top) + Vector2i.ONE),
			Color("#ff9a3c") if detection.get("class_name", "mushroom") == "other_mushroom" else Color("#b7ff54"))
		var ground := _ground_hit((bottom + top) * 0.5)
		if ground.is_finite():
			var index := _merge_observation(ground, float(detection.score), observed, detection, close)
			observed[index] = true
			if close:
				var rank := (bottom - top).x * (bottom - top).y * float(detection.score)
				if rank > best_rank:
					best_rank = rank
					best_box = Rect2(top, bottom - top)
					best_index = index
			if inspect_close and not close and not finds[index].inspected and float(detection.score) >= INSPECT_TRIGGER:
				finds[index].inspected = true
				if not inspect_queue.has(index):
					inspect_queue.append(index)
	if l_kind() == "scan":
		_queue_inspection()
	preview.texture = ImageTexture.create_from_image(image)
	preview.show()
	# Mobile feed gets the close-up crop during an inspect leg; the Godot
	# preview above keeps the full frame for context.
	frame_ready.emit(_mobile_closeup(image, best_box) if close else image)
	# Per-find close-up: a dedicated sharp photo of this mushroom (once per
	# find) that the phone shows when the user taps it in the list.
	if close and best_index >= 0 and not detail_done.has(best_index):
		detail_done[best_index] = true
		_capture_detail(finds[best_index].position)
	image = null
	_update_status()


## Crop (and upscale back to FRAME_SIZE) around the detected mushroom so it
## fills the phone image during a close look instead of being a few dozen
## pixels. YOLO already ran on the full frame; this only affects the display.
func _mobile_closeup(frame: Image, box: Rect2) -> Image:
	if box.size.x < 4.0 or box.size.y < 4.0:
		return frame
	var side := clampf(maxf(box.size.x, box.size.y) * 2.4, 112.0, 256.0)
	var origin := box.get_center() - Vector2(side, side) * 0.5
	origin = origin.clamp(Vector2.ZERO, Vector2(frame.get_width(), frame.get_height()) - Vector2(side, side))
	var crop := frame.get_region(Rect2i(Vector2i(origin.round()), Vector2i(roundi(side), roundi(side))))
	crop.resize(FRAME_SIZE.x, FRAME_SIZE.y, Image.INTERPOLATE_LANCZOS)
	return crop


## One dedicated photo per find: hi-res viewport + narrow FOV aimed straight
## at the mushroom. Native sharpness (no upscale, no drawn YOLO box), unlike
## cropping the 640px detection frame. Runs after the YOLO result, guarded by
## capture_pending so the normal capture cycle cannot collide with it.
func _capture_detail(target: Vector3) -> void:
	if capture_pending or drone == null:
		return
	capture_pending = true
	var eye := drone.onboard_camera.global_position
	var dir := (target + Vector3.UP * 0.03 - eye).normalized()
	var up := Vector3.FORWARD if absf(dir.y) > 0.9 else Vector3.UP
	camera.fov = 32.0
	camera.global_transform = Transform3D(Basis.looking_at(dir, up), eye)
	capture_view.size = Vector2i(960, 960)
	capture_view.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var frame := capture_view.get_texture().get_image()
	capture_view.size = FRAME_SIZE
	camera.fov = 58.0
	capture_pending = false
	if frame != null and not frame.is_empty():
		find_closeup.emit(target, frame)


func _ground_hit(pixel: Vector2) -> Vector3:
	var origin := camera.project_ray_origin(pixel)
	var ray := PhysicsRayQueryParameters3D.create(origin, origin + camera.project_ray_normal(pixel) * 14.0, 1)
	var hit := drone.get_world_3d().direct_space_state.intersect_ray(ray)
	return hit.position if hit else Vector3.INF


func _merge_observation(position: Vector3, score: float, observed: Dictionary, detection := {}, close := false) -> int:
	var cls: String = detection.get("class_name", "mushroom")
	var nearest := -1
	var merge_sq := MERGE_DISTANCE * MERGE_DISTANCE
	for index in finds.size():
		var gap := position.distance_squared_to(finds[index].position)
		if gap < merge_sq:
			merge_sq = gap
			nearest = index
	if nearest < 0:
		finds.append({"position": position, "confidence": score, "observations": 1, "confirmed": false,
			"zone": current_zone, "votes": {"mushroom": 0.0, "other_mushroom": 0.0}, "casir_score": 0.0,
			"species_votes": {}, "close_looks": 0, "inspected": false, "kind": "", "species": "",
			"species_score": 0.0, "other": false})
		nearest = finds.size() - 1
		_vote(finds[nearest], cls, score, detection, close)
		_classify(nearest)
		return nearest
	var entry: Dictionary = finds[nearest]
	entry.confidence = maxf(score, entry.confidence)
	if observed.has(nearest):
		return nearest
	entry.observations += 1
	entry.position = entry.position.lerp(position, 1.0 / entry.observations)
	_vote(entry, cls, score, detection, close)
	_classify(nearest)
	return nearest


func _vote(entry: Dictionary, cls: String, score: float, detection: Dictionary, close: bool) -> void:
	entry.votes[cls] = float(entry.votes.get(cls, 0.0)) + score
	if cls == "mushroom":
		entry.casir_score = maxf(entry.casir_score, score)
	var species: String = detection.get("species", "")
	if not species.is_empty():
		entry.species_votes[species] = float(entry.species_votes.get(species, 0.0)) + float(detection.get("species_score", 0.0))
		if close:
			entry.close_looks += 1


## Decide çaşır vs other (species model when it has seen the find up close, else YOLO class votes)
## and keep the confirmed flag, markers and signals in step.
func _classify(index: int) -> void:
	var entry: Dictionary = finds[index]
	var species := ""
	var species_score := 0.0
	for sp: String in entry.species_votes:
		if float(entry.species_votes[sp]) > species_score:
			species_score = float(entry.species_votes[sp])
			species = sp
	var kind := ""
	if not species.is_empty():
		# "background": the close look saw no mushroom there (flower, stone, dung): drop the find
		kind = "casir" if species == "casir_mantari" else ("none" if species == "background" else "other")
		var total := 0.0
		for sp: String in entry.species_votes:
			total += float(entry.species_votes[sp])
		entry.species_score = species_score / maxf(total, 0.001)
	else:
		kind = "casir" if float(entry.votes.mushroom) >= float(entry.votes.other_mushroom) else "other"
	entry.kind = kind
	entry.species = species if kind == "other" else ("casir_mantari" if not species.is_empty() else "")
	var was_confirmed: bool = entry.confirmed
	var was_other: bool = entry.other
	# a candidate queued for a close look waits for it when the species model is there
	var waiting: bool = species_model and entry.inspected and entry.close_looks == 0 \
		and not entry.get("no_close", false)
	entry.confirmed = kind == "casir" and not waiting and entry.observations >= REQUIRED_OBSERVATIONS \
		and entry.casir_score >= CONFIRMATION_SCORE
	entry.other = kind == "other" and not waiting and (entry.close_looks > 0 or entry.confidence >= OTHER_SCORE)
	_mark(index)
	if entry.confirmed != was_confirmed or entry.other != was_other:
		if was_confirmed and not entry.confirmed:
			find_withdrawn.emit(index)
		if entry.confirmed and not was_confirmed:
			find_confirmed.emit(entry.position, entry.confidence, entry.zone, entry.observations)
		if entry.other and not was_other:
			other_found.emit(entry.position, entry.species, entry.zone)


## Insert a close look at the nearest queued candidate before the current sweep leg.
func _queue_inspection() -> void:
	if inspect_queue.is_empty() or l_kind() != "scan" or current_zone < 0:
		return
	var here := _position()
	inspect_queue.sort_custom(func(a: int, b: int) -> bool:
		var pa: Vector3 = finds[a].position
		var pb: Vector3 = finds[b].position
		return here.distance_squared_to(Vector2(pa.x, pa.z)) < here.distance_squared_to(Vector2(pb.x, pb.z)))
	while not inspect_queue.is_empty():
		var index: int = inspect_queue.pop_front()
		var entry: Dictionary = finds[index]
		if entry.zone != current_zone or entry.close_looks > 0:
			if entry.close_looks == 0:
				entry["no_close"] = true
				_classify(index)
			continue
		if int(zone_info[current_zone].get("inspections", 0)) >= MAX_INSPECTIONS_PER_ZONE:
			for skipped in [index] + inspect_queue:
				finds[skipped]["no_close"] = true
				_classify(skipped)
			inspect_queue.clear()
			return
		zone_info[current_zone]["inspections"] = int(zone_info[current_zone].get("inspections", 0)) + 1
		inspections += 1
		var p: Vector3 = entry.position
		var target := _leg(Vector2(p.x, p.z), INSPECT_ALTITUDE, INSPECT_SPEED, "inspect", current_zone)
		target["find"] = index
		legs.insert(leg, target)
		hold = 0.0
		_apply_leg()
		return


func _mark(index: int) -> void:
	var entry: Dictionary = finds[index]
	var label: Label3D = markers.get(index)
	if not entry.confirmed and not entry.other:
		if label:
			label.queue_free()
			markers.erase(index)
		return
	if label == null:
		label = Label3D.new()
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.outline_size = 6
		label.pixel_size = 0.004
		label.layers = MARKER_LAYER
		marks.add_child(label)
		markers[index] = label
	if entry.confirmed:
		label.text = "Çaşır mantarı" if entry.close_looks > 0 else "Mantar adayı"
		label.modulate = Color("#d4ff86")
	else:
		label.text = "Diğer: %s" % SPECIES_NAMES.get(entry.species, "tür belirsiz")
		label.modulate = Color("#ff9a3c")
	label.global_position = entry.position + Vector3.UP * 0.28


func other_count(zone := -2) -> int:
	var total := 0
	for entry in finds:
		if entry.get("other", false) and (zone == -2 or entry.zone == zone):
			total += 1
	return total


func _draw_box(rect: Rect2i, color := Color("#b7ff54")) -> void:
	image.fill_rect(Rect2i(rect.position, Vector2i(rect.size.x, 2)), color)
	image.fill_rect(Rect2i(Vector2i(rect.position.x, rect.end.y - 2), Vector2i(rect.size.x, 2)), color)
	image.fill_rect(Rect2i(rect.position, Vector2i(2, rect.size.y)), color)
	image.fill_rect(Rect2i(Vector2i(rect.end.x - 2, rect.position.y), Vector2i(2, rect.size.y)), color)


func confirmed_count(zone := -2) -> int:
	var total := 0
	for entry in finds:
		if entry.confirmed and (zone == -2 or entry.zone == zone):
			total += 1
	return total


func _update_status() -> void:
	if stage == Stage.RETURNING:
		status_changed.emit("Tüm bölgeler bitti · %d tespit · dron eve dönüyor." % confirmed_count())
		return
	if current_zone < 0 or leg >= legs.size():
		status_changed.emit("Kalkış · ilk bölgeye gidiliyor…")
		return
	var info: Dictionary = zone_info[current_zone]
	var action := "yukarıdan inceleniyor" if legs[leg].kind == "overview" else (
		"bölgeye uçuluyor" if legs[leg].kind == "transit" else (
		"adaya yakından bakılıyor" if legs[leg].kind == "inspect" else "taranıyor %d%%" % int(100.0 * info.scanned / maxi(info.scan_legs, 1))))
	if info.stands >= 0 and legs[leg].kind != "overview":
		if info.targeted:
			action += " · %d çaşır öbeği, alanın %d%%'i" % [info.stands, roundi(100.0 * info.scan_area_m2 / maxf(info.zone_area_m2, 1.0))]
		else:
			action += " · çaşır görülmedi, tamamı"
	status_changed.emit("%s (%d/%d) · %s\n%d çaşır · %d diğer mantar · %d kare · toplam %d%%" % [
		info.name, current_zone + 1, zone_info.size(), action, confirmed_count(), other_count(), accepted_frames, int(progress() * 100.0)])


func _avoid_obstacle() -> void:
	if obstacle_cooldown > 0.0 or (stage != Stage.SEARCHING and stage != Stage.RETURNING):
		return
	obstacle_cooldown = 0.4
	var kind := l_kind()
	if kind == "inspect":
		_next_leg()  # skip this close look
		return
	if kind != "scan":
		# transit legs: climb over whatever is in the way
		if drone.survey_altitude < 30.0:
			drone.survey_altitude += 3.0
			legs[leg].alt = drone.survey_altitude
			return
		_land("Uçuş yolunda engel görüldü.")
		return
	var info: Dictionary = zone_info[current_zone]
	info.obstacles += 1
	if info.obstacles < MAX_OBSTACLES_PER_ZONE:
		# hop over the boulder on this leg (no frames up there), then drop back to sweep height
		var l: Dictionary = legs[leg]
		if l.alt < SurveyDrone.SURVEY_HEIGHT + HOP_HEIGHT * 2.0:
			l.hop = true
			l.alt += HOP_HEIGHT
			drone.survey_altitude = l.alt
		else:
			_next_leg()
		return
	# too many obstacles here: skip the rest of the zone and climb to the next one
	info.state = "atlandı"
	while leg + 1 < legs.size() and legs[leg + 1].zone == current_zone and legs[leg + 1].kind == "scan":
		leg += 1
	_next_leg()


func _worker_failed(message: String) -> void:
	if stage == Stage.LOADING and not drone.survey_controlled:
		_complete(message)
	elif stage == Stage.LOADING or stage == Stage.SEARCHING:
		_land(message)


func _land(message: String) -> void:
	worker.stop()
	casir_worker.stop()
	pending_overview.clear()
	stage = Stage.LANDING
	outcome = message
	drone.land_survey()
	status_changed.emit("%s Dron iniyor." % message)


func _complete(message: String) -> void:
	casir_worker.stop()
	# candidates still waiting for a close look (survey stopped early) fall back to YOLO votes
	for index in finds.size():
		if finds[index].get("inspected", false) and finds[index].close_looks == 0 and not finds[index].get("no_close", false):
			finds[index]["no_close"] = true
			_classify(index)
	pending_overview.clear()
	var candidates := []
	for entry in finds:
		var p: Vector3 = entry.position
		candidates.append({"position": [p.x, p.y, p.z], "confidence": entry.confidence,
			"observations": entry.observations, "confirmed": entry.confirmed, "zone": entry.zone,
			"class": {"casir": "mushroom", "other": "other_mushroom"}.get(entry.get("kind", ""), "mushroom"),
			"species": entry.get("species", ""), "species_score": entry.get("species_score", 0.0),
			"close_looks": entry.get("close_looks", 0), "other": entry.get("other", false)})
	var zone_report := []
	var visited := 0
	for info in zone_info:
		visited += info.scanned
		zone_report.append({"name": info.name, "state": info.state, "scan_legs": info.scan_legs,
			"scanned": info.scanned, "frames": info.frames, "obstacles": info.obstacles,
			"seconds": snappedf(info.seconds, 0.1), "confirmed": confirmed_count(info.index),
			"other_mushrooms": other_count(info.index), "inspections": info.get("inspections", 0),
			"casir_stands": info.stands, "targeted": info.targeted,
			"casir_backend": info.get("spotter", ""), "casir_ms": info.get("spot_ms", 0.0),
			"scan_area_m2": info.scan_area_m2, "zone_area_m2": info.zone_area_m2})
	var report := {"outcome": message, "frames": accepted_frames, "frames_with_boxes": boxed_frames,
		"confirmed": confirmed_count(), "other_mushrooms": other_count(), "inspections": inspections,
		"finds": candidates, "waypoints": legs.size(),
		"visited_waypoints": visited, "zones": zone_report,
		"seconds": time_in_flight, "mean_inference_ms": latency_total / maxi(accepted_frames, 1)}
	var folder := run_folder if not run_folder.is_empty() else "user://survey_reports"
	DirAccess.make_dir_recursive_absolute(folder)
	var file_path := folder.path_join("survey_%d_%d.json" % [int(Time.get_unix_time_from_system()), Time.get_ticks_usec()])
	var file := FileAccess.open(file_path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report, "\t"))
		file.close()
	else:
		file_path = ""
	stage = Stage.IDLE
	current_zone = -1
	status_changed.emit("%s %d tespit · %d kare" % [message, report.confirmed, report.frames])
	completed.emit(report, ProjectSettings.globalize_path(file_path))


func _position() -> Vector2:
	return Vector2(drone.global_position.x, drone.global_position.z)


# ------------------------------------------------------------------ planning
static func _leg(at: Vector2, alt: float, speed: float, kind: String, zone: int) -> Dictionary:
	return {"at": at, "alt": alt, "speed": speed, "kind": kind, "zone": zone}


## Overview locations depend only on the starting point and the terrain bounds.
func _plan_discovery() -> void:
	zones = []
	legs = []
	for offset: Vector2 in DISCOVERY_OFFSETS:
		var at := home + offset * DISCOVERY_SPACING
		if not drone.terrain.data.contains(at.x, at.y):
			continue
		var index := zones.size()
		zones.append({"center": at, "radius": DISCOVERY_RADIUS, "stretch": 1.0,
			"angle": 0.0, "index": index, "name": "Keşif alanı %d" % (index + 1)})
		legs.append(_leg(at, DISCOVERY_ALTITUDE, TRANSIT_SPEED, "overview", index))
	legs.append(_leg(home, DISCOVERY_ALTITUDE, TRANSIT_SPEED, "transit", -1))
	legs.append(_leg(home, SurveyDrone.SURVEY_HEIGHT, SurveyDrone.SURVEY_SPEED, "home", -1))


static func plan_legs(start: Vector2, around: Vector2, field_zones: Array[Dictionary], terrain: TerrainData) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if field_zones.is_empty():
		var points := _plan(around, terrain)
		if not points.is_empty() and start.distance_to(points.back()) < start.distance_to(points.front()):
			points.reverse()
		for p in points:
			out.append(_leg(p, SurveyDrone.SURVEY_HEIGHT, SurveyDrone.SURVEY_SPEED, "scan", 0))
		out.append(_leg(start, SurveyDrone.SURVEY_HEIGHT, SurveyDrone.SURVEY_SPEED, "home", -1))
		return out
	var position := start
	for zone in field_zones:
		var rows := zone_rows(zone, terrain)
		if rows.is_empty():
			continue
		# enter the sweep from the end nearest to where the drone comes from
		if position.distance_to(rows.back()) < position.distance_to(rows.front()):
			rows.reverse()
		out.append(_leg(zone.center, TRANSIT_ALTITUDE, TRANSIT_SPEED, "transit", zone.index))
		out.append(_leg(zone.center, Spotter.overview_altitude(zone), TRANSIT_SPEED, "overview", zone.index))
		out.append(_leg(rows[0], TRANSIT_ALTITUDE, TRANSIT_SPEED, "transit", zone.index))
		for p in rows:
			out.append(_leg(p, SurveyDrone.SURVEY_HEIGHT, SurveyDrone.SURVEY_SPEED, "scan", zone.index))
		position = rows.back()
	out.append(_leg(start, TRANSIT_ALTITUDE, TRANSIT_SPEED, "transit", -1))
	out.append(_leg(start, SurveyDrone.SURVEY_HEIGHT, SurveyDrone.SURVEY_SPEED, "home", -1))
	return out


## Boustrophedon rows along the zone's long axis. Only the ends of each flyable run become
## waypoints, so the drone flies straight lines instead of stopping every 0.9 m.
static func zone_rows(zone: Dictionary, terrain: TerrainData, mask := {}) -> Array[Vector2]:
	var along := Vector2.from_angle(float(zone.angle))
	var across := along.orthogonal()
	var half_long := float(zone.radius) * float(zone.stretch) * 1.2
	var half_short := float(zone.radius) * 1.2
	var points: Array[Vector2] = []
	var row := 0
	var offset := -half_short
	while offset <= half_short:
		var runs: Array[PackedVector2Array] = []
		var run := PackedVector2Array()
		var u := -half_long
		while u <= half_long:
			var p: Vector2 = zone.center + along * u + across * offset
			var ok := FieldZones.distance(zone, p) <= 1.12 and terrain.contains(p.x, p.y) \
				and not terrain.in_water(p.x, p.y, 0.5) and terrain.tree_free(p.x, p.y, 0.4) \
				and (mask.is_empty() or mask.has(Spotter.cell_of(p)))
			if ok:
				run.append(p)
			elif not run.is_empty():
				runs.append(run)
				run = PackedVector2Array()
			u += ROW_SAMPLE
		if not run.is_empty():
			runs.append(run)
		if row % 2 == 1:
			runs.reverse()
		for r in runs:
			var a := r[0]
			var b := r[r.size() - 1]
			if row % 2 == 1:
				var t := a
				a = b
				b = t
			points.append(a)
			if a.distance_to(b) > 0.3:
				points.append(b)
		if not runs.is_empty():
			row += 1
		offset += ROW_SPACING
	return points


static func _plan(around: Vector2, terrain: TerrainData) -> Array[Vector2]:
	var points: Array[Vector2] = []
	for row in GRID_SIDE:
		for step in GRID_SIDE:
			var col := step if row % 2 == 0 else GRID_SIDE - 1 - step
			var at := around + (Vector2(col, row) - Vector2.ONE * (GRID_SIDE - 1) * 0.5) * ROW_SPACING
			if terrain.contains(at.x, at.y) and not terrain.in_water(at.x, at.y, 0.5) and terrain.tree_free(at.x, at.y, 0.4):
				points.append(at)
	return points
