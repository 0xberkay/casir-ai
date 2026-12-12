extends RefCounted

const SHADER := preload("res://shaders/dataset_mask.gdshader")
const LAYER := 2
const BACK := BaseMaterial3D.CULL_BACK

var black := _material()
var materials: Dictionary = {}
var multi_surface_meshes: Dictionary = {}
var target_materials: Dictionary = {}
var back_face_shader: Shader


static func _material(color := Color.BLACK) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter("mask_color", color)
	return material


static func color_for(id: int) -> Color:
	# An odd multiplier permutes the 9-bit codes and separates adjacent IDs visually.
	var code := (id * 173) & 511
	return Color8((code & 7) * 32, ((code >> 3) & 7) * 32, ((code >> 6) & 7) * 32)


func apply_target(instance: MeshInstance3D, id: int) -> void:
	for surface in instance.mesh.get_surface_count():
		var source := instance.mesh.surface_get_material(surface) as BaseMaterial3D
		var back_faces := source == null or source.cull_mode == BACK
		var key := Vector2i(id, int(back_faces))
		if not target_materials.has(key):
			var material := _material(color_for(id))
			if back_faces:
				if back_face_shader == null:
					back_face_shader = Shader.new()
					back_face_shader.code = SHADER.code.replace("cull_disabled", "cull_back")
				material.shader = back_face_shader
				material.set_shader_parameter("mask_color", color_for(id))
			target_materials[key] = material
		instance.set_surface_override_material(surface, target_materials[key])


func _occluder(source: Material) -> Material:
	if source == null:
		return black
	if materials.has(source):
		return materials[source]
	var mask: Material = black
	if source is BaseMaterial3D:
		if source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and source.albedo_texture:
			# Use the original sampler, face culling and alpha scissor from the asset.
			var cutout: BaseMaterial3D = source.duplicate()
			cutout.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			cutout.disable_receive_shadows = true
			cutout.disable_fog = true
			cutout.emission_enabled = false
			cutout.albedo_color = Color(0, 0, 0, source.albedo_color.a)
			cutout.alpha_antialiasing_mode = BaseMaterial3D.ALPHA_ANTIALIASING_OFF
			mask = cutout
		elif source.cull_mode == BACK:
			mask = _back_face_material()
	elif source is ShaderMaterial:
		match source.shader.resource_path.get_file():
			"erzurum_foliage.gdshader":
				mask = _cutout(source.get_shader_parameter("albedo_mask"), 0.47)
			"tree_foliage.gdshader":
				var configured: Variant = source.get_shader_parameter("alpha_cut")
				var threshold := 0.42 if configured == null else float(configured)
				mask = _cutout(source.get_shader_parameter("leaf_atlas"), threshold, true)
			"terrain.gdshader", "tree_bark.gdshader":
				mask = _back_face_material()
	materials[source] = mask
	return mask


func _back_face_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.disable_fog = true
	material.albedo_color = Color.BLACK
	return material


func _cutout(texture: Texture2D, threshold: float, tree := false) -> ShaderMaterial:
	var material := _material()
	material.set_shader_parameter("cutout", true)
	material.set_shader_parameter("tree_coverage" if tree else "coverage", texture)
	material.set_shader_parameter("alpha_cut", threshold)
	material.set_shader_parameter("compensate_tree_mips", tree)
	return material


func mirror(source: GeometryInstance3D, parent: Node3D) -> GeometryInstance3D:
	var clone: GeometryInstance3D
	if source is MeshInstance3D:
		var instance := MeshInstance3D.new()
		instance.mesh = source.mesh
		if source.material_override == null:
			for surface in source.mesh.get_surface_count():
				instance.set_surface_override_material(surface, _occluder(source.get_active_material(surface)))
		clone = instance
	else:
		var mm: MultiMesh = source.multimesh
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = mm
		if source.material_override == null:
			if mm.mesh.get_surface_count() == 1:
				instance.material_override = _occluder(mm.mesh.surface_get_material(0))
			else:
				# Multi-surface models need a mask mesh with one material per surface.
				# Cache that mesh across batches and retain the source transforms.
				instance.multimesh = mm.duplicate()
				if not multi_surface_meshes.has(mm.mesh):
					var mesh: Mesh = mm.mesh.duplicate()
					for surface in mesh.get_surface_count():
						mesh.surface_set_material(surface, _occluder(mm.mesh.surface_get_material(surface)))
					multi_surface_meshes[mm.mesh] = mesh
				instance.multimesh.mesh = multi_surface_meshes[mm.mesh]
		clone = instance
	if source.material_override:
		clone.material_override = _occluder(source.material_override)
	clone.layers = LAYER
	clone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	clone.visibility_range_begin = source.visibility_range_begin
	clone.visibility_range_end = source.visibility_range_end
	clone.lod_bias = source.lod_bias
	parent.add_child(clone)
	clone.global_transform = source.global_transform
	return clone


static func bounds(image: Image, ids: Dictionary) -> Dictionary:
	image.convert(Image.FORMAT_RGB8)
	var data := image.get_data()
	var width := image.get_width()
	var boxes := {}
	var by_color := {}
	for id: int in ids:
		var color := color_for(id)
		by_color[color.r8 | (color.g8 << 8) | (color.b8 << 16)] = id
	var x := 0
	var y := 0
	var invalid := 0
	for i in range(0, data.size(), 3):
		var code := data[i] | (data[i + 1] << 8) | (data[i + 2] << 16)
		if code != 0:
			var id: int = by_color.get(code, 0)
			if id == 0:
				invalid += 1
			elif boxes.has(id):
				var b: Array = boxes[id]
				b[0] = mini(b[0], x)
				b[1] = mini(b[1], y)
				b[2] = maxi(b[2], x)
				b[3] = maxi(b[3], y)
				b[4] += 1
			else:
				boxes[id] = [x, y, x, y, 1]
		x += 1
		if x == width:
			x = 0
			y += 1
	return {"boxes": boxes, "invalid_pixels": invalid}
