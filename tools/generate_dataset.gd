extends SceneTree
## Headless-style CLI for the Dataset Studio job (needs a GPU display driver):
##   godot --path . --rendering-driver metal --audio-driver Dummy -s tools/generate_dataset.gd -- \
##       <output_dir> [--count=1000] [--seed=261211] [--height_min=0.45 --height_max=1.4 --tilt_min=60 ...]
## Resumable: rerun with the same arguments to finish an interrupted dataset.

const Job := preload("res://scripts/dataset/dataset_job.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var config := Job.defaults()
	var output := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--count="):
			config.count = int(arg.get_slice("=", 1))
		elif arg.begins_with("--seed="):
			config.seed = int(arg.get_slice("=", 1))
		elif arg.begins_with("--") and arg.contains("="):
			# --height_min=0.45 --height_max=1.4 --tilt_min=60 ... (any Job.defaults() key)
			var key := arg.trim_prefix("--").get_slice("=", 0).replace("-", "_")
			if config.has(key):
				config[key] = float(arg.get_slice("=", 1))
		elif not arg.begins_with("--"):
			output = arg
	if output.is_empty():
		push_error("usage: -- <output_dir> [--count=N] [--seed=N]")
		quit(2)
		return
	var job := Job.new()
	root.add_child(job)
	job.progress.connect(func(done: int, message: String):
		if done % 50 == 0:
			print("[dataset] %d/%d %s" % [done, config.count, message]))
	job.finished.connect(func(done: int, message: String, failed: bool):
		print("[dataset] finished %d: %s" % [done, message])
		quit(1 if failed else 0))
	job.run(output, config)
