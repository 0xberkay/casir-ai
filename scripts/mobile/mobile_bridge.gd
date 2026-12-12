extends Node
## LAN companion bridge: the Android app connects over TCP (default 4242),
## receives length-prefixed JSON (4-byte big-endian length + UTF-8 payload):
## terrain map once per client, then live status, JPEG camera frames and
## confirmed mushroom finds. The phone picks the frame source:
## "survey" = drone capture camera with YOLO boxes, "main" = whatever camera is
## live in the Godot window (free camera / drone onboard / chase, F6).

const DEFAULT_PORT := 4242
const FRAME_INTERVAL := 0.2
const MAIN_FRAME_WIDTH := 960
const HEARTBEAT_INTERVAL := 3.0

var port := DEFAULT_PORT
var server := TCPServer.new()
var clients: Array[StreamPeerTCP] = []
var terrain_data: TerrainData
var survey: Node
var seq := 0
var frame_wait := 0.0
var terrain_png: PackedByteArray
var camera_source := "survey"
var heartbeat_wait := 0.0
var _incoming := {}  # client instance id -> {"buf": PackedByteArray, "need": int}
var _outbox := {}  # client instance id -> PackedByteArray not yet accepted by the socket


func setup(data: TerrainData) -> bool:
	terrain_data = data
	var env_port := OS.get_environment("CASIR_MOBILE_PORT")
	if env_port.is_valid_int():
		port = int(env_port)
	var error := server.listen(port)
	if error != OK:
		push_warning("Mobile bridge port %d açılamadı: %s" % [port, error_string(error)])
		return false
	print("[mobile] bridge dinleniyor: 0.0.0.0:%d" % port)
	return true


func attach_survey(node: Node) -> void:
	if survey == node:
		return
	survey = node
	survey.find_confirmed.connect(_on_find_confirmed)
	survey.find_closeup.connect(_on_find_closeup)
	survey.frame_ready.connect(_on_frame)
	survey.status_changed.connect(_on_status)


func _process(delta: float) -> void:
	frame_wait -= delta
	heartbeat_wait -= delta
	if heartbeat_wait <= 0.0:
		heartbeat_wait = HEARTBEAT_INTERVAL
		if not clients.is_empty():
			_broadcast({"type": "ping", "ts": Time.get_ticks_msec(), "drone": _drone_payload()})
	while server.is_connection_available():
		var client := server.take_connection()
		clients.append(client)
		print("[mobile] istemci bağlandı")
		_send_terrain(client)
		_send_existing_finds(client)
		_send(client, {"type": "status", "message": "Bağlandı · ÇAŞIR-AI yayını hazır", "camera_source": camera_source,
			"confirmed": survey.confirmed_count() if survey and survey.has_method("confirmed_count") else 0,
			"frames": survey.accepted_frames if survey else 0})
	for client in clients.duplicate():
		client.poll()
		if client.get_status() in [StreamPeerTCP.STATUS_NONE, StreamPeerTCP.STATUS_ERROR]:
			clients.erase(client)
			_incoming.erase(client.get_instance_id())
			_outbox.erase(client.get_instance_id())
			print("[mobile] istemci ayrıldı")
		else:
			_flush_client(client)
			_poll_client_input(client)
	# Image must flow as soon as the phone connects: show the Godot window
	# whenever the user picked "main" OR the survey is not running yet
	# (survey frames take over automatically once F11 starts one).
	var survey_active: bool = survey != null and survey.has_method("is_active") and survey.is_active()
	if not clients.is_empty() and frame_wait <= 0.0 and (camera_source == "main" or not survey_active):
		_capture_main()


func _on_frame(image: Image) -> void:
	if camera_source == "survey":
		_emit_frame(image, "survey")


func _emit_frame(image: Image, source: String) -> void:
	if clients.is_empty() or frame_wait > 0.0:
		return
	frame_wait = FRAME_INTERVAL
	var jpeg := image.save_jpg_to_buffer(0.8)
	if jpeg.is_empty():
		return
	seq += 1
	if seq <= 3 or seq % 50 == 0:
		print("[mobile] frame seq=%d source=%s jpeg=%dB clients=%d" % [seq, source, jpeg.size(), clients.size()])
	_broadcast({"type": "frame", "seq": seq, "ts": Time.get_ticks_msec(), "source": source,
		"drone": _drone_payload(), "jpeg_b64": Marshalls.raw_to_base64(jpeg)})


## Drone pose for the phone map marker; empty dict when no survey/drone yet.
func _drone_payload() -> Dictionary:
	if survey == null or survey.drone == null:
		return {}
	var p: Vector3 = survey.drone.global_position
	return {"x": p.x, "y": p.y, "z": p.z, "yaw": survey.drone.global_rotation.y}


## "main" source: capture the Godot window as the user sees it right now
## (whichever camera is current: free camera, drone onboard, or chase).
func _capture_main() -> void:
	var texture := get_viewport().get_texture()
	if texture == null:
		return
	var image := texture.get_image()
	if image == null or image.is_empty():
		return
	if image.get_width() > MAIN_FRAME_WIDTH:
		var h := maxi(1, int(float(image.get_height()) * float(MAIN_FRAME_WIDTH) / float(image.get_width())))
		image.resize(MAIN_FRAME_WIDTH, h, Image.INTERPOLATE_LANCZOS)
	_emit_frame(image, "main")


## Phone -> bridge messages use the same length-prefixed JSON framing.
func _poll_client_input(client: StreamPeerTCP) -> void:
	var id := client.get_instance_id()
	if not _incoming.has(id):
		_incoming[id] = {"buf": PackedByteArray(), "need": -1}
	var entry: Dictionary = _incoming[id]
	var available := client.get_available_bytes()
	if available > 0:
		var result: Array = client.get_data(available)
		if result[0] == OK:
			entry.buf.append_array(result[1])
	while true:
		var buf: PackedByteArray = entry.buf
		if entry.need < 0:
			if buf.size() < 4:
				break
			entry.need = (buf[0] << 24) | (buf[1] << 16) | (buf[2] << 8) | buf[3]
			entry.buf = buf.slice(4)
			if entry.need <= 0 or entry.need > 1048576:
				entry.need = -1
				entry.buf = PackedByteArray()
				break
		if entry.need >= 0 and (entry.buf as PackedByteArray).size() >= entry.need:
			var body: PackedByteArray = (entry.buf as PackedByteArray).slice(0, entry.need)
			entry.buf = (entry.buf as PackedByteArray).slice(entry.need)
			entry.need = -1
			_handle_client_message(client, body.get_string_from_utf8())
			continue
		break
	_incoming[id] = entry


func _handle_client_message(client: StreamPeerTCP, text: String) -> void:
	var msg = JSON.parse_string(text)
	if not msg is Dictionary or msg.get("type") != "select_camera":
		return
	var source: String = msg.get("source", "survey")
	if source in ["survey", "main"]:
		camera_source = source
		frame_wait = 0.0
		print("[mobile] kamera kaynağı: %s" % source)
		_send(client, {"type": "camera_source", "source": source})


## On (re)connect, replay already-confirmed finds so the phone's list/map survive reconnects.
func _send_existing_finds(client: StreamPeerTCP) -> void:
	if survey == null:
		return
	for entry in survey.finds:
		if entry.confirmed:
			var p: Vector3 = entry.position
			_send(client, {"type": "find", "x": p.x, "y": p.y, "z": p.z,
				"confidence": entry.confidence, "zone": entry.zone, "observations": entry.observations})


func _on_find_confirmed(position: Vector3, confidence: float, zone: int, observations: int) -> void:
	_broadcast({"type": "find", "x": position.x, "y": position.y, "z": position.z,
		"confidence": confidence, "zone": zone, "observations": observations})


## The mushroom's own close-up photo, keyed by its position so the phone can
## attach it to the matching find (list thumbnail, tap-to-view, map card).
func _on_find_closeup(position: Vector3, image: Image) -> void:
	if clients.is_empty() or image == null or image.is_empty():
		return
	var thumb := image.duplicate() as Image
	if thumb.get_width() > 720:
		thumb.resize(720, maxi(1, int(float(thumb.get_height()) * 720.0 / float(thumb.get_width()))),
			Image.INTERPOLATE_LANCZOS)
	var jpeg := thumb.save_jpg_to_buffer(0.9)
	if jpeg.is_empty():
		return
	print("[mobile] find_image x=%.2f z=%.2f jpeg=%dB clients=%d" % [position.x, position.z, jpeg.size(), clients.size()])
	_broadcast({"type": "find_image", "x": position.x, "y": position.y, "z": position.z,
		"jpeg_b64": Marshalls.raw_to_base64(jpeg)})


func _on_status(message: String) -> void:
	var confirmed := 0
	var frames := 0
	if survey and survey.has_method("confirmed_count"):
		confirmed = survey.confirmed_count()
		frames = survey.accepted_frames
	_broadcast({"type": "status", "message": message, "confirmed": confirmed, "frames": frames})


func _send_terrain(client: StreamPeerTCP) -> void:
	if terrain_data == null or terrain_data.heights.is_empty():
		return
	if terrain_png.is_empty():
		terrain_png = ZoneMap.build_image(terrain_data).save_png_to_buffer()
	var size := terrain_data.size_m()
	_send(client, {"type": "terrain", "origin_x": terrain_data.origin.x, "origin_y": terrain_data.origin.y,
		"size_m": size.x, "width_m": terrain_data.width * terrain_data.spacing,
		"depth_m": terrain_data.depth * terrain_data.spacing,
		"png_b64": Marshalls.raw_to_base64(terrain_png)})


func _broadcast(payload: Dictionary) -> void:
	for client in clients:
		_send(client, payload)


## Queueing send: put_data() may accept only part of a large message (terrain
## snapshot, hi-res frame). The remainder stays in the per-client outbox and is
## flushed from _process(), so the length-prefixed stream can never desync.
func _send(client: StreamPeerTCP, payload: Dictionary) -> void:
	var body := JSON.stringify(payload).to_utf8_buffer()
	var header := PackedByteArray([body.size() >> 24 & 0xff, body.size() >> 16 & 0xff,
		body.size() >> 8 & 0xff, body.size() & 0xff])
	var id := client.get_instance_id()
	var queued: PackedByteArray = _outbox.get(id, PackedByteArray())
	queued.append_array(header)
	queued.append_array(body)
	_outbox[id] = queued


func _flush_client(client: StreamPeerTCP) -> void:
	var id := client.get_instance_id()
	var queued: PackedByteArray = _outbox.get(id, PackedByteArray())
	if queued.is_empty():
		return
	# put_data() returns an Error code, NOT a byte count — put_partial_data()
	# is the one returning [error, bytes_sent]. (The put_data mix-up resent
	# the whole queue every frame: terrain+finds flooded the phone.)
	var result: Array = client.put_partial_data(queued)
	var error: int = result[0]
	var sent: int = result[1]
	if error != OK:
		_outbox[id] = PackedByteArray()
		client.disconnect_from_host()
	elif sent >= queued.size():
		_outbox[id] = PackedByteArray()
	elif sent > 0:
		_outbox[id] = queued.slice(sent)
