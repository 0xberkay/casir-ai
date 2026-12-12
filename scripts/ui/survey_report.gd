class_name SurveyReport
extends Control
## Final screen after an autonomous survey: mission summary, per-zone table, overview frames and
## the list of confirmed finds. "İncele" flies the free camera next to a find so the user can look
## at it with their own eyes and mark it "Mantar" or "Değil". Verdicts are written back into the
## survey JSON (`user_verdict` on each confirmed find and a `user_review` summary).
## Keys while inspecting: ← → previous/next, ↑ mantar, ↓ değil, Esc back to the report.

signal closed

const VERDICT_COLORS := {"": Color("#f6ff5c"), "mantar": Color("#8cff6a"), "degil": Color("#ff5d6c")}
const VERDICT_TEXT := {"": "bakılmadı", "mantar": "mantar", "degil": "mantar değil"}
const MARKER_LAYER := 4
const Survey := preload("res://scripts/autonomy/mushroom_survey.gd")

var report: Dictionary
var path := ""
var cam: FreeCamera
var data: TerrainData
var world: Node3D
## The survey's own "Mantar adayı" labels: hidden while the camera is right next to a find.
var survey_marks: Node3D
## Confirmed finds only: {position: Vector3, confidence, observations, zone, source: index in report.finds}
var finds: Array[Dictionary] = []
var verdicts: PackedStringArray = []
var current := -1

var panel_root := Control.new()
var inspect_bar := PanelContainer.new()
var inspect_label := Label.new()
var review_label := Label.new()
var list_box := VBoxContainer.new()
var map := ReportMap.new()
var beacon := Node3D.new()
var ring := MeshInstance3D.new()
var pulse := 0.0


func setup(survey_report: Dictionary, report_path: String, camera: FreeCamera, terrain_data: TerrainData,
		zones: Array[Dictionary], world_parent: Node3D) -> void:
	report = survey_report
	path = report_path
	cam = camera
	data = terrain_data
	world = world_parent
	finds.clear()
	var all: Array = report.get("finds", [])
	for i in all.size():
		var f: Dictionary = all[i]
		if not f.get("confirmed", false):
			continue
		var p: Array = f.position
		finds.append({"position": Vector3(p[0], p[1], p[2]), "confidence": float(f.confidence),
			"observations": int(f.observations), "zone": int(f.zone), "source": i})
		verdicts.append(String(f.get("user_verdict", "")))
	_build(zones)
	_build_beacon()
	_refresh()


func _exit_tree() -> void:
	if is_instance_valid(beacon):
		beacon.queue_free()


# ------------------------------------------------------------------ layout
func _build(zones: Array[Dictionary]) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(panel_root)
	var shade := ColorRect.new()
	shade.color = Color(0.03, 0.04, 0.03, 0.84)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel_root.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel_root.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _panel_style())
	center.add_child(panel)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 26)
	panel.add_child(row)

	# left: summary, zones, overview frames, actions
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(600, 0)
	left.add_theme_constant_override("separation", 10)
	row.add_child(left)
	var title := Label.new()
	title.text = "ÇAŞIR-AI · Final görev raporu"
	title.add_theme_font_size_override("font_size", 26)
	left.add_child(title)
	var outcome := Label.new()
	outcome.text = String(report.get("outcome", ""))
	outcome.add_theme_color_override("font_color", Color(0.78, 0.82, 0.74))
	left.add_child(outcome)
	left.add_child(HSeparator.new())

	var stats := GridContainer.new()
	stats.columns = 4
	stats.add_theme_constant_override("h_separation", 18)
	stats.add_theme_constant_override("v_separation", 4)
	left.add_child(stats)
	var seconds := float(report.get("seconds", 0.0))
	var all_finds: Array = report.get("finds", [])
	var others := all_finds.filter(func(f): return f.get("other", false))
	_stat(stats, "Onaylı tespit", str(finds.size()), Color("#d4ff86"))
	_stat(stats, "Onaylanmayan aday", str(all_finds.size() - finds.size() - others.size()))
	_stat(stats, "Diğer mantar", str(others.size()), Color("#ff9a3c"))
	_stat(stats, "Yakın inceleme", str(int(report.get("inspections", 0))))
	_stat(stats, "Uçuş süresi", "%d:%02d" % [int(seconds) / 60, int(seconds) % 60])
	_stat(stats, "İşlenen kare", str(int(report.get("frames", 0))))
	_stat(stats, "Kutulu kare", str(int(report.get("frames_with_boxes", 0))))
	_stat(stats, "Ort. YOLO süresi", "%.0f ms" % float(report.get("mean_inference_ms", 0.0)))

	if not others.is_empty():
		# species from the close-range classifier (non-target, YOLO class other_mushroom)
		var by_species := {}
		for f: Dictionary in others:
			var sp: String = Survey.SPECIES_NAMES.get(f.get("species", ""), "tür belirsiz")
			by_species[sp] = int(by_species.get(sp, 0)) + 1
		var parts := PackedStringArray()
		for sp: String in by_species:
			parts.append("%s %d" % [sp, by_species[sp]])
		var species_line := Label.new()
		species_line.text = "Diğer türler: " + ", ".join(parts)
		species_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		species_line.add_theme_color_override("font_color", Color("#ffc58a"))
		left.add_child(species_line)

	var zone_rows: Array = report.get("zones", [])
	if not zone_rows.is_empty():
		left.add_child(_heading("Bölgeler"))
		var table := GridContainer.new()
		table.columns = 7
		table.add_theme_constant_override("h_separation", 16)
		table.add_theme_constant_override("v_separation", 3)
		left.add_child(table)
		for h in ["Bölge", "Durum", "Kare", "Tespit", "Süre", "Çaşır öbeği", "Taranan alan"]:
			_cell(table, h, Color(0.6, 0.66, 0.56))
		for z: Dictionary in zone_rows:
			var state := String(z.state)
			if state in ["taranıyor", "inceleniyor"]:
				state = "yarıda kaldı"
			_cell(table, String(z.name))
			_cell(table, state, ZoneMap.STATE_COLORS.get(state, Color("#ffd166")))
			_cell(table, str(int(z.frames)))
			_cell(table, str(int(z.confirmed)), Color("#d4ff86") if int(z.confirmed) > 0 else Color.WHITE)
			_cell(table, "%d s" % int(z.seconds))
			_cell(table, "—" if int(z.casir_stands) < 0 else str(int(z.casir_stands)))
			var area := "tamamı"
			if z.targeted and float(z.zone_area_m2) > 0.0:
				area = "%d%%" % roundi(100.0 * float(z.scan_area_m2) / float(z.zone_area_m2))
			_cell(table, area)

	var thumbs := _overview_thumbnails(zone_rows.size())
	if thumbs.get_child_count() > 0:
		left.add_child(_heading("Yukarıdan bakış (çaşır işaretli)"))
		left.add_child(thumbs)

	left.add_child(HSeparator.new())
	review_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	review_label.add_theme_color_override("font_color", Color(0.85, 0.95, 0.7))
	left.add_child(review_label)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 10)
	left.add_child(actions)
	var tour := _button("Mantarları tek tek incele", true)
	tour.disabled = finds.is_empty()
	tour.pressed.connect(func(): inspect(_first_unreviewed()))
	actions.add_child(tour)
	if not path.is_empty():
		var folder := _button("Rapor klasörünü aç")
		folder.pressed.connect(func(): OS.shell_open(path.get_base_dir()))
		actions.add_child(folder)
	var close := _button("Kapat  ·  Esc")
	close.pressed.connect(_close)
	actions.add_child(close)
	if not path.is_empty():
		var file_label := Label.new()
		file_label.text = path
		file_label.add_theme_font_size_override("font_size", 11)
		file_label.add_theme_color_override("font_color", Color(0.55, 0.6, 0.52))
		file_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		file_label.custom_minimum_size = Vector2(600, 0)
		left.add_child(file_label)

	# right: map and find list
	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(380, 0)
	right.add_theme_constant_override("separation", 8)
	row.add_child(right)
	right.add_child(_heading("Bulunan mantarlar · haritada tıkla"))
	map.custom_minimum_size = Vector2(380, 300)
	map.fit_to_zones = true
	map.report = self
	right.add_child(map)
	map.setup(data)
	map.set_zones(zones)
	if zones.is_empty() and not finds.is_empty():
		map.frame_finds(finds)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(380, 250)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_box.add_theme_constant_override("separation", 4)
	scroll.add_child(list_box)
	right.add_child(scroll)

	# inspection bar (shown while the camera is next to a find)
	inspect_bar.visible = false
	inspect_bar.mouse_filter = Control.MOUSE_FILTER_STOP
	inspect_bar.add_theme_stylebox_override("panel", _panel_style())
	inspect_bar.anchor_left = 0.5
	inspect_bar.anchor_right = 0.5
	inspect_bar.anchor_top = 1.0
	inspect_bar.anchor_bottom = 1.0
	inspect_bar.offset_left = -430.0
	inspect_bar.offset_right = 430.0
	inspect_bar.offset_top = -132.0
	inspect_bar.offset_bottom = -44.0
	add_child(inspect_bar)
	var bar := VBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	inspect_bar.add_child(bar)
	inspect_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inspect_label.add_theme_font_size_override("font_size", 16)
	bar.add_child(inspect_label)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	buttons.add_theme_constant_override("separation", 10)
	bar.add_child(buttons)
	var prev := _button("‹ Önceki  ·  ←")
	prev.pressed.connect(func(): _step(-1))
	buttons.add_child(prev)
	var yes := _button("Mantar  ·  ↑", true)
	yes.pressed.connect(func(): _set_verdict("mantar"))
	buttons.add_child(yes)
	var no := _button("Mantar değil  ·  ↓")
	no.add_theme_color_override("font_color", Color("#ff9aa4"))
	no.pressed.connect(func(): _set_verdict("degil"))
	buttons.add_child(no)
	var next := _button("Sonraki ›  ·  →")
	next.pressed.connect(func(): _step(1))
	buttons.add_child(next)
	var back := _button("Rapora dön  ·  Esc")
	back.pressed.connect(show_report)
	buttons.add_child(back)


func _overview_thumbnails(zone_count: int) -> HBoxContainer:
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	if path.is_empty():
		return box
	var folder := path.get_base_dir()
	for i in mini(zone_count, 6):
		var file := folder.path_join("bolge_%d_casir.png" % (i + 1))
		if not FileAccess.file_exists(file):
			file = folder.path_join("bolge_%d_ustten.png" % (i + 1))
		if not FileAccess.file_exists(file):
			continue
		var img := Image.load_from_file(file)
		if img == null or img.is_empty():
			continue
		img.resize(160, 160, Image.INTERPOLATE_BILINEAR)
		var cell := VBoxContainer.new()
		var tex := TextureRect.new()
		tex.texture = ImageTexture.create_from_image(img)
		tex.custom_minimum_size = Vector2(88, 88)
		tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tex.tooltip_text = file
		cell.add_child(tex)
		var label := Label.new()
		label.text = "Bölge %d" % (i + 1)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", 11)
		cell.add_child(label)
		box.add_child(cell)
	return box


func _refresh() -> void:
	for child in list_box.get_children():
		child.queue_free()
	if finds.is_empty():
		var none := Label.new()
		none.text = "Bu görevde onaylı mantar tespiti yok."
		none.add_theme_color_override("font_color", Color(0.7, 0.74, 0.66))
		list_box.add_child(none)
	for i in finds.size():
		var f: Dictionary = finds[i]
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 8)
		var dot := ColorRect.new()
		dot.color = VERDICT_COLORS[verdicts[i]]
		dot.custom_minimum_size = Vector2(10, 10)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		line.add_child(dot)
		var text := Label.new()
		text.text = "#%d · Bölge %d · %%%d · %d gözlem · %s" % [i + 1, int(f.zone) + 1,
			roundi(float(f.confidence) * 100.0), int(f.observations), VERDICT_TEXT[verdicts[i]]]
		text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if i == current:
			text.add_theme_color_override("font_color", Color("#f6ff5c"))
		line.add_child(text)
		var go := _button("İncele")
		go.pressed.connect(inspect.bind(i))
		line.add_child(go)
		list_box.add_child(line)
	var yes := verdicts.count("mantar")
	var no := verdicts.count("degil")
	var open := finds.size() - yes - no
	if finds.is_empty():
		review_label.text = "İncelenecek tespit yok."
	else:
		review_label.text = "Senin incelemen: %d mantar · %d mantar değil · %d bakılmadı" % [yes, no, open]
		if yes + no > 0:
			review_label.text += "  ·  kesinlik %d%%" % roundi(100.0 * yes / float(yes + no))
	map.queue_redraw()
	if current >= 0:
		inspect_label.text = "Mantar %d / %d  ·  Bölge %d  ·  güven %%%d  ·  %d gözlem  ·  kararın: %s\nWASD ile yaklaş, sağ tık basılı tutup etrafa bak" % [
			current + 1, finds.size(), int(finds[current].zone) + 1, roundi(float(finds[current].confidence) * 100.0),
			int(finds[current].observations), VERDICT_TEXT[verdicts[current]]]


# ------------------------------------------------------------------ inspection
func inspect(index: int) -> void:
	if index < 0 or index >= finds.size():
		return
	current = index
	if survey_marks:
		survey_marks.hide()
	panel_root.hide()
	inspect_bar.show()
	var p: Vector3 = finds[index].position
	# stand ~0.34 m south-east of the find, eye ~0.30 m above the ground, looking down at it:
	# close enough that a ~10 cm cap fills a good part of the frame (was ~0.73 m away, tiny in shot)
	var from := p + Vector3(0.24, 0.0, 0.24)
	from.y = data.get_height(from.x, from.z) + 0.30
	cam.global_position = from
	cam.fov = 44.0
	cam.look_at(p + Vector3.UP * 0.03)
	cam.yaw = cam.rotation.y
	cam.pitch = cam.rotation.x
	cam.base_speed = minf(cam.base_speed, 1.5)
	cam.make_current()
	beacon.global_position = p
	beacon.show()
	_refresh()


func show_report() -> void:
	inspect_bar.hide()
	beacon.hide()
	if survey_marks:
		survey_marks.show()
	panel_root.show()
	cam.release_mouse()
	_refresh()


func _step(direction: int) -> void:
	if finds.is_empty():
		return
	inspect(posmod(current + direction, finds.size()))


func _set_verdict(verdict: String) -> void:
	if current < 0:
		return
	verdicts[current] = verdict
	_save()
	# move on to the next find nobody has looked at yet, or stay if all are done
	var next := _first_unreviewed(current + 1)
	if next >= 0 and next != current:
		inspect(next)
	else:
		_refresh()


func _first_unreviewed(from := 0) -> int:
	for k in finds.size():
		var i := (from + k) % finds.size()
		if verdicts[i].is_empty():
			return i
	return 0 if not finds.is_empty() else -1


func _save() -> void:
	var all: Array = report.get("finds", [])
	for i in finds.size():
		var entry: Dictionary = all[finds[i].source]
		if verdicts[i].is_empty():
			entry.erase("user_verdict")
		else:
			entry["user_verdict"] = verdicts[i]
	report["user_review"] = {"mantar": verdicts.count("mantar"), "degil": verdicts.count("degil"),
		"bakilmadi": verdicts.count(""), "updated": Time.get_datetime_string_from_system()}
	if path.is_empty():
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(report, "\t"))
		file.close()


func _close() -> void:
	beacon.hide()
	if survey_marks:
		survey_marks.show()
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if inspect_bar.visible:
		match event.keycode:
			KEY_LEFT: _step(-1)
			KEY_RIGHT: _step(1)
			KEY_UP: _set_verdict("mantar")
			KEY_DOWN: _set_verdict("degil")
			KEY_ESCAPE, KEY_BACKSPACE: show_report()
			_: return
		get_viewport().set_input_as_handled()
	elif panel_root.visible and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		_close()


func _process(delta: float) -> void:
	if not beacon.visible:
		return
	pulse += delta
	var s := 1.0 + 0.18 * sin(pulse * 4.0)
	ring.scale = Vector3(s, 1.0, s)


func _build_beacon() -> void:
	var torus := TorusMesh.new()
	torus.inner_radius = 0.13
	torus.outer_radius = 0.15
	torus.rings = 48
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.96, 1.0, 0.36, 0.85)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.no_depth_test = true
	torus.material = mat
	ring.mesh = torus
	ring.layers = MARKER_LAYER
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ring.position = Vector3.UP * 0.01
	beacon.add_child(ring)
	beacon.name = "ReportBeacon"
	beacon.visible = false
	world.add_child(beacon)


# ------------------------------------------------------------------ helpers
func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.11, 0.09, 0.97)
	style.set_corner_radius_all(10)
	style.set_content_margin_all(20)
	style.border_color = Color(0.5, 0.62, 0.3, 0.6)
	style.set_border_width_all(1)
	return style


func _heading(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", Color(0.75, 0.86, 0.6))
	return label


func _stat(grid: GridContainer, name: String, value: String, color := Color.WHITE) -> void:
	var key := Label.new()
	key.text = name
	key.add_theme_color_override("font_color", Color(0.6, 0.66, 0.56))
	grid.add_child(key)
	var val := Label.new()
	val.text = value
	val.add_theme_font_size_override("font_size", 18)
	val.add_theme_color_override("font_color", color)
	grid.add_child(val)


func _cell(grid: GridContainer, text: String, color := Color.WHITE) -> void:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", color)
	grid.add_child(label)


func _button(text: String, primary := false) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	if primary:
		b.add_theme_color_override("font_color", Color("#d4ff86"))
	return b


## Report minimap: zones plus numbered finds coloured by the user's verdict. Click a find to inspect it.
class ReportMap extends ZoneMap:
	var report: SurveyReport

	func frame_finds(list: Array[Dictionary]) -> void:
		var p: Vector3 = list[0].position
		var r := Rect2(Vector2(p.x, p.z), Vector2.ZERO)
		for f in list:
			var q: Vector3 = f.position
			r = r.expand(Vector2(q.x, q.z))
		var side := maxf(r.size.x, r.size.y) + 12.0
		view = Rect2(r.get_center() - Vector2.ONE * side * 0.5, Vector2.ONE * side)
		queue_redraw()

	func _draw() -> void:
		super()
		if report == null:
			return
		var font := get_theme_default_font()
		for i in report.finds.size():
			var q: Vector3 = report.finds[i].position
			var at := to_map(Vector2(q.x, q.z))
			var color: Color = VERDICT_COLORS[report.verdicts[i]]
			if i == report.current:
				draw_arc(at, 8.0, 0.0, TAU, 24, Color.WHITE, 2.0)
			draw_circle(at, 4.0, color)
			draw_string_outline(font, at + Vector2(6, -4), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, 3, Color(0, 0, 0, 0.85))
			draw_string(font, at + Vector2(6, -4), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color.WHITE)

	func _gui_input(event: InputEvent) -> void:
		if report == null or not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
			return
		var best := -1
		var best_d := 14.0
		for i in report.finds.size():
			var q: Vector3 = report.finds[i].position
			var d: float = to_map(Vector2(q.x, q.z)).distance_to(event.position)
			if d < best_d:
				best_d = d
				best = i
		if best >= 0:
			report.inspect(best)
