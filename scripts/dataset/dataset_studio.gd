extends Control

signal return_requested

@export var in_simulation := false

const DatasetJob := preload("res://scripts/dataset/dataset_job.gd")

var worker := DatasetJob.new()
var inputs := {}
var destination: LineEdit
var start_button: Button
var stop_button: Button
var browse_button: Button
var progress_bar: ProgressBar
var status: Label
var preview_panel: TextureRect
var folder_picker: FileDialog
var cli := {}
var return_button: Button
var returning := false


func _ready() -> void:
	add_child(worker)
	_build_panel()
	worker.progress.connect(_progress)
	worker.preview.connect(_preview)
	worker.finished.connect(_finished)
	if in_simulation:
		return
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--") and "=" in argument:
			cli[argument.get_slice("=", 0).trim_prefix("--")] = argument.substr(argument.find("=") + 1)
	if cli.has("dataset-output"):
		destination.text = cli["dataset-output"]
		for key: String in inputs:
			var option := "dataset-" + key.replace("_", "-")
			if cli.has(option):
				inputs[key].value = float(cli[option])
		_start.call_deferred()


func _build_panel() -> void:
	var background := ColorRect.new()
	background.color = Color("#161d23")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	add_child(margin)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 14)
	margin.add_child(outer)
	var header := HBoxContainer.new()
	outer.add_child(header)
	var title := Label.new()
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text = "Dataset Studio"
	title.add_theme_color_override("font_color", Color("#d3efbb"))
	title.add_theme_font_size_override("font_size", 32)
	header.add_child(title)
	if in_simulation:
		return_button = Button.new()
		return_button.text = "Simülasyona dön"
		return_button.pressed.connect(_request_return)
		header.add_child(return_button)

	var columns := HBoxContainer.new()
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns.add_theme_constant_override("separation", 24)
	outer.add_child(columns)
	var controls := VBoxContainer.new()
	controls.custom_minimum_size.x = 340
	controls.add_theme_constant_override("separation", 8)
	columns.add_child(controls)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 18)
	grid.add_theme_constant_override("v_separation", 5)
	controls.add_child(grid)
	var defaults := DatasetJob.defaults()
	_field(grid, defaults, "count", "Görüntü sayısı", 1, DatasetJob.MAX_SAMPLES, 1)
	_field(grid, defaults, "seed", "Seed", 0, 999999999, 1)
	_field(grid, defaults, "width", "Genişlik (px)", 128, 1920, 1)
	_field(grid, defaults, "height", "Yükseklik (px)", 128, 1920, 1)
	_field(grid, defaults, "height_min", "Kamera alt sınırı (m)", 0.2, 8, 0.01)
	_field(grid, defaults, "height_max", "Kamera üst sınırı (m)", 0.2, 8, 0.01)
	_field(grid, defaults, "tilt_min", "En düşük eğim (°)", 15, 89, 0.5)
	_field(grid, defaults, "tilt_max", "En yüksek eğim (°)", 15, 89, 0.5)
	_field(grid, defaults, "density_min", "En düşük bitki yoğunluğu", 0, 2, 0.01)
	_field(grid, defaults, "density_max", "En yüksek bitki yoğunluğu", 0, 2, 0.01)

	var summary := Label.new()
	summary.text = "%25 negatif  ·  %80 eğitim  ·  %10 doğrulama  ·  %10 test"
	summary.add_theme_font_size_override("font_size", 13)
	controls.add_child(summary)
	var path_row := HBoxContainer.new()
	controls.add_child(path_row)
	destination = LineEdit.new()
	destination.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	destination.placeholder_text = "Çıktı klasörü"
	destination.text = ProjectSettings.globalize_path("user://datasets/dataset_100")
	path_row.add_child(destination)
	browse_button = Button.new()
	browse_button.text = "Seç"
	browse_button.pressed.connect(func(): folder_picker.popup_centered_ratio(0.65))
	path_row.add_child(browse_button)
	folder_picker = FileDialog.new()
	folder_picker.access = FileDialog.ACCESS_FILESYSTEM
	folder_picker.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	folder_picker.dir_selected.connect(func(path: String): destination.text = path)
	add_child(folder_picker)

	var actions := HBoxContainer.new()
	controls.add_child(actions)
	start_button = Button.new()
	start_button.text = "Başlat / Devam et"
	start_button.pressed.connect(_start)
	actions.add_child(start_button)
	stop_button = Button.new()
	stop_button.text = "Duraklat"
	stop_button.disabled = true
	stop_button.pressed.connect(_pause)
	actions.add_child(stop_button)

	var preview_frame := PanelContainer.new()
	preview_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.add_child(preview_frame)
	preview_panel = TextureRect.new()
	preview_panel.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	preview_panel.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	preview_frame.add_child(preview_panel)
	progress_bar = ProgressBar.new()
	outer.add_child(progress_bar)
	status = Label.new()
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status.text = "Çıktı klasörünü ve üretim ayarlarını seçin."
	outer.add_child(status)


func _unhandled_key_input(event: InputEvent) -> void:
	if in_simulation and is_visible_in_tree() and event.is_pressed() and not event.is_echo():
		if event is InputEventKey and event.keycode == KEY_ESCAPE:
			get_viewport().set_input_as_handled()
			_request_return()


func _pause() -> void:
	worker.stop()
	stop_button.disabled = true
	status.text = "Duraklatılıyor…"


func _request_return() -> void:
	if worker.running:
		returning = true
		return_button.disabled = true
		_pause()
	else:
		return_requested.emit()


func release_capture_world() -> void:
	worker.release_world()


func _field(grid: GridContainer, defaults: Dictionary, key: String, caption: String, low: float, high: float, step: float) -> void:
	var label := Label.new()
	label.text = caption
	grid.add_child(label)
	var input := SpinBox.new()
	input.min_value = low
	input.max_value = high
	input.step = step
	input.value = defaults[key]
	input.custom_minimum_size.x = 110
	grid.add_child(input)
	inputs[key] = input


func _start() -> void:
	var config := {}
	for key: String in inputs:
		config[key] = inputs[key].value
		if key in ["count", "seed", "width", "height"]:
			config[key] = int(config[key])
	progress_bar.max_value = config.count
	progress_bar.value = 0
	_set_busy(true)
	await worker.run(destination.text, config, int(cli.get("dataset-pause-after", 0)))


func _set_busy(busy: bool) -> void:
	start_button.disabled = busy
	stop_button.disabled = not busy
	browse_button.disabled = busy
	destination.editable = not busy
	for input: SpinBox in inputs.values():
		input.editable = not busy


func _progress(completed: int, message: String) -> void:
	progress_bar.value = completed
	status.text = "%d / %d · %s" % [completed, progress_bar.max_value, message]
	if cli.has("dataset-output") and (completed % 25 == 0):
		print("[dataset] ", status.text)


func _preview(rgb: Image, boxes: Dictionary) -> void:
	var copy := rgb.duplicate() as Image
	for b: Array in boxes.values():
		var size := Vector2i(b[2] - b[0] + 1, b[3] - b[1] + 1)
		var at := Vector2i(b[0], b[1])
		copy.fill_rect(Rect2i(at, Vector2i(size.x, 1)), Color("#afff65"))
		copy.fill_rect(Rect2i(at + Vector2i(0, size.y - 1), Vector2i(size.x, 1)), Color("#afff65"))
		copy.fill_rect(Rect2i(at, Vector2i(1, size.y)), Color("#afff65"))
		copy.fill_rect(Rect2i(at + Vector2i(size.x - 1, 0), Vector2i(1, size.y)), Color("#afff65"))
	preview_panel.texture = ImageTexture.create_from_image(copy)


func _finished(completed: int, message: String, failed: bool) -> void:
	_progress(completed, message)
	_set_busy(false)
	if returning:
		returning = false
		return_button.disabled = false
		return_requested.emit()
	if cli.has("dataset-output"):
		print("[dataset] ", status.text)
		get_tree().quit(1 if failed else 0)
