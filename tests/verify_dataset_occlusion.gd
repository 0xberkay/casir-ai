extends SceneTree
## Run with a real GPU display driver. The mask must use depth and cutout alpha.

const CaptureWorld := preload("res://scripts/dataset/dataset_world.gd")
const Mask := preload("res://scripts/dataset/dataset_mask.gd")
const Job := preload("res://scripts/dataset/dataset_job.gd")
const IDS := {1: {}}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("This test requires a GPU display driver.")
		quit(1)
		return
	var world := CaptureWorld.new()
	root.add_child(world)
	if not world.initialize(Vector2i(320, 320)):
		quit(1)
		return
	await physics_frame
	await physics_frame
	var position := Vector3(0.123, 0.0, -1.23)
	position.y = world.terrain.raycast_height(position.x, position.z) - 0.002
	world.rgb_camera.position = position + Vector3(0.0, 0.54, 0.36)
	world.rgb_camera.look_at(position + Vector3.UP * 0.055)
	world.mask_camera.transform = world.rgb_camera.transform
	var target := MeshInstance3D.new()
	target.mesh = world.mushroom_meshes["mushroom_adult"][0]
	target.position = position
	target.layers = Mask.LAYER
	world.masks.apply_target(target, 1)
	world.targets.add_child(target)

	var clean := await _read(world)
	var card := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.18, 0.18)
	card.mesh = mesh
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	var coverage := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	coverage.set_pixel(0, 0, Color.WHITE)
	coverage.set_pixel(1, 0, Color(1, 1, 1, 0))
	material.albedo_texture = ImageTexture.create_from_image(coverage)
	card.material_override = material
	card.transform = Transform3D(world.rgb_camera.basis,
		(world.rgb_camera.position + position + Vector3.UP * 0.055) * 0.5)
	world.rgb.add_child(card)
	var occluder := world.masks.mirror(card, world.occluders)
	var half := await _read(world)
	occluder.free()
	card.free()
	target.position.y -= 0.6
	var buried := await _read(world)

	var config := Job.defaults()
	var short_plan := Job._make_plan(config)
	config.count = 1000
	var full_plan := Job._make_plan(config)
	var stable := short_plan == full_plan.slice(0, short_plan.size())
	var correct := clean > 0 and half > 0 and half < clean and buried == 0 and stable
	print("[dataset_occlusion] ", {"clear": clean, "alpha_cutout": half, "under_terrain": buried,
		"split_stable_when_extended": stable, "pass": correct})
	quit(0 if correct else 1)


func _read(world: Node) -> int:
	var image: Image = await world.capture_mask()
	var data := Mask.bounds(image, IDS)
	if data.invalid_pixels:
		return -1
	return data.boxes[1][4] if data.boxes.has(1) else 0
