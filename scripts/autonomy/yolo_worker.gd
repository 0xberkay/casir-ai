extends Node

signal ready_to_detect
signal result_available(detections: Array, inference_ms: float)
signal failed(message: String)

## Two-class model (0 mushroom = çaşır, 1 other_mushroom) is preferred when it has been trained.
const WEIGHTS_2CLS := "res://models/mushroom-yolo26-2cls/weights/best.npz"
const WEIGHTS := "res://models/mushroom-yolo26/weights/best.npz"
## Close-range species classifier (tools/train_species_mlx.py), used by the MLX server.
const SPECIES_WEIGHTS := "res://models/species-mlx/best.safetensors"
const PYTORCH_WEIGHTS := "res://models/mushroom-yolo26/weights/best.pt"
const LEGACY_WEIGHTS := "res://models/mushroom-yolo/weights/best.pt"
const MLX_SCRIPT := "res://tools/serve_mushroom_mlx.py"
const PYTORCH_SCRIPT := "res://tools/serve_mushroom_yolo.py"
const VENV_PYTHON := "res://.venv-mlx/bin/python"
const STARTUP_LIMIT := 45.0

var request := HTTPRequest.new()
var pid := -1
var ready_path := ""
var port := 0
var startup_time := 0.0
var in_flight := false


func _ready() -> void:
	add_child(request)
	request.timeout = 12.0
	request.body_size_limit = 65536
	request.request_completed.connect(_on_result)
	set_process(false)


func launch(model_path := "", script_path := "", python_path := "") -> bool:
	if pid > 0:
		return false
	var script := script_path if not script_path.is_empty() else OS.get_environment("CASIR_YOLO_SCRIPT")
	var weights := model_path if not model_path.is_empty() else OS.get_environment("CASIR_YOLO_WEIGHTS")
	if weights.is_empty():
		weights = ProjectSettings.globalize_path(WEIGHTS_2CLS)
		if not FileAccess.file_exists(weights):
			weights = ProjectSettings.globalize_path(WEIGHTS)
		if script.is_empty() and not FileAccess.file_exists(weights):
			weights = ProjectSettings.globalize_path(PYTORCH_WEIGHTS)
			if not FileAccess.file_exists(weights):
				weights = ProjectSettings.globalize_path(LEGACY_WEIGHTS)
	if not FileAccess.file_exists(weights):
		failed.emit("Eğitilmiş YOLO ağırlığı bulunamadı.")
		return false
	ready_path = ProjectSettings.globalize_path("user://yolo-%d-%d.json" % [OS.get_process_id(), Time.get_ticks_usec()])
	if script.is_empty():
		script = ProjectSettings.globalize_path(MLX_SCRIPT if weights.get_extension().to_lower() == "npz" else PYTORCH_SCRIPT)
	var args := PackedStringArray([script, "--weights", weights,
		"--ready", ready_path, "--parent", str(OS.get_process_id())])
	var species := ProjectSettings.globalize_path(SPECIES_WEIGHTS)
	if script.get_file() == MLX_SCRIPT.get_file() and FileAccess.file_exists(species):
		args.append_array(["--species", species])
	var python := python_path if not model_path.is_empty() else OS.get_environment("CASIR_YOLO_PYTHON")
	if python.is_empty() and FileAccess.file_exists(ProjectSettings.globalize_path(VENV_PYTHON)):
		python = ProjectSettings.globalize_path(VENV_PYTHON)
	if python.is_empty():
		python = "python3" if OS.get_name() == "Windows" else "/usr/bin/env"
		if python == "/usr/bin/env":
			args.insert(0, "python3")
	pid = OS.create_process(python, args)
	if pid <= 0:
		failed.emit("YOLO işlemi başlatılamadı.")
		return false
	startup_time = 0.0
	set_process(true)
	return true


func _process(delta: float) -> void:
	if port != 0:
		if not OS.is_process_running(pid):
			_report_error("YOLO işlemi kapandı.")
		return
	startup_time += delta
	if FileAccess.file_exists(ready_path):
		var metadata: Variant = JSON.parse_string(FileAccess.get_file_as_string(ready_path))
		if metadata is not Dictionary or not metadata.has("port"):
			_report_error("YOLO yüklenemedi. " + str(metadata.get("error", "") if metadata is Dictionary else ""))
			return
		port = int(metadata.port)
		ready_to_detect.emit()
	elif startup_time >= STARTUP_LIMIT or not OS.is_process_running(pid):
		_report_error("YOLO işlemi hazır olmadı. Python ortamını ve CASIR_YOLO_PYTHON değerini kontrol edin.")


func predict(frame: Image) -> bool:
	if port <= 0 or in_flight:
		return false
	var jpeg := frame.save_jpg_to_buffer(0.96)
	var error := request.request_raw("http://127.0.0.1:%d/detect" % port,
		["Content-Type: image/jpeg"], HTTPClient.METHOD_POST, jpeg)
	in_flight = error == OK
	if not in_flight:
		_report_error("YOLO'ya görüntü gönderilemedi.")
	return in_flight


func _on_result(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	in_flight = false
	if port == 0:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_report_error("YOLO çıkarımı tamamlanamadı.")
		return
	var response: Variant = JSON.parse_string(body.get_string_from_utf8())
	if response is not Dictionary or not response.get("detections") is Array:
		_report_error("YOLO geçersiz sonuç döndürdü.")
		return
	result_available.emit(response.detections, float(response.get("inference_ms", 0.0)))


func _report_error(message: String) -> void:
	stop()
	failed.emit(message)


func stop() -> void:
	set_process(false)
	port = 0
	in_flight = false
	request.cancel_request()
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	pid = -1
	if not ready_path.is_empty():
		DirAccess.remove_absolute(ready_path)
		DirAccess.remove_absolute(ready_path.get_basename() + ".part")
		ready_path = ""


func _exit_tree() -> void:
	stop()
