class_name SurveyDrone
extends Node3D

signal survey_obstacle

enum FlightState { PARKED, IDLE, TAKING_OFF, FLYING, LANDING }

const DIRECTIONS := {
	KEY_RIGHT: &"MoveRight",
	KEY_LEFT: &"MoveLeft",
	KEY_UP: &"MoveUp",
	KEY_DOWN: &"MoveDown",
}
const DIRECTION_BLEND_SECONDS := 0.08
const DIRECTION_PLAYBACK_SPEED := 1.5
const CHASE_CAMERA_CLEARANCE := 0.25
const MIN_FLIGHT_CLEARANCE := 0.22
const PARKED_CLEARANCE := 0.06
const TAKEOFF_CLEARANCE := 1.1
const VERTICAL_SPEED := 1.8
const AIRFRAME_LAYER := 8
const SURVEY_HEIGHT := 1.12
const SURVEY_SPEED := 1.85
const SURVEY_RADIUS := 0.24
const ACCELERATION := 12.0
const BRAKING := 15.0
const MAX_PITCH := deg_to_rad(10.0)
const STRAFE_ROLL := deg_to_rad(16.0)
const ACCELERATION_ROLL := deg_to_rad(24.0)
const MAX_ROLL := deg_to_rad(32.0)
const ROLL_RESPONSE := 14.0
const TURN_SPEED := deg_to_rad(95.0)
const TURN_ACCELERATION := deg_to_rad(560.0)
const IDLE_ROTOR_POWER := 0.45
const ROTOR_SPEED := TAU * 8.0
const ROTOR_DIRECTIONS := [1, -1, -1, 1]
const ROTOR_DIAMETER := 0.164
const ROTOR_BLUR_POWER := 0.65
const ROTOR_BLUR_SHADER := preload("res://shaders/drone_rotor_blur.gdshader")

@export var terrain: Terrain
@export_range(0.5, 10.0, 0.1) var flight_speed := 3.0

@onready var animations: AnimationPlayer = $Model/AnimationPlayer
@onready var onboard_camera: Camera3D = $OnboardCamera
@onready var chase_camera: Camera3D = $ChaseCamera
@onready var flight: Node3D = $Model/Flight
@onready var airframe: Node3D = $Model/Flight/Airframe
@onready var model: Node3D = $Model
@onready var rotor_audio: AudioStreamPlayer3D = $RotorAudio
@onready var chase_offset: Vector3 = chase_camera.position
@onready var rotors: Array[Node3D] = [
	$"Model/Flight/Airframe/Motor 1 rotor", $"Model/Flight/Airframe/Motor 2 rotor",
	$"Model/Flight/Airframe/Motor 3 rotor", $"Model/Flight/Airframe/Motor 4 rotor",
]
var local_velocity := Vector3.ZERO
var turn_rate := 0.0
var flight_state := FlightState.PARKED
var rotor_power := 0.0
var shutdown_after_landing := false
var rotor_blurs: Array[MeshInstance3D] = []
var rotor_blades: Array[Node3D] = []
var rotor_blur_visible := false
var survey_controlled := false
var survey_target := Vector2.ZERO
## Height above ground and ground speed the autonomous survey asks for.
var survey_altitude := SURVEY_HEIGHT
var survey_speed := SURVEY_SPEED
var survey_shape := SphereShape3D.new()


func _ready() -> void:
	onboard_camera.reparent(airframe.get_node("Camera gimbal"), false)
	if terrain == null:
		animations.get_animation(&"Hover").loop_mode = Animation.LOOP_LINEAR
		animations.animation_finished.connect(_resume_hover)
		animations.play(&"Hover")
	else:
		_prepare_rotor_blurs()
		for geometry: GeometryInstance3D in model.find_children("*", "GeometryInstance3D", true, false):
			geometry.layers = AIRFRAME_LAYER
		survey_shape.radius = SURVEY_RADIUS


func _process(delta: float) -> void:
	if terrain != null and delta > 0.0:
		_spin_rotors(delta)
		match flight_state:
			FlightState.TAKING_OFF:
				if rotor_power >= IDLE_ROTOR_POWER and _approach_clearance(TAKEOFF_CLEARANCE, 1.45, delta):
					flight_state = FlightState.FLYING
			FlightState.FLYING:
				if survey_controlled:
					_fly_survey(delta)
				else:
					_fly(delta)
			FlightState.LANDING:
				_fly(delta, false)
				if _approach_clearance(PARKED_CLEARANCE, 0.85, delta):
					flight_state = FlightState.PARKED if shutdown_after_landing else FlightState.IDLE
					shutdown_after_landing = false
					local_velocity = Vector3.ZERO
					turn_rate = 0.0
					model.rotation = Vector3.ZERO
	if chase_camera.is_current():
		_update_chase_camera()


func activate_chase_camera() -> void:
	_update_chase_camera()
	chase_camera.make_current()


func park_at(at: Vector3) -> void:
	at.y = terrain.data.get_height(at.x, at.z) + PARKED_CLEARANCE
	global_position = at


func spawn_airborne(clearance: float) -> void:
	var at := global_position
	at.y = terrain.data.get_height(at.x, at.z) + clearance
	global_position = at
	flight_state = FlightState.FLYING
	rotor_power = 1.0


## Instantly move to a world (x, z), keeping the current height above ground
## (parked/idle drones land on the spot, flying ones stay airborne there).
## Returns false outside the terrain. Drops survey control.
func teleport_to(at: Vector2) -> bool:
	if terrain == null or not terrain.data.contains(at.x, at.y):
		return false
	var clearance := maxf(global_position.y - terrain.data.get_height(global_position.x, global_position.z), PARKED_CLEARANCE)
	survey_controlled = false
	survey_target = at
	local_velocity = Vector3.ZERO
	turn_rate = 0.0
	model.rotation = Vector3.ZERO
	global_position = Vector3(at.x, terrain.data.get_height(at.x, at.y) + clearance, at.y)
	return true


func start_survey() -> bool:
	if terrain == null or flight_state == FlightState.LANDING or flight_state == FlightState.TAKING_OFF:
		return false
	survey_controlled = true
	local_velocity = Vector3.ZERO
	turn_rate = 0.0
	model.rotation = Vector3.ZERO
	survey_target = Vector2(global_position.x, global_position.z)
	survey_altitude = SURVEY_HEIGHT
	survey_speed = SURVEY_SPEED
	if flight_state != FlightState.FLYING:
		flight_state = FlightState.TAKING_OFF
	return true


func land_survey() -> void:
	if not survey_controlled:
		return
	survey_controlled = false
	local_velocity = Vector3.ZERO
	turn_rate = 0.0
	shutdown_after_landing = true
	flight_state = FlightState.LANDING


func _fly_survey(delta: float) -> void:
	var current := global_position
	var point := Vector2(current.x, current.z)
	var height := current.y - terrain.data.get_height(point.x, point.y)
	# climb before moving sideways when a higher leg starts (clears trees and boulders)
	var climbing := survey_altitude > SURVEY_HEIGHT + 0.5 and height < survey_altitude - 0.6
	var step := 0.0 if climbing else survey_speed * delta
	var next := point.move_toward(survey_target, step)
	if not terrain.data.contains(next.x, next.y):
		survey_obstacle.emit()
		return
	var ground := terrain.data.get_height(next.x, next.y)
	var vertical := VERTICAL_SPEED * (2.0 if absf(height - survey_altitude) > 2.0 else 1.0)
	var next_y := move_toward(current.y, ground + survey_altitude, vertical * delta)
	next_y = maxf(next_y, ground + MIN_FLIGHT_CLEARANCE)
	var destination := Vector3(next.x, next_y, next.y)
	var motion := destination - current
	if not motion.is_zero_approx():
		var query := PhysicsShapeQueryParameters3D.new()
		query.shape = survey_shape
		query.transform.origin = current
		query.motion = motion
		query.collision_mask = 2
		var travel := terrain.get_world_3d().direct_space_state.cast_motion(query)
		if not travel.is_empty() and travel[0] < 0.999:
			survey_obstacle.emit()
			return
	global_position = destination
	var heading := survey_target - point
	if heading.length_squared() > 0.01:
		rotation.y = rotate_toward(rotation.y, atan2(heading.x, heading.y), TURN_SPEED * delta)


func flight_status() -> String:
	match flight_state:
		FlightState.PARKED: return "Motor kapalı"
		FlightState.IDLE: return "Motor çalışıyor"
		FlightState.TAKING_OFF: return "Kalkıyor"
		FlightState.FLYING: return "Uçuşta"
		FlightState.LANDING: return "İniyor"
	return ""


func _spin_rotors(delta: float) -> void:
	var target_power := 1.0
	if flight_state == FlightState.PARKED:
		target_power = 0.0
	elif flight_state == FlightState.IDLE:
		target_power = IDLE_ROTOR_POWER
	rotor_power = move_toward(rotor_power, target_power, delta * 1.8)
	if rotor_power > 0.0:
		for index in rotors.size():
			rotors[index].rotate_y(ROTOR_DIRECTIONS[index] * ROTOR_SPEED * rotor_power * delta)
	var show_blur := rotor_power >= ROTOR_BLUR_POWER
	if show_blur != rotor_blur_visible:
		rotor_blur_visible = show_blur
		for blur in rotor_blurs:
			blur.visible = show_blur
		for blade in rotor_blades:
			blade.visible = not show_blur
	_update_rotor_audio(rotor_power)


func _prepare_rotor_blurs() -> void:
	var material := ShaderMaterial.new()
	material.shader = ROTOR_BLUR_SHADER
	var disc := PlaneMesh.new()
	disc.size = Vector2.ONE * ROTOR_DIAMETER
	disc.material = material
	for rotor in rotors:
		for part in rotor.get_children():
			if String(part.name).contains(" blade "):
				rotor_blades.append(part)
		var blur := MeshInstance3D.new()
		blur.name = "RotorBlur"
		blur.mesh = disc
		blur.position.y = 0.003
		blur.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		blur.visible = false
		rotor.add_child(blur)
		rotor_blurs.append(blur)


func _update_rotor_audio(power: float) -> void:
	if power <= 0.0:
		if rotor_audio.playing:
			rotor_audio.stop()
		return
	rotor_audio.pitch_scale = lerpf(0.42, 1.12, power)
	rotor_audio.volume_db = -12.0 + linear_to_db(power)
	if not rotor_audio.playing:
		rotor_audio.play()


func _approach_clearance(clearance: float, speed: float, delta: float) -> bool:
	var p := global_position
	var target := terrain.data.get_height(p.x, p.z) + clearance
	var remaining := absf(target - p.y)
	var step := clampf(remaining * 3.5, 0.16, speed) * delta
	p.y = move_toward(p.y, target, step)
	global_position = p
	return remaining <= step


func _fly(delta: float, accept_input := true) -> void:
	# The model faces local +Z, with its right side on local -X.
	var direction := Vector3.ZERO
	var turn_input := 0
	if accept_input:
		direction.x = int(Input.is_key_pressed(KEY_LEFT)) - int(Input.is_key_pressed(KEY_RIGHT))
		direction.y = int(Input.is_key_pressed(KEY_UP)) - int(Input.is_key_pressed(KEY_DOWN))
		if onboard_camera.is_current() or chase_camera.is_current():
			direction.z = int(Input.is_key_pressed(KEY_W)) - int(Input.is_key_pressed(KEY_S))
			turn_input = int(Input.is_key_pressed(KEY_A)) - int(Input.is_key_pressed(KEY_D))

	_turn(turn_input, delta)
	var target_velocity := direction.limit_length() * Vector3(flight_speed, VERTICAL_SPEED, flight_speed)
	var rate := BRAKING if direction.is_zero_approx() else ACCELERATION
	var previous_velocity := local_velocity
	local_velocity = previous_velocity.move_toward(target_velocity, rate * delta)
	_update_airframe_tilt(previous_velocity, delta)
	if previous_velocity.is_zero_approx() and local_velocity.is_zero_approx():
		return

	var current := global_position
	var travel := (previous_velocity + local_velocity) * (0.5 * delta)
	var next := current + global_basis * travel
	var ground := terrain.data
	if not ground.contains(next.x, next.z):
		next.x = current.x
		next.z = current.z
	var next_ground := ground.get_height(next.x, next.z)
	next.y += next_ground - ground.get_height(current.x, current.z)
	var floor_height := next_ground + (MIN_FLIGHT_CLEARANCE if accept_input else PARKED_CLEARANCE)
	if next.y < floor_height:
		next.y = floor_height
		local_velocity.y = maxf(local_velocity.y, 0.0)
	global_position = next


func _turn(turn_input: int, delta: float) -> void:
	var previous_rate := turn_rate
	turn_rate = move_toward(turn_rate, turn_input * TURN_SPEED, TURN_ACCELERATION * delta)
	var angle := (previous_rate + turn_rate) * (0.5 * delta)
	if is_zero_approx(angle):
		return
	rotate_y(angle)
	# Preserve world-space momentum as the drone changes heading.
	local_velocity = local_velocity.rotated(Vector3.UP, -angle)


func _update_airframe_tilt(previous_velocity: Vector3, delta: float) -> void:
	model.rotation.x = MAX_PITCH * local_velocity.z / flight_speed
	var lateral_acceleration := (local_velocity.x - previous_velocity.x) / delta
	# Acceleration into the strafe banks the drone. Braking banks it the other way.
	var roll := -STRAFE_ROLL * local_velocity.x / flight_speed
	roll -= ACCELERATION_ROLL * clampf(lateral_acceleration / ACCELERATION, -1.0, 1.0)
	model.rotation.z = lerp_angle(model.rotation.z, clampf(roll, -MAX_ROLL, MAX_ROLL), 1.0 - exp(-ROLL_RESPONSE * delta))


func _update_chase_camera() -> void:
	var offset := chase_offset
	if terrain != null:
		var at := global_position
		var clearance := at.y - terrain.data.get_height(at.x, at.z)
		offset.y += 2.5 * smoothstep(8.0, 22.0, clearance)
	var camera_position := global_transform * offset
	if terrain != null:
		var floor_height := terrain.data.get_height(camera_position.x, camera_position.z)
		camera_position.y = maxf(camera_position.y, floor_height + CHASE_CAMERA_CLEARANCE)
	chase_camera.global_position = camera_position
	var target := flight.global_position + global_basis.z * 0.24
	chase_camera.look_at(target)


func _unhandled_key_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if terrain != null:
		match key.keycode:
			KEY_F2:
				survey_controlled = false
				_toggle_motors()
			KEY_R:
				survey_controlled = false
				_request_takeoff_or_landing()
			_:
				return
		get_viewport().set_input_as_handled()
		return
	if not DIRECTIONS.has(key.keycode):
		return
	var clip: StringName = DIRECTIONS[key.keycode]
	if animations.current_animation != clip:
		animations.play(clip, DIRECTION_BLEND_SECONDS, DIRECTION_PLAYBACK_SPEED)
		animations.advance(0.0)
	get_viewport().set_input_as_handled()


func _toggle_motors() -> void:
	match flight_state:
		FlightState.PARKED:
			flight_state = FlightState.IDLE
		FlightState.IDLE:
			flight_state = FlightState.PARKED
		FlightState.TAKING_OFF, FlightState.FLYING, FlightState.LANDING:
			shutdown_after_landing = true
			flight_state = FlightState.LANDING


func _request_takeoff_or_landing() -> void:
	match flight_state:
		FlightState.IDLE:
			flight_state = FlightState.TAKING_OFF
		FlightState.TAKING_OFF, FlightState.FLYING:
			flight_state = FlightState.LANDING


func _resume_hover(_finished_clip: StringName) -> void:
	animations.play(&"Hover", DIRECTION_BLEND_SECONDS)
