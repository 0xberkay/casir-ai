class_name ZoneMap
extends Control
## Top-down map of the field: terrain colors, çaşır zones, survey path, drone and finds.
## Used both in the start-up window (whole map preview) and as the in-game minimap.

signal world_clicked(world: Vector2)

const STATE_COLORS := {
	"plan": Color("#ffb347"), "bekliyor": Color("#ffb347"), "inceleniyor": Color("#59d8ff"),
	"taranıyor": Color("#59d8ff"), "tamam": Color("#8cff6a"), "atlandı": Color("#ff5d6c"),
}

static var _cached_texture: ImageTexture

var data: TerrainData
var zones: Array[Dictionary] = []
var survey: Node            # MushroomSurvey (optional)
var drone: Node3D           # optional
var fit_to_zones := false   # minimap: zoom to the zones + home instead of the whole map
var view := Rect2()         # world rect (x, z) shown
var overview := Rect2()     # fitted view of all zones
## Minimap: while a zone is being searched, zoom to this many metres around the drone.
var follow_side := 46.0


func setup(terrain_data: TerrainData) -> void:
	data = terrain_data
	if _cached_texture == null:
		_cached_texture = ImageTexture.create_from_image(build_image(data))
	view = Rect2(data.origin, data.size_m())
	queue_redraw()


func set_zones(list: Array[Dictionary]) -> void:
	zones = list
	if fit_to_zones and not zones.is_empty():
		var r := FieldZones.bounds(zones[0])
		for z in zones:
			r = r.merge(FieldZones.bounds(z))
		if drone:
			r = r.expand(Vector2(drone.global_position.x, drone.global_position.z))
		var side := maxf(r.size.x, r.size.y) + 16.0
		view = Rect2(r.get_center() - Vector2.ONE * side * 0.5, Vector2.ONE * side)
		overview = view
	queue_redraw()


func _process(_delta: float) -> void:
	if not is_visible_in_tree() or not (drone or survey) or Engine.get_process_frames() % 6 != 0:
		return
	if fit_to_zones and drone and overview.has_area():
		var zoomed: bool = survey != null and survey.is_active() and survey.current_zone >= 0
		var target := overview
		if zoomed:
			var at := Vector2(drone.global_position.x, drone.global_position.z)
			target = Rect2(at - Vector2.ONE * follow_side * 0.5, Vector2.ONE * follow_side)
		# glide between the zone view and the overview
		view = Rect2(view.position.lerp(target.position, 0.25), view.size.lerp(target.size, 0.25))
	queue_redraw()


static func build_image(d: TerrainData) -> Image:
	var img := Image.create(d.width, d.depth, false, Image.FORMAT_RGB8)
	var lush := Color(0.33, 0.47, 0.2)
	var dry := Color(0.67, 0.6, 0.37)
	var soil := Color(0.46, 0.36, 0.25)
	var gravel := Color(0.56, 0.54, 0.5)
	var water := Color(0.22, 0.42, 0.62)
	var light := Vector3(-0.5, 0.75, -0.45).normalized()
	for j in d.depth:
		for i in d.width:
			var k := (j * d.width + i) * 4
			var w := Vector4(d.surface[k], d.surface[k + 1], d.surface[k + 2], d.surface[k + 3]) / 255.0
			var total := maxf(w.x + w.y + w.z + w.w, 0.01)
			var c := (lush * w.x + dry * w.y + soil * w.z + gravel * w.w) / total
			var hx := d._h(i + 1, j) - d._h(i - 1, j)
			var hz := d._h(i, j + 1) - d._h(i, j - 1)
			var n := Vector3(-hx, 2.0 * d.spacing, -hz).normalized()
			c = c * clampf(0.55 + 0.6 * n.dot(light), 0.45, 1.15)
			if not d.feature.is_empty():
				var rock := d.feature[k] / 255.0
				c = c.lerp(gravel * 0.85, rock * 0.7)
				if d.feature[k + 2] > 120 or (not d.stream_edge.is_empty() and d.stream_edge[j * d.width + i] < 0.0):
					c = water
				c = c.lerp(Color(0.2, 0.3, 0.14), d.feature[k + 3] / 255.0 * 0.6)
			img.set_pixel(i, j, c)
	for t in d.trees:
		var p: Vector3 = t.pos
		var px := Vector2i(roundi((p.x - d.origin.x) / d.spacing), roundi((p.z - d.origin.y) / d.spacing))
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				var q := px + Vector2i(dx, dy)
				if q.x >= 0 and q.y >= 0 and q.x < d.width and q.y < d.depth:
					img.set_pixelv(q, Color(0.12, 0.24, 0.1))
	return img


func _init() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func to_map(p: Vector2) -> Vector2:
	return (p - view.position) / view.size * size


## Inverse of to_map(): control-local pixel -> world (x, z).
func from_map(px: Vector2) -> Vector2:
	if size.x <= 0.0 or size.y <= 0.0 or view.size.x <= 0.0 or view.size.y <= 0.0:
		return Vector2.INF
	return view.position + px / size * view.size


func _gui_input(event: InputEvent) -> void:
	if data == null or not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	var world := from_map(event.position)
	if world.is_finite() and data.contains(world.x, world.y):
		world_clicked.emit(world)
		accept_event()


func _draw() -> void:
	if data == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.05, 0.06, 0.05))
	var full := Rect2(data.origin, data.size_m())
	var tex_src := Rect2((view.position - full.position) / data.spacing, view.size / data.spacing)
	draw_texture_rect_region(_cached_texture, Rect2(Vector2.ZERO, size), tex_src)
	var scale := size.x / view.size.x
	var font := get_theme_default_font()
	var active: Array = survey.zone_info if survey and survey.is_active() else []
	# planned path of the running survey
	if survey and survey.is_active() and not survey.legs.is_empty():
		var prev := to_map(survey.home)
		for i in survey.legs.size():
			var l: Dictionary = survey.legs[i]
			var p := to_map(l.at)
			if i <= survey.leg:
				draw_line(prev, p, Color(1, 1, 1, 0.6), 1.0 if l.kind == "scan" else 1.5, true)
			elif l.kind == "scan":
				draw_line(prev, p, Color(1, 1, 1, 0.14), 1.0, true)
			else:
				draw_dashed_line(prev, p, Color(1, 1, 1, 0.35), 1.2, 5.0)
			prev = p
	for zone in zones:
		var state := "plan"
		if zone.index < active.size():
			state = active[zone.index].state
		var color: Color = STATE_COLORS.get(state, Color.WHITE)
		var outline := PackedVector2Array()
		for k in 41:
			var a := TAU * k / 40.0
			var local := Vector2(cos(a) * float(zone.stretch), sin(a)) * float(zone.radius)
			outline.append(to_map(zone.center + local.rotated(float(zone.angle))))
		var fill := outline.duplicate()
		fill.remove_at(fill.size() - 1)
		draw_colored_polygon(fill, Color(color, 0.16))
		draw_polyline(outline, Color(0, 0, 0, 0.45), 3.5 if state in ["inceleniyor", "taranıyor"] else 2.6, true)
		draw_polyline(outline, color, 2.0 if state in ["inceleniyor", "taranıyor"] else 1.3, true)
		var c := to_map(zone.center)
		var label := str(zone.index + 1)
		var fs := 11 if scale < 3.0 else 13
		var r := fs * 0.75
		draw_circle(c, r, Color(0.05, 0.06, 0.05, 0.85))
		draw_arc(c, r, 0.0, TAU, 20, color, 1.5, true)
		var tw := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		draw_string(font, c + Vector2(-tw * 0.5, fs * 0.36), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	if survey:
		for f: Dictionary in survey.finds:
			if f.confirmed or f.get("other", false):
				var p: Vector3 = f.position
				var fp := to_map(Vector2(p.x, p.z))
				draw_circle(fp, 3.6, Color(0, 0, 0, 0.7))
				# çaşır yellow, non-target species (close-range classification) orange
				draw_circle(fp, 2.6, Color("#f6ff5c") if f.confirmed else Color("#ff9a3c"))
		if survey.is_active():
			_draw_home(to_map(survey.home))
	if drone:
		_draw_drone(to_map(Vector2(drone.global_position.x, drone.global_position.z)))
	_draw_north(font)
	_draw_scale(font)
	if fit_to_zones and overview.has_area():
		var following := view.size.x < overview.size.x * 0.8
		_draw_chip(font, Vector2(6, 6), "TAKİP" if following else "GENEL",
			Color("#59d8ff") if following else Color(1, 1, 1, 0.7))
	draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.18), false, 1.0)


func _draw_home(h: Vector2) -> void:
	draw_circle(h, 6.0, Color(0, 0, 0, 0.55))
	draw_arc(h, 6.0, 0.0, TAU, 20, Color.WHITE, 1.4, true)
	draw_string(get_theme_default_font(), h + Vector2(-3.4, 3.6), "H", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color.WHITE)


func _draw_drone(d: Vector2) -> void:
	var yaw := drone.global_rotation.y
	var fwd := Vector2(sin(yaw), cos(yaw))
	var side := Vector2(-fwd.y, fwd.x)
	# soft view cone
	var cone := PackedVector2Array([d, d + (fwd * 1.0 + side * 0.55) * 26.0, d + (fwd * 1.0 - side * 0.55) * 26.0])
	draw_colored_polygon(cone, Color(1.0, 0.31, 0.6, 0.18))
	# arrow head with dark outline
	var tip := d + fwd * 9.0
	var arrow := PackedVector2Array([tip, d - fwd * 5.0 + side * 6.0, d - fwd * 2.0, d - fwd * 5.0 - side * 6.0])
	var outline := arrow.duplicate()
	outline.append(tip)
	draw_polyline(outline, Color(0, 0, 0, 0.75), 3.0, true)
	draw_colored_polygon(arrow, Color("#ff4f9a"))
	draw_polyline(outline, Color.WHITE, 1.0, true)


func _draw_north(font: Font) -> void:
	var c := Vector2(size.x - 15, 15)
	draw_circle(c, 10.0, Color(0, 0, 0, 0.55))
	draw_arc(c, 10.0, 0.0, TAU, 24, Color(1, 1, 1, 0.35), 1.0, true)
	draw_colored_polygon(PackedVector2Array([c + Vector2(0, -8), c + Vector2(3.5, -2), c + Vector2(-3.5, -2)]), Color("#ff5d6c"))
	draw_string(font, c + Vector2(-3.6, 7.5), "K", HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color.WHITE)


## Scale bar in the bottom-left corner with a round length (5, 10, 20, 50... m).
func _draw_scale(font: Font) -> void:
	var px_per_m := size.x / view.size.x
	if px_per_m <= 0.0:
		return
	var metres := 1.0
	for step: float in [1.0, 2.0, 5.0, 10.0, 20.0, 25.0, 50.0, 100.0, 200.0, 250.0, 500.0, 1000.0]:
		if step * px_per_m <= size.x * 0.28:
			metres = step
	var w := metres * px_per_m
	var o := Vector2(8, size.y - 9)
	draw_rect(Rect2(o + Vector2(-4, -15), Vector2(w + 8, 19)), Color(0, 0, 0, 0.5))
	draw_line(o, o + Vector2(w, 0), Color.WHITE, 2.0)
	draw_line(o + Vector2(0, -4), o + Vector2(0, 1), Color.WHITE, 1.5)
	draw_line(o + Vector2(w, -4), o + Vector2(w, 1), Color.WHITE, 1.5)
	draw_string(font, o + Vector2(0, -5), "%d m" % metres, HORIZONTAL_ALIGNMENT_CENTER, w, 10, Color.WHITE)


func _draw_chip(font: Font, at: Vector2, text: String, color: Color) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x + 12.0
	var r := Rect2(at, Vector2(w, 16))
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0, 0, 0, 0.6)
	box.border_color = Color(color, 0.8)
	box.set_border_width_all(1)
	box.set_corner_radius_all(8)
	draw_style_box(box, r)
	draw_string(font, at + Vector2(6, 12), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, color)
