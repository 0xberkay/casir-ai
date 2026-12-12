extends SceneTree
## Headless checks of the survey's close-range classification bookkeeping (no GPU, no model):
##   godot --headless --path . -s tests/verify_close_classification.gd
## Feeds synthetic detections into MushroomSurvey._merge_observation and checks the çaşır /
## other_mushroom decision, species votes, confirmation flags and markers.

const Survey := preload("res://scripts/autonomy/mushroom_survey.gd")

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("  ok  " if ok else "  FAIL ") + what)
	if not ok:
		failures += 1


func _run() -> void:
	var s: Node = Survey.new()
	root.add_child(s)
	s.add_child(s.marks)
	s.current_zone = 0
	s.zone_info.append({"name": "test", "index": 0, "inspections": 0})
	var p := Vector3(1, 0, 1)

	# 1-class model (no class_name): behaves exactly like before
	var a: int = s._merge_observation(p, 0.9, {}, {"score": 0.9})
	s._merge_observation(p + Vector3(0.05, 0, 0), 0.92, {}, {"score": 0.92})
	_check(s.finds[a].confirmed and s.finds[a].kind == "casir", "legacy detections confirm a çaşır find")

	# two-class YOLO says other_mushroom -> never confirmed as çaşır
	var q := Vector3(5, 0, 5)
	var b: int = s._merge_observation(q, 0.95, {}, {"class_name": "other_mushroom"})
	s._merge_observation(q, 0.93, {}, {"class_name": "other_mushroom"})
	_check(not s.finds[b].confirmed and s.finds[b].other and s.finds[b].kind == "other",
		"other_mushroom votes are reported as other, not çaşır")

	# YOLO thinks çaşır, close look says Hygrocybe conica -> reclassified, confirmation withdrawn
	var r := Vector3(9, 0, 9)
	var c: int = s._merge_observation(r, 0.95, {}, {"class_name": "mushroom"})
	s._merge_observation(r, 0.94, {}, {"class_name": "mushroom"})
	_check(s.finds[c].confirmed, "çaşır confirmed from far frames")
	s._merge_observation(r, 0.9, {}, {"class_name": "mushroom", "species": "hygrocybe_conica", "species_score": 0.97}, true)
	_check(not s.finds[c].confirmed and s.finds[c].other and s.finds[c].species == "hygrocybe_conica"
		and s.finds[c].close_looks == 1, "close-range species overrides the far YOLO class")
	_check(s.markers.has(c) and (s.markers[c] as Label3D).text.contains("Hygrocybe"), "marker shows the species")

	# close look confirms çaşır
	var t := Vector3(13, 0, 13)
	var d: int = s._merge_observation(t, 0.9, {}, {"class_name": "mushroom"})
	s._merge_observation(t, 0.91, {}, {"class_name": "mushroom", "species": "casir_mantari", "species_score": 0.9}, true)
	_check(s.finds[d].confirmed and s.finds[d].species == "casir_mantari"
		and (s.markers[d] as Label3D).text == "Çaşır mantarı", "close look labels çaşır mantarı")

	# far frames call a purple flower other_mushroom; up close the classifier says background
	var u := Vector3(17, 0, 17)
	var e: int = s._merge_observation(u, 0.7, {}, {"class_name": "other_mushroom"})
	_check(s.finds[e].other, "far other_mushroom box reported without a species model")
	s._merge_observation(u, 0.5, {}, {"class_name": "other_mushroom", "species": "background", "species_score": 0.95}, true)
	_check(not s.finds[e].other and not s.finds[e].confirmed and not s.markers.has(e), "background up close drops the find")

	# with the species model, a queued candidate waits for its close look before it counts
	s.species_model = true
	var v := Vector3(21, 0, 21)
	var g: int = s._merge_observation(v, 0.95, {}, {"class_name": "mushroom"})
	s.finds[g].inspected = true
	s._merge_observation(v, 0.95, {}, {"class_name": "mushroom"})
	_check(not s.finds[g].confirmed, "queued candidate is not confirmed before its close look")
	s.finds[g]["no_close"] = true
	s._classify(g)
	_check(s.finds[g].confirmed, "no classifiable close look falls back to YOLO votes")
	s.species_model = false

	# mobile close-up crop: mushroom box centred and upscaled to fill the frame
	var frame := Image.create(640, 640, false, Image.FORMAT_RGB8)
	frame.fill(Color.BLACK)
	frame.fill_rect(Rect2i(290, 310, 60, 40), Color.RED)
	var crop: Image = s._mobile_closeup(frame, Rect2(290, 310, 60, 40))
	_check(crop.get_size() == Vector2i(640, 640) and crop.get_pixel(320, 320) == Color.RED,
		"mobile close-up crop centres the mushroom and upscales it to full frame")
	_check(s._mobile_closeup(frame, Rect2()) == frame, "no detection box leaves the mobile frame unchanged")

	print("[result] ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	for n: Node in [s.capture_view, s.camera, s.worker, s.casir_worker]:
		if not n.is_inside_tree():
			n.free()
	s.free()
	quit(1 if failures else 0)

