class_name MLCaptureRig
extends Node3D
## Placeholder for the NEXT (ML) phase: an independent RGB Camera3D rendering into a SubViewport,
## sharing the main World3D. Disabled by default; no model training happens in this phase.
## Enable with `enabled = true` (or F9 at runtime) to save a frame + the visible annotations.

@export var enabled := false
@export var resolution := Vector2i(1280, 720)
@export var registry_path: NodePath

var viewport: SubViewport
var camera: Camera3D


func _ready() -> void:
	viewport = SubViewport.new()
	viewport.size = resolution
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	viewport.world_3d = get_viewport().world_3d
	add_child(viewport)
	camera = Camera3D.new()
	camera.fov = 60.0
	camera.near = 0.02
	viewport.add_child(camera)
	set_enabled(enabled)


func set_enabled(on: bool) -> void:
	enabled = on
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED


func align_to(cam: Camera3D) -> void:
	camera.global_transform = cam.global_transform
	camera.fov = cam.fov


## Saves RGB frame + list of registry mushrooms in front of the camera (no boxes yet).
func capture(path_prefix := "user://ml_frame") -> Dictionary:
	if not enabled:
		set_enabled(true)
		await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := viewport.get_texture().get_image()
	img.save_png(path_prefix + ".png")
	var visible := []
	var reg := get_node_or_null(registry_path) as AnnotationRegistry
	if reg:
		for e in reg.in_radius("mushroom", camera.global_position, 40.0):
			var p := Vector3(e.position[0], e.position[1], e.position[2])
			if not camera.is_position_behind(p):
				var sp := camera.unproject_position(p)
				if Rect2(Vector2.ZERO, Vector2(resolution)).has_point(sp):
					visible.append({"id": e.id, "variant": e.variant, "screen": [sp.x, sp.y]})
	var f := FileAccess.open(path_prefix + ".json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"visible_mushrooms": visible}, "  "))
	return {"image": ProjectSettings.globalize_path(path_prefix + ".png"), "count": visible.size()}
