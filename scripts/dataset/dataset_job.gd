extends Node

signal progress(completed: int, message: String)
signal preview(image: Image, boxes: Dictionary)
signal finished(completed: int, message: String, failed: bool)

const CaptureWorld := preload("res://scripts/dataset/dataset_world.gd")
const Mask := preload("res://scripts/dataset/dataset_mask.gd")
const SPLITS := ["train", "val", "test"]
const FOLDERS := ["images", "masks", "labels", "samples"]
## 2: two YOLO classes (0 mushroom = çaşır, 1 other_mushroom), non-target species in every split.
const VERSION := 2
const MAX_SAMPLES := 100000
const MAX_ATTEMPTS := 32

var running := false
var stop_requested := false
var world: Node
var lock_path := ""


static func defaults() -> Dictionary:
	return {"count": 100, "seed": 1907, "width": 640, "height": 640,
		"height_min": 0.36, "height_max": 4.6, "tilt_min": 30.0, "tilt_max": 88.0,
		"density_min": 0.42, "density_max": 1.48,
		# non-target species per frame (class other_mushroom): share of frames that get any, max count
		"others_chance": 0.55, "others_max": 4.0}


func stop() -> void:
	stop_requested = true


func release_world() -> void:
	if not running and world:
		world.queue_free()
		world = null


func run(path: String, config: Dictionary, pause_after := 0) -> void:
	if running:
		return
	running = true
	stop_requested = false
	if DisplayServer.get_name() == "headless":
		_end(0, "Görüntü üretimi için GPU destekli bir Godot oturumu gerekli.", true)
		return
	if not _valid(config):
		_end(0, "Ayarları kontrol edin. Alt sınırlar üst sınırları geçmemeli.", true)
		return
	if path.strip_edges().is_empty():
		_end(0, "Çıktı klasörü seçin.", true)
		return
	var output := ProjectSettings.globalize_path(path.strip_edges()).simplify_path()
	if not output.is_absolute_path() or output == "/":
		_end(0, "Geçerli bir mutlak çıktı klasörü seçin.", true)
		return
	var lock_error := _claim_output(output)
	if not lock_error.is_empty():
		_end(0, lock_error, true)
		return
	var settings := config.duplicate()
	settings["version"] = VERSION
	settings["renderer"] = RenderingServer.get_current_rendering_method()
	var error := _prepare(output, settings)
	if not error.is_empty():
		_end(0, error, true)
		return
	var plan := _make_plan(config)
	var completed := 0
	for index in plan.size():
		var base := _basename(output, plan[index], index)
		if _committed(base, plan[index]):
			completed += 1
	progress.emit(completed, "Veri seti açıldı")
	if completed == plan.size():
		_end(completed, "Veri seti tamamlandı", false)
		return
	var resolution := Vector2i(config.width, config.height)
	if world == null or world.rgb.size != resolution:
		if world:
			world.free()
		world = CaptureWorld.new()
		add_child(world)
		progress.emit(completed, "Sahne ve varlıklar yükleniyor")
		await get_tree().process_frame
		if not world.initialize(resolution):
			world.free()
			world = null
			_end(completed, "Eğitim sahnesi kurulamadı. Godot günlüğünü kontrol edin.", true)
			return
		await get_tree().physics_frame
		await get_tree().physics_frame
	var written := 0
	for index in plan.size():
		if stop_requested:
			break
		var sample: Dictionary = plan[index]
		var base := _basename(output, sample, index)
		if _committed(base, sample):
			continue
		var result: Dictionary = await _capture(sample, config)
		if stop_requested:
			break
		if result.has("error"):
			_end(completed, result.error, true)
			return
		var rgb: Image = result.rgb
		var boxes: Dictionary = result.boxes
		var status := _save(base, sample, result, resolution)
		if status != OK:
			_end(completed, "Örnek %d kaydedilemedi (%s)." % [index, error_string(status)], true)
			return
		completed += 1
		written += 1
		if written == 1 or completed % 5 == 0 or completed == plan.size():
			preview.emit(rgb, boxes)
		progress.emit(completed, "%s · %s" % [sample.split, "negatif" if sample.negative else "mantar"])
		if pause_after > 0 and written >= pause_after:
			break
	_end(completed, "Veri seti tamamlandı" if completed == plan.size() else "Üretim duraklatıldı", false)


func _exit_tree() -> void:
	_release_output()


func _end(completed: int, message: String, failed: bool) -> void:
	_release_output()
	running = false
	finished.emit(completed, message, failed)


func _release_output() -> void:
	if not lock_path.is_empty():
		DirAccess.remove_absolute(lock_path.path_join("owner_%d" % OS.get_process_id()))
		DirAccess.remove_absolute(lock_path)
		lock_path = ""


static func _valid(config: Dictionary) -> bool:
	return (config.count >= 1 and config.count <= MAX_SAMPLES and config.seed >= 0 and config.seed < 1000000000
		and config.width >= 128 and config.width <= 1920 and config.height >= 128 and config.height <= 1920
		and config.height_min >= 0.2 and config.height_min <= config.height_max and config.height_max <= 8.0
		and config.tilt_min >= 15.0 and config.tilt_min <= config.tilt_max and config.tilt_max <= 89.0
		and config.density_min >= 0.0 and config.density_min <= config.density_max and config.density_max <= 2.0)


static func _make_plan(config: Dictionary) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(config.seed) * 11 + 37
	var plan := []
	# Each 20-scene block has a fixed split quota. Alternate the extra
	# held-out negative between validation and test. Extending a job's size
	# with the same seed never gives an existing scene a new split.
	for block in range(0, int(config.count), 20):
		@warning_ignore("integer_division")
		var held_out := 1 + (block / 20) % 2
		var negative_splits := [0, 0, 0, 0, held_out]
		var positive_splits := [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3 - held_out]
		_shuffle(negative_splits, rng)
		_shuffle(positive_splits, rng)
		for slot in range(mini(20, int(config.count) - block)):
			var negative := slot % 4 == 1
			var split: int = negative_splits.pop_back() if negative else positive_splits.pop_back()
			var index := block + slot
			plan.append({"split": SPLITS[split], "negative": negative,
				"scene_seed": str(int(config.seed) * MAX_SAMPLES + index), "index": index})
	return plan


static func _shuffle(values: Array, rng: RandomNumberGenerator) -> void:
	for index in range(values.size() - 1, 0, -1):
		var swap := rng.randi_range(0, index)
		var value: int = values[index]
		values[index] = values[swap]
		values[swap] = value


func _claim_output(output: String) -> String:
	if DirAccess.make_dir_recursive_absolute(output) != OK:
		return "Çıktı klasörü oluşturulamadı."
	var lock := output.path_join(".dataset-lock")
	var status := DirAccess.make_dir_absolute(lock)
	if status == ERR_ALREADY_EXISTS:
		var existing := DirAccess.open(lock)
		if existing:
			var files := existing.get_files()
			if files.size() == 1 and files[0].begins_with("owner_"):
				var pid := files[0].trim_prefix("owner_")
				if pid.is_valid_int() and not OS.is_process_running(int(pid)):
					if DirAccess.remove_absolute(lock.path_join(files[0])) == OK and DirAccess.remove_absolute(lock) == OK:
						status = DirAccess.make_dir_absolute(lock)
	if status != OK:
		return "Çıktı klasörü kilitli veya yazmaya kapalı."
	var owner := lock.path_join("owner_%d" % OS.get_process_id())
	var file := FileAccess.open(owner, FileAccess.WRITE)
	if file == null:
		DirAccess.remove_absolute(lock)
		return "Çıktı kilidi yazılamadı."
	file.close()
	lock_path = lock
	return ""


static func _prepare(output: String, settings: Dictionary) -> String:
	var config_file := output.path_join("generation.json")
	if FileAccess.file_exists(config_file):
		if FileAccess.get_file_as_string(config_file) != JSON.stringify(settings, "\t"):
			return "Bu klasörde farklı ayarlara sahip bir veri seti var. Ayarları eşleştirin veya yeni klasör seçin."
	else:
		var directory := DirAccess.open(output)
		var files := directory.get_files()
		var initial_write := files.size() == 1 and files[0] == "generation.json.part"
		if (not initial_write and not files.is_empty()) or not directory.get_directories().is_empty():
			return "Yeni üretim için boş bir çıktı klasörü seçin."
		if _store_text(config_file, JSON.stringify(settings, "\t")) != OK:
			return "Üretim ayarları kaydedilemedi."
	for folder: String in FOLDERS:
		for split: String in SPLITS:
			if DirAccess.make_dir_recursive_absolute(output.path_join(folder).path_join(split)) != OK:
				return "Veri seti dizinleri oluşturulamadı."
	var yaml := "path: %s\ntrain: images/train\nval: images/val\ntest: images/test\nnc: 2\nnames:\n  0: mushroom\n  1: other_mushroom\n" % JSON.stringify(output)
	if _store_text(output.path_join("dataset.yaml"), yaml) != OK:
		return "dataset.yaml kaydedilemedi."
	return ""


static func _basename(output: String, sample: Dictionary, index: int) -> Dictionary:
	var name := "%06d" % index
	return {"image": output.path_join("images/%s/%s.jpg" % [sample.split, name]),
		"mask": output.path_join("masks/%s/%s.png" % [sample.split, name]),
		"label": output.path_join("labels/%s/%s.txt" % [sample.split, name]),
		"meta": output.path_join("samples/%s/%s.json" % [sample.split, name])}


static func _committed(paths: Dictionary, sample: Dictionary) -> bool:
	if not (FileAccess.file_exists(paths.meta) and FileAccess.file_exists(paths.image)
		and FileAccess.file_exists(paths.mask) and FileAccess.file_exists(paths.label)):
		return false
	var meta: Variant = JSON.parse_string(FileAccess.get_file_as_string(paths.meta))
	return meta is Dictionary and meta.get("scene_seed") == sample.scene_seed and meta.get("split") == sample.split


func _capture(sample: Dictionary, config: Dictionary) -> Dictionary:
	for attempt in MAX_ATTEMPTS:
		var layout: Dictionary = world.compose(int(sample.scene_seed), sample.negative, attempt, config)
		var mask: Image = await world.capture_mask()
		if stop_requested:
			return {}
		if mask == null or mask.is_empty():
			return {"error": "Maske SubViewport okunamadı."}
		var analysis := Mask.bounds(mask, layout.instances)
		if analysis.invalid_pixels:
			return {"error": "Maske renkleri geçersiz (%d piksel). Örnek %s." % [analysis.invalid_pixels, sample.scene_seed]}
		var has_target: bool = analysis.boxes.keys().any(func(id: int) -> bool:
			return int(layout.instances[id].get("yolo_class_id", 0)) == 0)
		if sample.negative == has_target:
			if sample.negative:
				return {"error": "Negatif örnekte mantar pikselleri bulundu."}
			continue
		var rgb: Image = await world.capture_rgb()
		if rgb == null or rgb.is_empty():
			return {"error": "RGB SubViewport okunamadı."}
		return {"rgb": rgb, "mask": mask, "boxes": analysis.boxes, "layout": layout, "attempt": attempt}
	return {"error": "Görünür mantar bulunamadı. Sahne seed'i %s." % sample.scene_seed}


static func _save(paths: Dictionary, sample: Dictionary, capture: Dictionary, resolution: Vector2i) -> Error:
	var boxes: Dictionary = capture.boxes
	var layout: Dictionary = capture.layout
	var instances := []
	var labels := PackedStringArray()
	for id: int in layout.instances:
		var instance: Dictionary = layout.instances[id]
		var color := Mask.color_for(id)
		instance["id"] = "%s:%d" % [sample.scene_seed, id]
		instance["mask_rgb"] = [color.r8, color.g8, color.b8]
		instance["pixels"] = 0
		if boxes.has(id):
			var b: Array = boxes[id]
			var width: int = b[2] - b[0] + 1
			var height: int = b[3] - b[1] + 1
			instance["bbox_xywh"] = [b[0], b[1], width, height]
			instance["pixels"] = b[4]
			labels.append("%d %.9f %.9f %.9f %.9f" % [int(instance.get("yolo_class_id", 0)),
				(b[0] + width * 0.5) / resolution.x, (b[1] + height * 0.5) / resolution.y,
				float(width) / resolution.x, float(height) / resolution.y])
		instances.append(instance)
	layout.erase("instances")
	var meta := sample.duplicate()
	meta.merge(layout)
	meta["instances"] = instances
	meta["attempt"] = capture.attempt
	meta["resolution"] = [resolution.x, resolution.y]

	# Metadata is the commit marker. If interrupted, incomplete samples are
	# regenerated from their seeds, and previous committed samples are skipped.
	if FileAccess.file_exists(paths.meta):
		var removal := DirAccess.remove_absolute(paths.meta)
		if removal != OK:
			return removal
	var rgb: Image = capture.rgb
	var mask: Image = capture.mask
	var status := rgb.save_jpg(paths.image + ".part", 0.95)
	if status == OK:
		status = DirAccess.rename_absolute(paths.image + ".part", paths.image)
	if status == OK:
		status = mask.save_png(paths.mask + ".part")
	if status == OK:
		status = DirAccess.rename_absolute(paths.mask + ".part", paths.mask)
	if status == OK:
		status = _store_text(paths.label, "\n".join(labels) + ("\n" if not labels.is_empty() else ""))
	if status == OK:
		status = _store_text(paths.meta, JSON.stringify(meta))
	return status


static func _store_text(path: String, content: String) -> Error:
	var file := FileAccess.open(path + ".part", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(content)
	file.flush()
	var status := file.get_error()
	file.close()
	return DirAccess.rename_absolute(path + ".part", path) if status == OK else status
