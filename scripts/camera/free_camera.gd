class_name FreeCamera
extends Camera3D
## Free-fly camera: WASD move, mouse look (right button held, or Tab to capture),
## E/Space up, Q/C down, Shift = fast, Alt = slow, mouse wheel = base speed.
## Presets: 1 ground level, 2 oblique aerial, 3 top-down, 4 wide vista, 5 mushroom close-up,
##          6 stream (dere), 7 rocky area (taşlık), 8 animal trail (patika), 9 pine stand (çamlık),
##          0 poplars along the stream (kavaklık).
## Never goes below terrain + min_clearance.

@export var terrain_path: NodePath
@export var base_speed := 6.0
@export var mouse_sensitivity := 0.0025
@export var min_clearance := 0.12

var terrain: Terrain
var yaw := 0.0
var pitch := 0.0
var captured := false

# name -> [position(x, height-above-ground, z), look_at (x, height-above-ground, z), fov]
const PRESETS := {
	"ground": [Vector3(1.5, 0.35, 3.0), Vector3(-1.0, 0.25, -4.0), 62.0],
	"oblique": [Vector3(-32.0, 24.0, 38.0), Vector3(4.0, 0.0, -6.0), 58.0],
	"topdown": [Vector3(0.0, 45.0, 0.01), Vector3(0.0, 0.0, 0.0), 55.0],
	"vista": [Vector3(-120.0, 14.0, 160.0), Vector3(60.0, 10.0, -120.0), 62.0],
	"closeup": [Vector3(0.0, 0.25, 0.0), Vector3(0.0, 0.0, 0.0), 50.0],
	"stream": [Vector3(19.0, 1.5, 58.0), Vector3(28.0, 0.0, 42.0), 60.0],
	"rocks": [Vector3(-24.0, 2.2, -10.0), Vector3(-41.0, 0.0, -27.0), 62.0],
	"trail": [Vector3(-17.0, 1.7, 9.0), Vector3(8.0, 0.0, 21.0), 60.0],
	"forest": [Vector3(62.0, 1.7, -50.0), Vector3(98.0, 4.0, -76.0), 62.0],
	"poplars": [Vector3(-20.0, 1.8, 160.0), Vector3(-40.0, 7.0, 205.0), 62.0],
}
const PRESET_KEYS := {KEY_1: "ground", KEY_2: "oblique", KEY_3: "topdown", KEY_4: "vista", KEY_5: "closeup", KEY_6: "stream", KEY_7: "rocks", KEY_8: "trail", KEY_9: "forest", KEY_0: "poplars"}


func _ready() -> void:
	terrain = get_node(terrain_path)
	near = 0.02
	far = 9000.0


func _ground(x: float, z: float) -> float:
	return terrain.data.get_height(x, z) if terrain and not terrain.data.heights.is_empty() else 0.0


func apply_preset(name: String, focus := Vector3.INF) -> void:
	var p: Array = PRESETS[name]
	var pos: Vector3 = p[0]
	var tgt: Vector3 = p[1]
	if name == "closeup" and focus != Vector3.INF:
		pos = focus + Vector3(0.24, 0.0, 0.24)
		tgt = focus
		pos.y = _ground(pos.x, pos.z) + 0.18
		tgt.y = focus.y + 0.03
	else:
		pos.y = _ground(pos.x, pos.z) + pos.y
		tgt.y = _ground(tgt.x, tgt.z) + tgt.y
	global_position = pos
	fov = p[2]
	look_at(tgt, Vector3.UP if absf((tgt - pos).normalized().y) < 0.99 else Vector3.FORWARD)
	var e := global_transform.basis.get_euler()
	pitch = e.x
	yaw = e.y


func release_mouse() -> void:
	captured = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if not is_current():
		return
	if event is InputEventMouseMotion and (captured or Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)):
		yaw -= event.relative.x * mouse_sensitivity
		pitch = clampf(pitch - event.relative.y * mouse_sensitivity, -1.55, 1.55)
		rotation = Vector3(pitch, yaw, 0.0)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			base_speed = minf(base_speed * 1.2, 200.0)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			base_speed = maxf(base_speed / 1.2, 0.2)
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_TAB:
			captured = not captured
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if captured else Input.MOUSE_MODE_VISIBLE
		elif event.keycode == KEY_ESCAPE and captured:
			release_mouse()
		elif PRESET_KEYS.has(event.keycode):
			apply_preset(PRESET_KEYS[event.keycode])


func _process(delta: float) -> void:
	if not is_current():
		return
	var dir := Vector3.ZERO
	var b := global_transform.basis
	if Input.is_key_pressed(KEY_W): dir -= b.z
	if Input.is_key_pressed(KEY_S): dir += b.z
	if Input.is_key_pressed(KEY_A): dir -= b.x
	if Input.is_key_pressed(KEY_D): dir += b.x
	if Input.is_key_pressed(KEY_E) or Input.is_key_pressed(KEY_SPACE): dir += Vector3.UP
	if Input.is_key_pressed(KEY_Q) or Input.is_key_pressed(KEY_C): dir -= Vector3.UP
	var speed := base_speed
	if Input.is_key_pressed(KEY_SHIFT): speed *= 5.0
	if Input.is_key_pressed(KEY_ALT): speed *= 0.15
	if dir != Vector3.ZERO:
		global_position += dir.normalized() * speed * delta
	_clamp_above_ground()


func _clamp_above_ground() -> void:
	var p := global_position
	var g := _ground(p.x, p.z) + min_clearance
	if p.y < g:
		p.y = g
		global_position = p
